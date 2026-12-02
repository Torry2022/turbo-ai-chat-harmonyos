import { LAYA_MODEL_FILE, LAYA_TOKENIZER_FILE, LAYA_MODEL_BYTES, LAYA_TOKENIZER_BYTES } from '../models/LayaModelConfig'
import { ModelCatalogItem } from '../models/BuiltinModelDownloadTypes'
import { common } from '@kit.AbilityKit'
import picker from '@ohos.file.picker'
import fs from '@ohos.file.fs'
import hash from '@ohos.file.hash'
import fileUri from '@ohos.file.fileuri'
import statvfs from '@ohos.file.statvfs'
import zlib from '@ohos.zlib'
import {
  DEFAULT_IMPORTED_MODEL_PROMPT,
  IMPORTED_MODEL_SOURCE,
  IMPORTED_MODELS_DIR,
  IMPORTED_MODELS_STORE_FILE,
  ImportedModelDraft,
  ImportedModelManifest,
  ModelImportScanResult,
  LEGACY_IMPORTED_MODEL_PROMPT,
  ModelImportResult
} from '../models/ImportedModelTypes'
import {
  CHAT_FORMAT_MNN_AUTO,
  ModelProfile
} from '../models/ModelProfile'
import { formatError } from '../utils/formatters'
import { inferSupportsImageFromLlmConfig } from '../utils/modelCompatibility'
import {
  importedModelShortName,
  resolveImportedShortName,
  safeModelId,
  stripMnnSuffix,
  uniqueModelId,
  uniqueModelName,
  uniqueModelShortName
} from '../utils/modelNaming'
import { ModelDirectoryPreflightService } from './ModelDirectoryPreflightService'

interface DecisionPackageConfig {
  decision_engine?: string
  decision_contract?: string
  decision_output?: string
}

interface ImportPackageConfig extends DecisionPackageConfig {
  llm_model?: string
  llm_weight?: string
  tokenizer_file?: string
}

interface EncoderConfig {
  model_type?: string
  key_value_shape?: number[]
  prompt_template?: string
}

export class ModelImportService {
  private embedding: boolean = false
  private reranker: boolean = false
  private decision: boolean = false
  constructor(reranker: boolean = false, decision: boolean = false, embedding: boolean = false) {
    this.reranker = reranker; this.decision = decision; this.embedding = embedding
  }
  private preflightService: ModelDirectoryPreflightService = new ModelDirectoryPreflightService()

