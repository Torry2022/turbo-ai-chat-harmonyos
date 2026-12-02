import fs from '@ohos.file.fs'
import { BuiltinModelFileSpec } from '../models/BuiltinModelDownloadTypes'
import {
  MODEL_PREFLIGHT_FILE_MISSING,
  ExpectedModelFile,
  ModelDirectorySnapshot,
  ModelFileSnapshot,
  ModelPreflightResult,
  validateModelDirectorySnapshot
} from '../utils/modelCompatibility'
import { MnnTemplateService } from './MnnTemplateService'

export class ModelDirectoryPreflightService {
  async validate(
    configPath: string,
    supportsImage: boolean,
    expectedFiles: BuiltinModelFileSpec[] = [],
    requireChatTemplate: boolean = true,
    isEmbedding: boolean = false
  ): Promise<ModelPreflightResult> {
    const modelRoot = this.modelRoot(configPath)
    let files: ModelFileSnapshot[] = []
    try {
      if (modelRoot.length > 0) files = await this.listFilesRecursive(modelRoot, modelRoot)
    } catch (error) {
      return { compatible: false, code: MODEL_PREFLIGHT_FILE_MISSING,
        message: (error as Error).message || '无法读取模型目录', legacyTemplate: false }
    }
    const configText = await this.readTextIfExists(configPath)
    const llmConfigPath = modelRoot.length > 0 ? `${modelRoot}/llm_config.json` : ''
    let llmConfigText = await this.readTextIfExists(llmConfigPath)
    const expected = expectedFiles.map((file: BuiltinModelFileSpec): ExpectedModelFile => {
      return {
        relativePath: file.relativePath,
        sizeBytes: file.relativePath === 'llm_config.json' ? 0 : file.sizeBytes
      }
    })
    let result = validateModelDirectorySnapshot({
      configText,
      llmConfigText,
      files,
      expectedFiles: expected,
      supportsImage,
      requireChatTemplate, isEmbedding
    } as ModelDirectorySnapshot)

    if (requireChatTemplate && result.compatible && result.legacyTemplate) {
      await MnnTemplateService.ensureChatMessagesTemplate(configPath)
      llmConfigText = await this.readTextIfExists(llmConfigPath)
      result = validateModelDirectorySnapshot({
        configText,
        llmConfigText,
        files,
        expectedFiles: expected,
        supportsImage,
        requireChatTemplate, isEmbedding
      } as ModelDirectorySnapshot)
    }
    return result
  }

  async requireCompatible(
    configPath: string,
    supportsImage: boolean,
    expectedFiles: BuiltinModelFileSpec[] = [],
    requireChatTemplate: boolean = true,
    isEmbedding: boolean = false
  ): Promise<void> {
    const result = await this.validate(configPath, supportsImage, expectedFiles, requireChatTemplate, isEmbedding)
    if (!result.compatible) {
      throw new Error(result.message)
    }
  }

  private modelRoot(configPath: string): string {
    const normalized = configPath.replace(/\\/g, '/')
    const suffix = '/config.json'
    if (!normalized.toLowerCase().endsWith(suffix)) {
      return ''
    }
    return normalized.substring(0, normalized.length - suffix.length)
  }

  private async readTextIfExists(path: string): Promise<string> {
    if (path.length <= 0 || !await this.exists(path)) {
      return ''
    }
    try {
      return await fs.readText(path)
    } catch (_) {
      return ''
    }
  }

  private async listFilesRecursive(root: string, current: string): Promise<ModelFileSnapshot[]> {
    if (!await this.exists(current)) {
      return []
    }
    const result: ModelFileSnapshot[] = []
    const names = await fs.listFile(current)
    for (let index = 0; index < names.length; index++) {
      const path = `${current}/${names[index]}`
      const stat = await fs.stat(path)
      if (stat.isDirectory()) {
        const children = await this.listFilesRecursive(root, path)
        children.forEach((child: ModelFileSnapshot) => result.push(child))
      } else if (stat.isFile()) {
        if (stat.size > 0 && stat.size <= 1024 && /\.(weight|mnn|bin|mtok|tokbin)$/i.test(names[index]) &&
          (await this.readTextIfExists(path)).startsWith('version https://git-lfs.github.com/spec/v1')) {
          throw new Error(`${names[index]} 是 Git LFS 指针，请下载完整模型文件后重试`)
        }
        result.push({
          relativePath: path.substring(root.length + 1),
          sizeBytes: stat.size
        })
      }
    }
    return result
  }

  private async exists(path: string): Promise<boolean> {
    try {
      return await fs.access(path)
    } catch (_) {
      return false
    }
  }
}
