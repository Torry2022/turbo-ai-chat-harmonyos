export const CLI_CONTROL_PORT: number = 17647

export type CliModelType = 'chat' | 'decision' | 'embedding' | 'rerank'

export interface CliCommand {
  action: string
  type?: CliModelType
  model?: string
  threads?: number
  directory?: string
  fileCount?: number
  totalBytes?: number
  transfer?: string
}

export interface CliModel {
  type: CliModelType
  id: string
  name: string
  directory: string
  installed: boolean
  loaded: boolean
}

export interface CliApiState {
  running: boolean
  starting: boolean
  port: number
  localOnly: boolean
  requiresKey: boolean
  message: string
}

export interface CliModelState {
  type: CliModelType
  loaded: boolean
  id: string
  name: string
  requestedThreads: number
  actualThreads: number
}

export interface CliStatus {
  protocol: number
  version: string
  features: string[]
  maxThreads: number
  ready: boolean
  busy: boolean
  api: CliApiState
  models: CliModelState[]
}

export interface CliModelList {
  models: CliModel[]
}

export interface CliReady {
  directory?: string
  ready: boolean
}

export interface CliImportedModel {
  id: string
  name: string
}

export interface CliScanResult {
  models: CliImportedModel[]
  errors: string[]
}

export class CliControlError extends Error {
  status: number
  code: string

  constructor(status: number, code: string, message: string) {
    super(message)
    this.status = status
    this.code = code
  }
}

export function parseCliCommand(body: string): CliCommand {
  let command: CliCommand
  try {
    command = JSON.parse(body) as CliCommand
  } catch (_) {
    throw new CliControlError(400, 'invalid_request', '控制请求必须是 JSON 对象。')
  }
  if (!command || typeof command.action !== 'string' || !command.action) {
    throw new CliControlError(400, 'invalid_request', '缺少控制命令。')
  }
  if (command.type !== undefined && command.type !== 'chat' && command.type !== 'decision' &&
    command.type !== 'embedding' && command.type !== 'rerank') {
    throw new CliControlError(400, 'invalid_model_type', '模型类型无效。')
  }
  if (command.threads !== undefined && (!Number.isSafeInteger(command.threads) || command.threads < 1)) {
    throw new CliControlError(400, 'invalid_threads', '线程数必须为正整数。')
  }
  if (command.directory !== undefined && (typeof command.directory !== 'string' ||
    !/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,119}$/.test(command.directory) ||
    command.directory.includes('..') || command.directory === 'tmp')) {
    throw new CliControlError(400, 'invalid_directory', '模型目录名称不受支持。')
  }
  if (command.transfer !== undefined && (typeof command.transfer !== 'string' ||
    !/^[a-f0-9]{32}$/.test(command.transfer) || !command.directory)) {
    throw new CliControlError(400, 'invalid_transfer', '模型传输编号无效')
  }
  if (command.transfer && command.action === 'model.scan' &&
    (!Number.isSafeInteger(command.fileCount) || (command.fileCount ?? 0) < 1 ||
     !Number.isSafeInteger(command.totalBytes) || (command.totalBytes ?? 0) < 1)) {
    throw new CliControlError(400, 'invalid_transfer', '缺少模型传输文件数或大小')
  }
  return command
}