  async pickAndImport(context: common.UIAbilityContext, existingProfiles: ModelProfile[], folder: boolean = false): Promise<ModelImportResult | undefined> {
    const zipUri = await this.pickSource(context, folder)
    if (zipUri === undefined || zipUri.length <= 0) {
      return undefined
    }

    const filesDir = context.filesDir
    const importRoot = this.importRoot(filesDir)
    const tempDir = `${importRoot}/tmp`
    await this.ensureDir(tempDir)

    const timestamp = new Date().getTime()
    const modelId = `imported-${timestamp}`
    const targetDir = `${importRoot}/${modelId}`
    const tempZip = `${tempDir}/${modelId}.zip`
    let stage = '准备导入'
    try {
      await this.ensureDir(targetDir)
      if (folder) {
        stage = '读取文件夹'
        const sourcePath = new fileUri.FileUri(zipUri).path
        const files = await this.listImportFiles(sourcePath)
        let total = 0
        for (const path of files) total += (await fs.stat(path)).size
        await this.requireFreeSpace(filesDir, total)
        stage = '复制文件夹'
        for (const path of files) {
          const destination = targetDir + path.substring(sourcePath.length)
          await this.ensureDir(destination.substring(0, destination.lastIndexOf('/')))
          await this.copyPickedFile(path, destination)
        }
      } else {
        stage = '复制压缩包'
        const source = await fs.open(zipUri, fs.OpenMode.READ_ONLY)
        try {
          // This checks the staging copy only; decompression requires additional space.
          await this.requireFreeSpace(filesDir, (await fs.stat(source.fd)).size)
          await fs.copyFile(source.fd, tempZip)
        } finally { await fs.close(source) }
        stage = '解压模型包'
        await zlib.decompressFile(tempZip, targetDir)
      }
      if (await this.exists(tempZip)) {
        await fs.unlink(tempZip)
      }

      stage = '校验模型目录'
      const configPath = await this.findConfigPath(targetDir)
      if (configPath.length <= 0) {
        throw new Error('模型包中未找到 config.json')
      }

      const laya = this.decision && configPath.endsWith('/' + LAYA_MODEL_FILE)
      if (!laya) await this.requireCategory(configPath)
      const supportsImage = await this.detectSupportsImage(configPath)
      if (!laya) await this.preflightService.requireCompatible(configPath, supportsImage, [], !this.reranker && !this.decision && !this.embedding, this.embedding)

      const sourceName = this.inferName(zipUri, configPath, targetDir)
      const inferredName = uniqueModelName(sourceName, existingProfiles)
      const inferredShortName = uniqueModelShortName(importedModelShortName(sourceName), existingProfiles)
      const profile: ModelProfile = {
        id: modelId,
        name: inferredName,
        shortName: inferredShortName,
        directoryName: modelId,
        description: laya ? 'Laya 多语言决策模型' : this.decision ? 'H2O-Lightning 多模态决策模型，支持选择、评分与是非判断。' : this.reranker ? '用户导入的 MNN 重排模型。' : '用户导入的 MNN 模型。',
        supportsImage,
        systemPrompt: DEFAULT_IMPORTED_MODEL_PROMPT,
        source: IMPORTED_MODEL_SOURCE,
        configPath,
        chatFormat: CHAT_FORMAT_MNN_AUTO,
        promptTemplate: '',
        stopSequence: '',
        templateOverride: false,
        editable: true,
        removable: true
      }

      stage = '保存模型清单'
      const imported = await this.loadImportedProfiles(filesDir)
      imported.push(profile)
      await this.saveImportedProfiles(filesDir, imported)
      return {
        profile,
        message: `${profile.shortName} 导入完成，请加载模型。`
      }
    } catch (err) {
      try {
        if (await this.exists(tempZip)) await fs.unlink(tempZip)
        if (await this.exists(targetDir)) await this.deletePathRecursive(targetDir)
      } catch (_) { /* Preserve the original import failure. */ }
      const detail = (err as Error).message || formatError(err as Object)
      const hint = stage === '解压模型包' ? '，请检查压缩包完整性和可用空间，或改用文件夹导入' : ''
      throw new Error(`${stage}失败：${detail}${hint}`)
    }
  }

  async preparePushedModelDirectory(filesDir: string, directory: string): Promise<boolean> {
    if (!this.isSafeImportedDirectoryName(directory)) return false
    const root = this.importRoot(filesDir)
    await this.ensureDir(root)
    return !await this.exists(`${root}/${directory}`)
  }

  async beginTransfer(filesDir: string, transfer: string): Promise<string> {
    const staging = this.importRoot(filesDir) + '/tmp/' + transfer
    if (await this.exists(staging)) throw new Error('模型传输编号已被使用')
    await this.ensureDir(staging)
    return staging
  }

  async discardTransfer(filesDir: string, transfer: string): Promise<void> {
    const staging = this.importRoot(filesDir) + '/tmp/' + transfer
    if (await this.exists(staging)) await this.deletePathRecursive(staging)
  }

  async finishTransfer(filesDir: string, existing: ModelProfile[], directory: string,
    transfer: string, fileCount: number, totalBytes: number): Promise<ModelImportScanResult> {
    const root = this.importRoot(filesDir)
    const source = root + '/tmp/' + transfer + '/' + directory
    const destination = root + '/' + directory
    if (await this.exists(destination)) throw new Error('同名目录已存在，请扫描现有目录或更换目录名')
    const files = await this.listImportFiles(source)
    let received = 0
    for (const file of files) received += (await fs.stat(file)).size
    if (files.length !== fileCount || received !== totalBytes) throw new Error('传输文件不完整，请重试导入')
    await fs.rename(source, destination)
    try {
      const result = await this.scanPushedModelDirectories(filesDir, existing, directory)
      if (!result.addedProfiles.length) throw new Error(result.errors[0] ?? '模型注册失败')
      return result
    } catch (error) {
      await fs.rename(destination, source)
      throw error as Error
    }
  }

