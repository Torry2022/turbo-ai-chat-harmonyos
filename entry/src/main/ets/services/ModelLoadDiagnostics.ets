import { common } from '@kit.AbilityKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import hidebug from '@ohos.hidebug'
import preferences from '@ohos.data.preferences'
import { ModelProfile } from '../models/ModelProfile'

export type ModelLoadStage = 'preparing' | 'checking' | 'runtime'
type ModelLoadType = 'chat' | 'decision' | 'rerank' | 'embedding'
type ModelLoadOutcome = 'loading' | 'loaded' | 'failed' | 'interrupted'

export interface ModelLoadAttempt {
  modelId: string
  modelName: string
  modelType: ModelLoadType
  revision?: string
  device: string
  system: string
  appVersion: string
  availableMemoryBytes?: number
  startedAt: number
  stage: ModelLoadStage
  outcome: ModelLoadOutcome
  reason?: string
}

const PREFERENCES_NAME = 'model_load_diagnostics_v1'
const ATTEMPT_KEY = 'last_attempt'

export class ModelLoadDiagnostics {
  private store?: preferences.Preferences
  private current?: ModelLoadAttempt

  restore(context: common.UIAbilityContext): ModelLoadAttempt | undefined {
    try {
      this.store = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME })
      const raw = String(this.store.getSync(ATTEMPT_KEY, ''))
      if (!raw) return undefined
      const attempt = JSON.parse(raw) as ModelLoadAttempt
      if (typeof attempt.modelId !== 'string' || typeof attempt.modelName !== 'string' ||
        typeof attempt.startedAt !== 'number' || !Number.isFinite(new Date(attempt.startedAt).getTime())) return undefined
      if (attempt.outcome === 'failed' || attempt.outcome === 'interrupted') return attempt
      if (attempt.outcome !== 'loading') return undefined
      attempt.outcome = 'interrupted'
      this.current = attempt
      this.persist()
      return attempt
    } catch (_) {
      return undefined
    }
  }

  begin(model: ModelProfile, modelType: ModelLoadType, appVersion: string, revision?: string): void {
    let availableMemoryBytes: number | undefined
    try {
      availableMemoryBytes = Number(hidebug.getSystemMemInfo().availableMem) * 1024
    } catch (_) {}
    this.current = {
      modelId: model.id, modelName: model.name, modelType, revision, device: deviceInfo.productModel,
      system: deviceInfo.displayVersion, appVersion, availableMemoryBytes, startedAt: Date.now(),
      stage: 'preparing', outcome: 'loading'
    }
    this.persist()
  }

  markStage(stage: ModelLoadStage): void {
    if (this.current?.outcome !== 'loading' || this.current.stage === stage) return
    this.current.stage = stage
    this.persist()
  }

  finish(reason?: string): ModelLoadAttempt | undefined {
    if (this.current?.outcome !== 'loading') return undefined
    const safeReason = reason?.replace(/(?:https?:\/\/|(?:file|content):\/\/|\/data\/|\/storage\/)[^\s，。)）]+/gi,
      '[路径已隐藏]').trim().slice(0, 500)
    this.current.outcome = reason === undefined ? 'loaded' : 'failed'
    this.current.reason = safeReason
    this.persist()
    return this.current
  }

  private persist(): void {
    try {
      if (this.current === undefined) return
      this.store?.putSync(ATTEMPT_KEY, JSON.stringify(this.current))
      this.store?.flushSync()
    } catch (_) {
      console.warn('本次模型加载诊断记录未能保存')
    }
  }
}

export function modelLoadDiagnosticText(attempt: ModelLoadAttempt): string {
  const stage = attempt.stage === 'checking' ? '检查模型文件' :
    attempt.stage === 'runtime' ? '初始化推理运行时' : '准备加载'
  const memory = attempt.availableMemoryBytes === undefined ? '未取得' :
    `${(attempt.availableMemoryBytes / 1048576).toFixed(0)} MB`
  return [
    `模型：${attempt.modelName}（${attempt.modelId}）`,
    `模型包版本：${attempt.revision ?? '未记录'}`,
    `设备：${attempt.device}`,
    `系统：${attempt.system}`,
    `应用版本：${attempt.appVersion || '未取得'}`,
    `开始时间：${new Date(attempt.startedAt).toISOString()}`,
    `加载前可用内存：${memory}`,
    `加载阶段：${stage}`,
    `结果：${attempt.outcome === 'interrupted' ? '加载中断，原因未记录' : (attempt.reason ?? '加载失败')}`
  ].join('\n')
}