  async scanPushedModelDirectories(filesDir: string, existingProfiles: ModelProfile[],
    selectedDirectory?: string): Promise<ModelImportScanResult> {
    const importRoot = this.importRoot(filesDir)
    await this.ensureDir(importRoot)

    const importedProfiles = await this.loadImportedProfiles(filesDir)
    const nextProfiles = importedProfiles.slice()
    const addedProfiles: ModelProfile[] = []
    const errors: string[] = []
    let skippedCount = 0

    const names = await fs.listFile(importRoot)
    for (let index = 0; index < names.length; index++) {
      const directoryName = names[index]
      if (selectedDirectory !== undefined && directoryName !== selectedDirectory) continue
      if (!this.isSafeImportedDirectoryName(directoryName) || directoryName === 'tmp') {
        skippedCount++
        continue
      }

      const targetDir = `${importRoot}/${directoryName}`
      const stat = await fs.stat(targetDir)
      if (!stat.isDirectory()) {
        continue
      }
      if (this.hasImportedDirectory(nextProfiles, directoryName)) {
        continue
      }

      let configPath = ''
      try { configPath = await this.findConfigPath(targetDir) }
      catch (error) { skippedCount++; errors.push(`${directoryName}：${formatError(error as Object)}`); continue }
      if (configPath.length <= 0 || this.hasImportedConfigPath(nextProfiles, configPath)) {
        skippedCount++
        if (configPath.length <= 0) {
          errors.push(`${directoryName}：模型目录缺少 config.json。`)
        }
        continue
      }

      const supportsImage = await this.detectSupportsImage(configPath)
      const laya = this.decision && configPath.endsWith('/' + LAYA_MODEL_FILE)
      if (!laya) {
        try { await this.requireCategory(configPath) }
        catch (error) { skippedCount++; errors.push(`${directoryName}：${formatError(error as Object)}`); continue }
        const preflight = await this.preflightService.validate(configPath, supportsImage, [], !this.reranker && !this.decision && !this.embedding, this.embedding)
        if (!preflight.compatible) {
          skippedCount++
          errors.push(`${directoryName}：${preflight.message}`)
          continue
        }
      }
      const profilePool = existingProfiles.concat(nextProfiles)
      const sourceName = this.inferNameFromDirectory(configPath, targetDir, directoryName)
      const inferredName = uniqueModelName(sourceName, profilePool)
      const inferredShortName = uniqueModelShortName(importedModelShortName(sourceName), profilePool)
      const profile: ModelProfile = {
        id: uniqueModelId(`imported-${safeModelId(directoryName)}`, profilePool),
        name: inferredName,
        shortName: inferredShortName,
        directoryName,
        description: laya ? 'Laya 多语言决策模型' : this.decision ? 'H2O-Lightning 多模态决策模型，支持选择、评分与是非判断。' : this.reranker ? '用户导入的 MNN 重排模型。' : '用户导入的 MNN 模型。',
        supportsImage,
        systemPrompt: DEFAULT_IMPORTED_MODEL_PROMPT,
        source: IMPORTED_MODEL_SOURCE,
        configPath,
        chatFormat: CHAT_FORMAT_MNN_AUTO,
        promptTemplate: '',
        stopSequence: '',
        templateOverride: false,
        editable: true,
        removable: true
      }

      nextProfiles.push(profile)
      addedProfiles.push(profile)
    }

    if (addedProfiles.length > 0) {
      await this.saveImportedProfiles(filesDir, nextProfiles)
    }
    return {
      profiles: nextProfiles,
      addedProfiles,
      skippedCount,
      errors
    }
  }

  async loadImportedProfiles(filesDir: string): Promise<ModelProfile[]> {
    const storePath = this.storePath(filesDir)
    if (!await this.exists(storePath)) {
      return []
    }

    const text = await fs.readText(storePath)
    if (text.trim().length <= 0) {
      return []
    }

    const manifest = JSON.parse(text.replace(/^\uFEFF/, '')) as ImportedModelManifest
    if (!manifest.models) {
      return []
    }
    const importRoot = this.importRoot(filesDir)
    const normalized: ModelProfile[] = []
    for (let index = 0; index < manifest.models.length; index++) {
      const profile = manifest.models[index]
      if (this.isSafeImportedProfile(profile, importRoot)) {
        normalized.push(await this.normalizeImportedProfile(profile))
      }
    }
    return normalized
  }

  async registerCatalogModel(filesDir: string, item: ModelCatalogItem): Promise<ModelProfile[]> {
    if (!(this.reranker && item.modelType === 'rerank' || this.decision && item.modelType === 'decision' || this.embedding && item.modelType === 'embedding') ||
      !this.isSafeImportedDirectoryName(item.directoryName)) {
      throw new Error('模型分类或安装目录无效')
    }
    const profiles = await this.loadImportedProfiles(filesDir)
    const root = `${this.importRoot(filesDir)}/${item.directoryName}`
    const laya = this.decision && item.id === 'laya-multilingual-mnn-fp16'
    const configPath = laya ? await this.findConfigPath(root) : root + '/config.json'
    if (laya && !configPath.endsWith('/' + LAYA_MODEL_FILE)) throw new Error('Laya 模型包不完整')
    if (profiles.some((profile: ModelProfile) => profile.configPath === configPath)) return profiles
    if (!laya) {
      if (this.decision) await this.requireDecisionPackage(configPath)
      await this.preflightService.requireCompatible(configPath, item.supportsImage, item.files, false, this.embedding)
    }
    profiles.push({ id: uniqueModelId(`catalog-${item.id}`, profiles), name: item.displayName,
      shortName: item.shortName, directoryName: item.directoryName, description: item.description,
      supportsImage: item.supportsImage, systemPrompt: '', source: IMPORTED_MODEL_SOURCE, configPath,
      catalogItemId: item.id, downloadId: item.id, editable: false, removable: true })
    await this.saveImportedProfiles(filesDir, profiles)
    return profiles
  }

  async saveImportedProfiles(filesDir: string, profiles: ModelProfile[]): Promise<void> {
    const importRoot = this.importRoot(filesDir)
    await this.ensureDir(importRoot)
    const manifest: ImportedModelManifest = { models: profiles }
    const store = this.storePath(filesDir)
    const temporary = store + '.tmp'
    await this.writeText(temporary, JSON.stringify(manifest, undefined, 2))
    await fs.rename(temporary, store)
  }

  async updateImportedProfile(filesDir: string, updated: ModelProfile): Promise<ModelProfile[]> {
    const profiles = await this.loadImportedProfiles(filesDir)
    const uniqueName = uniqueModelName(updated.name, profiles, updated.id)
    const uniqueShortName = uniqueModelShortName(updated.shortName, profiles, updated.id)
    const next = profiles.map((profile: ModelProfile) => {
      if (profile.id !== updated.id) {
        return profile
      }
      return {
        id: profile.id,
        name: uniqueName,
        shortName: uniqueShortName,
        directoryName: profile.directoryName,
        description: updated.description,
        supportsImage: updated.supportsImage,
        systemPrompt: updated.systemPrompt,
        source: IMPORTED_MODEL_SOURCE,
        configPath: profile.configPath,
        chatFormat: CHAT_FORMAT_MNN_AUTO,
        promptTemplate: '',
        stopSequence: '',
        templateOverride: false,
        editable: true,
        removable: true
      } as ModelProfile
    })
    await this.saveImportedProfiles(filesDir, next)
    return next
  }

  async deleteImportedProfile(filesDir: string, modelId: string): Promise<ModelProfile[]> {
    const profiles = await this.loadImportedProfiles(filesDir)
    const target = profiles.find((profile: ModelProfile) => profile.id === modelId)
    const next = profiles.filter((profile: ModelProfile) => profile.id !== modelId)
    if (target !== undefined) {
      const targetDir = `${this.importRoot(filesDir)}/${target.directoryName}`
      if (await this.exists(targetDir)) {
        await this.deletePathRecursive(targetDir)
      }
    }
    await this.saveImportedProfiles(filesDir, next)
    return next
  }

  createDraft(profile: ModelProfile): ImportedModelDraft {
    return {
      name: profile.name,
      shortName: profile.shortName,
      description: profile.description,
      supportsImage: profile.supportsImage,
      systemPrompt: profile.systemPrompt
    }
  }

  applyDraft(profile: ModelProfile, draft: ImportedModelDraft): ModelProfile {
    const name = draft.name.trim().length > 0 ? draft.name.trim() : profile.name
    const shortName = draft.shortName.trim().length > 0 ? draft.shortName.trim() : importedModelShortName(name)
    return {
      id: profile.id,
      name,
      shortName,
      directoryName: profile.directoryName,
      description: draft.description.trim().length > 0 ? draft.description.trim() : profile.description,
      supportsImage: draft.supportsImage,
      systemPrompt: draft.systemPrompt.trim().length > 0 ? draft.systemPrompt.trim() : DEFAULT_IMPORTED_MODEL_PROMPT,
      source: IMPORTED_MODEL_SOURCE,
      configPath: profile.configPath,
      chatFormat: CHAT_FORMAT_MNN_AUTO,
      promptTemplate: '',
      stopSequence: '',
      templateOverride: false,
      editable: true,
      removable: true
    }
  }

  private async pickSource(context: common.UIAbilityContext, folder: boolean): Promise<string | undefined> {
    const documentPicker = new picker.DocumentViewPicker(context)
    const options = new picker.DocumentSelectOptions()
    if (folder) {
      options.selectMode = picker.DocumentSelectMode.FOLDER
    } else {
      options.fileSuffixFilters = ['MNN 模型包|.zip']
    }
    options.maxSelectNumber = 1
    try {
      const result = await documentPicker.select(options)
      return result.length > 0 ? result[0] : undefined
    } catch (err) {
      if (folder) {
        throw new Error('无法打开文件夹选择器，请重试或使用压缩包导入')
      }
      throw err as Error
    }
  }

  private async requireFreeSpace(path: string, bytes: number): Promise<void> {
    const free = await statvfs.getFreeSize(path)
    if (free < bytes + 64 * 1024 * 1024) {
      throw new Error('可用存储空间不足，请清理空间后重试')
    }
  }

  private async listImportFiles(root: string): Promise<string[]> {
    const files: string[] = []
    for (const name of await fs.listFile(root)) {
      if (name === '.' || name === '..' || name.indexOf('/') >= 0 || name.indexOf('\\') >= 0) {
        throw new Error('模型目录包含无效文件名')
      }
      const path = `${root}/${name}`
      const stat = await fs.lstat(path)
      if (stat.isDirectory()) {
        files.push(...await this.listImportFiles(path))
      } else if (stat.isFile()) {
        files.push(path)
      } else {
        throw new Error('模型目录包含符号链接或不支持的文件类型')
      }
    }
    return files
  }

  private async requireCategory(configPath: string): Promise<void> {
    if (this.decision) return this.requireDecisionPackage(configPath)
    const root = configPath.substring(0, configPath.lastIndexOf('/'))
    const config = JSON.parse((await fs.readText(configPath)).replace(/^\uFEFF/, '')) as ImportPackageConfig
    if (config.decision_engine) throw new Error('请在决策模型分类导入此模型')
    const llm = JSON.parse((await fs.readText(root + '/llm_config.json')).replace(/^\uFEFF/, '')) as EncoderConfig
    const encoder = llm.model_type === 'bert' || (llm.key_value_shape?.length === 0 &&
      (llm.prompt_template === '[CLS]%s[SEP]' || llm.prompt_template === '<s> %s</s>'))
    if (this.embedding && !encoder) throw new Error('未识别为当前支持的 MNN 文本向量模型')
    if (!this.embedding && encoder) throw new Error('请在向量模型分类导入此模型')
    // Qwen3 chat and reranker exports share a chat template. Identify the official graphs independently of the folder name.
    if (config.llm_model !== 'llm.mnn') {
      if (this.reranker) throw new Error('请选择 MNN 官方 Qwen3-Reranker 模型包')
      return
    }
    const graph = root + '/llm.mnn'
    const bytes = (await fs.stat(graph)).size
    let weights = 0
    if (bytes === 461504 || bytes === 592336) {
      const digest = (await hash.hash(graph, 'sha256')).toLowerCase()
      if (digest === 'f713fd646ea3279e815ac2ed1f4068388a4a5f8b916c1e5e2d04316e11b650dc') weights = 524966626
      if (digest === '3e1af6d20a50d7256d096459f9eea4591448352d689562d7574fc015f92f6937') weights = 3211902258
      if (digest === '70cae313bc95d32a05f6bcb8e468f91f823101b1b8cad156693a3f2513ba316f') weights = 5677724098
    }
    if (this.reranker) {
      if (!weights) throw new Error('未识别为受支持的 MNN 官方 Qwen3-Reranker 模型包')
      if (config.llm_weight !== 'llm.mnn.weight' || (await fs.stat(root + '/llm.mnn.weight')).size !== weights)
        throw new Error('Qwen3-Reranker 权重与模型图不匹配')
    } else if (weights) throw new Error('请在重排模型分类导入此模型')
  }

  private async requireDecisionPackage(configPath: string): Promise<void> {
    const config = JSON.parse((await fs.readText(configPath)).replace(/^\uFEFF/, '')) as DecisionPackageConfig
    if (config.decision_engine !== 'h2o-lightning' || config.decision_contract !== 'h2o-lightning-v1.4.2')
      throw new Error('请选择带有 H2O-Lightning 决策配置的完整 MNN 模型包')
    if (config.decision_output !== undefined && config.decision_output !== 'h2o-labels-v1')
      throw new Error('无法识别 H2O 决策模型的输出格式')
  }

  importRoot(filesDir: string): string {
    return `${filesDir}/${this.embedding ? 'embedding-models' : this.decision ? 'decision-models' : this.reranker ? 'rerank-models' : IMPORTED_MODELS_DIR}`
  }

  private storePath(filesDir: string): string {
    return `${this.importRoot(filesDir)}/${IMPORTED_MODELS_STORE_FILE}`
  }

  private async ensureDir(path: string): Promise<void> {
    if (await this.exists(path)) {
      return
    }
    await fs.mkdir(path, true)
  }

  private async exists(path: string): Promise<boolean> {
    try {
      return await fs.access(path)
    } catch (_) {
      return false
    }
  }

  private async writeText(path: string, text: string): Promise<void> {
    const file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(file.fd, text)
    } finally {
      fs.closeSync(file)
    }
  }

  private async copyPickedFile(uri: string, targetPath: string): Promise<void> {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY)
    try {
      await fs.copyFile(file.fd, targetPath)
    } finally {
      fs.closeSync(file)
    }
  }

  private async findConfigPath(root: string): Promise<string> {
    const files = await this.listImportFiles(root)
    const configs = files.filter((path: string) => path.endsWith('/config.json'))
    if (configs.length > 1) throw new Error('目录包含多个模型配置，请选择单个模型目录')
    if (this.decision) {
      const graphs = files.filter((path: string) => path.endsWith('/' + LAYA_MODEL_FILE))
      if (graphs.length > 0) {
        if (graphs.length !== 1 || configs.length > 0) throw new Error('目录包含多个决策模型，请选择单个模型目录')
        const graph = graphs[0]
        const tokenizer = graph.substring(0, graph.lastIndexOf('/') + 1) + LAYA_TOKENIZER_FILE
        if (!files.includes(tokenizer) || (await fs.stat(graph)).size !== LAYA_MODEL_BYTES ||
          (await fs.stat(tokenizer)).size !== LAYA_TOKENIZER_BYTES) throw new Error('Laya 模型或分词器不完整')
        return graph
      }
    }
    if (configs.length === 1) return configs[0]
    return ''
  }

  private inferName(zipUri: string, configPath: string, targetDir: string): string {
    const fromDirectory = this.nameFromConfigDirectory(configPath, targetDir)
    if (fromDirectory.length > 0) {
      return fromDirectory
    }
    const fromZip = stripMnnSuffix(this.cleanFileName(zipUri))
    return fromZip.length > 0 ? fromZip : 'Imported MNN Model'
  }

  private inferNameFromDirectory(configPath: string, targetDir: string, directoryName: string): string {
    const fromDirectory = this.nameFromConfigDirectory(configPath, targetDir)
    if (fromDirectory.length > 0) {
      return fromDirectory
    }
    const fromDirectoryName = stripMnnSuffix(directoryName)
    return fromDirectoryName.length > 0 ? fromDirectoryName : 'Imported MNN Model'
  }

  private cleanFileName(path: string): string {
    const normalized = decodeURIComponent(path)
    const segments = normalized.split('/')
    let fileName = segments.length > 0 ? segments[segments.length - 1] : ''
    const queryIndex = fileName.indexOf('?')
    if (queryIndex >= 0) {
      fileName = fileName.substring(0, queryIndex)
    }
    if (fileName.toLowerCase().endsWith('.zip')) {
      fileName = fileName.substring(0, fileName.length - 4)
    }
    return fileName.trim()
  }

  private nameFromConfigDirectory(configPath: string, targetDir: string): string {
    const normalizedTargetDir = `${targetDir}/`
    if (!configPath.startsWith(normalizedTargetDir)) {
      return ''
    }
    const relativeConfigPath = configPath.substring(normalizedTargetDir.length)
    const parts = relativeConfigPath.split('/')
    if (parts.length < 2) {
      return ''
    }
    return stripMnnSuffix(parts[parts.length - 2])
  }

  private async normalizeImportedProfile(profile: ModelProfile): Promise<ModelProfile> {
    if (this.reranker || this.embedding || this.decision) return profile
    let normalizedSupportsImage = profile.supportsImage
    if (profile.configPath !== undefined && profile.configPath.length > 0) {
      try {
        const detectedSupportsImage = await this.detectSupportsImage(profile.configPath)
        const candidateSupportsImage = profile.supportsImage || detectedSupportsImage
        const preflight = await this.preflightService.validate(profile.configPath, candidateSupportsImage)
        if (preflight.compatible) {
          normalizedSupportsImage = candidateSupportsImage
        }
      } catch (_) {}
    }
    const normalizedName = stripMnnSuffix(profile.name)
    const normalizedSystemPrompt = profile.systemPrompt === LEGACY_IMPORTED_MODEL_PROMPT ?
      DEFAULT_IMPORTED_MODEL_PROMPT :
      profile.systemPrompt
    const normalizedShortName = resolveImportedShortName(normalizedName, profile.shortName)
    const shouldRefreshShortName = normalizedShortName !== profile.shortName
    const normalizedChatFormat = CHAT_FORMAT_MNN_AUTO
    const normalizedPromptTemplate = ''
    const normalizedStopSequence = ''
    const hasTemplateOverride = false
    if (
      normalizedName !== profile.name ||
      normalizedSystemPrompt !== profile.systemPrompt ||
      profile.chatFormat !== normalizedChatFormat ||
      (profile.promptTemplate ?? '') !== normalizedPromptTemplate ||
      (profile.stopSequence ?? '') !== normalizedStopSequence ||
      profile.templateOverride !== hasTemplateOverride ||
      profile.supportsImage !== normalizedSupportsImage ||
      shouldRefreshShortName
    ) {
      return {
        id: profile.id,
        name: normalizedName,
        shortName: normalizedShortName,
        directoryName: profile.directoryName,
        description: profile.description,
        supportsImage: normalizedSupportsImage,
        systemPrompt: normalizedSystemPrompt,
        source: profile.source,
        configPath: profile.configPath,
        chatFormat: normalizedChatFormat,
        promptTemplate: normalizedPromptTemplate,
        stopSequence: normalizedStopSequence,
        templateOverride: hasTemplateOverride,
        editable: profile.editable,
        removable: profile.removable
      }
    }
    return profile
  }

  private async detectSupportsImage(configPath: string): Promise<boolean> {
    const normalized = configPath.replace(/\\/g, '/')
    const suffix = '/config.json'
    if (!normalized.toLowerCase().endsWith(suffix)) {
      return false
    }
    const llmConfigPath = `${normalized.substring(0, normalized.length - suffix.length)}/llm_config.json`
    if (!await this.exists(llmConfigPath)) {
      return false
    }
    try {
      return inferSupportsImageFromLlmConfig(await fs.readText(llmConfigPath))
    } catch (_) {
      return false
    }
  }

  private isSafeImportedProfile(profile: ModelProfile, importRoot: string): boolean {
    if (profile.source !== IMPORTED_MODEL_SOURCE || profile.configPath === undefined || profile.configPath.length <= 0) {
      return false
    }
    if (profile.directoryName.length <= 0 || profile.directoryName.indexOf('/') >= 0 || profile.directoryName.indexOf('\\') >= 0) {
      return false
    }
    if (profile.directoryName.indexOf('..') >= 0) {
      return false
    }
    return profile.configPath.startsWith(`${importRoot}/`)
  }

  private isSafeImportedDirectoryName(name: string): boolean {
    if (name.length <= 0 || name.indexOf('/') >= 0 || name.indexOf('\\') >= 0) {
      return false
    }
    return name.indexOf('..') < 0
  }

  private hasImportedDirectory(profiles: ModelProfile[], directoryName: string): boolean {
    return profiles.some((profile: ModelProfile) => profile.directoryName === directoryName)
  }

  private hasImportedConfigPath(profiles: ModelProfile[], configPath: string): boolean {
    return profiles.some((profile: ModelProfile) => profile.configPath === configPath)
  }

  private async deletePathRecursive(path: string): Promise<void> {
    const stat = await fs.stat(path)
    if (stat.isFile()) {
      await fs.unlink(path)
      return
    }
    if (!stat.isDirectory()) {
      return
    }
    const names = await fs.listFile(path)
    for (let index = 0; index < names.length; index++) {
      await this.deletePathRecursive(`${path}/${names[index]}`)
    }
    await fs.rmdir(path)
  }
}
