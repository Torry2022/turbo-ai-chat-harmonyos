import fs from '@ohos.file.fs'
import { util } from '@kit.ArkTS'
import { ChatAnswerVersion, chatImageUris, setChatImages, ChatMessage } from '../models/ChatTypes'
import { ChatConversation, ChatConversationOrigin, ChatConversationSummary, ChatHistoryIndex, ChatHistorySearchResult } from '../models/ChatHistoryTypes'
import { parseAssistantText } from '../utils/thinking'
import { conversationTitleSignature } from './ConversationTitleService'
import { MarkdownBlock, MarkdownSpan, parseInlineMarkdown, parseLightMarkdown } from '../utils/markdown'
import { ChatArchive, parseChatArchive } from '../utils/chatArchive'

export class ChatHistoryService {
  warning: string = ''
  private root: string = ''
  private queue: Promise<void> = Promise.resolve()
  private summaries: ChatConversationSummary[] = []
  private activeId: string = ''
  private retiredIds: Set<string> = new Set()
  onAttachmentError: () => void = () => {}

  async initialize(filesDir: string): Promise<ChatHistoryIndex> {
    this.root = `${filesDir}/chat-history`
    return this.enqueue(async (): Promise<ChatHistoryIndex> => {
      await this.ensureDirectory(this.root)
      await this.recoverPendingRestore()
      this.summaries = []
      this.activeId = ''
      const indexPath = `${this.root}/index.json`
      for (const suffix of ['', '.bak']) {
        try {
          const index = JSON.parse(await fs.readText(`${indexPath}${suffix}`)) as ChatHistoryIndex
          if (index.version !== 1 || (index.activeId !== '' && !this.validId(index.activeId))) continue
          if (suffix === '.bak') {
            if (await this.exists(indexPath)) await fs.rename(indexPath, `${indexPath}.invalid-${Date.now()}`)
            await fs.rename(`${indexPath}.bak`, indexPath)
          }
          this.activeId = index.activeId
          break
        } catch (_) {
          // Try the previous committed index before rebuilding from records.
        }
      }
      // The index is a cache. Rebuild from records after interrupted writes.
      const names = await fs.listFile(this.root)
      let damaged = false
      for (const name of names) {
        if (!this.validId(name)) continue
        try {
          this.upsertSummary(await this.readRecord(name))
        } catch (_) {
          damaged = true
        }
      }
      if (!this.summaries.some((item: ChatConversationSummary) => item.id === this.activeId)) {
        this.activeId = ''
      }
      await this.writeIndex()
      this.warning = damaged ? '部分历史记录无法读取，其他对话已保留。' : ''
      return this.index()
    })
  }

  list(): ChatConversationSummary[] {
    return this.summaries.slice().sort((a: ChatConversationSummary, b: ChatConversationSummary) => b.updatedAt - a.updatedAt)
  }

  exportArchive(directory: string, conversationId?: string, throughMessageId?: number): Promise<ChatArchive> {
    return this.enqueue(async (): Promise<ChatArchive> => {
      const records: ChatConversation[] = []
      const summaries = conversationId === undefined ? this.list() : this.list().filter(
        (item: ChatConversationSummary) => item.id === conversationId)
      if (conversationId !== undefined && summaries.length === 0) throw new Error('该对话已不存在')
      await this.ensureDirectory(`${directory}/images`)
      for (let index = 0; index < summaries.length; index++) {
        const record = JSON.parse(JSON.stringify(await this.readRecord(summaries[index].id))) as ChatConversation
        if (throughMessageId !== undefined) {
          const end = record.messages.findIndex((message: ChatMessage) => message.id === throughMessageId &&
            message.kind !== 'notice' && message.role === 'assistant')
          if (end < 0) throw new Error('这条消息已不存在')
          record.messages = record.messages.slice(0, end + 1)
        }
        for (const message of record.messages) {
          const images = chatImageUris(message)
          const paths: string[] = []
          for (let position = 0; position < images.length; position++) {
            const relative = `images/${index}-${message.id}${position === 0 ? '' : '-' + position}`
            let source: fs.File | undefined = undefined
            try {
              source = fs.openSync(images[position], fs.OpenMode.READ_ONLY)
              await fs.copyFile(source.fd, `${directory}/${relative}`)
            } catch (_) {
              throw new Error('有图片暂时无法读取，请恢复图片后重试')
            } finally {
              if (source !== undefined) fs.closeSync(source)
            }
            paths.push(relative)
          }
          setChatImages(message, paths)
          message.imageUnavailable = false
        }
        records.push(record)
      }
      const hasMultipleImages = records.some((record: ChatConversation) =>
        record.messages.some((message: ChatMessage) => chatImageUris(message).length > 1))
      return { format: 'turbo-ai-chat-history', version: hasMultipleImages ? 2 : 1,
        createdAt: Date.now(), conversations: records }
    })
  }

  validateArchive(text: string): ChatArchive {
    const archive = parseChatArchive(text)
    archive.conversations.forEach((record: ChatConversation) => this.parseRecord(JSON.stringify(record), record.id))
    return archive
  }

  restoreArchive(archive: ChatArchive, directory: string): Promise<number> {
    return this.restoreRecords(archive, directory).then((records: ChatConversation[]): number => records.length)
  }

  restoreRecords(archive: ChatArchive, directory: string, branchOrigin?: ChatConversationOrigin): Promise<ChatConversation[]> {
    return this.enqueue(async (): Promise<ChatConversation[]> => {
      const records = this.validateArchive(JSON.stringify(archive)).conversations
      for (const record of records) {
        for (const message of record.messages) {
          for (const image of chatImageUris(message)) {
            if (!(await fs.stat(`${directory}/${image}`)).isFile()) throw new Error('备份中的图片不完整')
          }
        }
      }
      await this.recoverPendingRestore()
      const previous = this.summaries.slice()
      const ids = records.map((_record: ChatConversation, index: number): string =>
        `c-restore-${Date.now().toString(36)}-${index}-${Math.random().toString(36).substring(2, 10)}`)
      if (ids.some((id: string) => this.summaries.some((item: ChatConversationSummary) => item.id === id))) {
        throw new Error('未能创建对话，请重试')
      }
      for (const id of ids) {
        if (await this.exists(this.directory(id))) throw new Error('未能创建对话，请重试')
      }
      await this.atomicWrite(`${this.root}/.restore-pending`, JSON.stringify(ids))
      try {
        const importedIds: Map<string, string> = new Map()
        records.forEach((record: ChatConversation, index: number) => importedIds.set(record.id, ids[index]))
        for (let index = 0; index < records.length; index++) {
          const record = records[index]
          record.id = ids[index]
          if (branchOrigin !== undefined) record.origin = branchOrigin
          else if (record.origin !== undefined) {
            record.origin.conversationId = importedIds.get(record.origin.conversationId) ?? ''
          }
          await this.ensureDirectory(this.directory(record.id))
          for (const message of record.messages) {
            const images = chatImageUris(message)
            const paths: string[] = []
            for (let position = 0; position < images.length; position++) {
              const target = `${this.directory(record.id)}/image-${message.id}${position === 0 ? '' : '-' + position}`
              await fs.copyFile(`${directory}/${images[position]}`, target)
              paths.push(target)
            }
            setChatImages(message, paths)
            message.imageUnavailable = false
          }
          await this.atomicWrite(`${this.directory(record.id)}/conversation.json`, JSON.stringify(record))
          this.upsertSummary(record)
        }
        await this.writeIndex()
        await fs.unlink(`${this.root}/.restore-pending`)
        return records
      } catch (error) {
        this.summaries = previous
        await this.recoverPendingRestore()
        await this.writeIndex()
        throw error as Error
      }
    })
  }

  private async recoverPendingRestore(): Promise<void> {
    const journal = `${this.root}/.restore-pending`
    if (!await this.exists(journal)) return
    const ids = JSON.parse(await fs.readText(journal)) as string[]
    if (!Array.isArray(ids) || ids.some((id: string) => typeof id !== 'string' || !/^c-restore-[a-z0-9-]+$/.test(id))) {
      throw new Error('上次恢复尚未完成，请保留应用数据并重试')
    }
    for (const id of ids) {
      if (await this.exists(this.directory(id))) await this.removeDirectory(this.directory(id))
    }
    await fs.unlink(journal)
  }

  load(id: string): Promise<ChatConversation> {
    return this.enqueue(async (): Promise<ChatConversation> => {
      const record = await this.readRecord(id)
      this.activeId = id
      await this.writeIndex()
      return record
    })
  }

  async search(query: string, isCurrent: () => boolean = () => true): Promise<ChatHistorySearchResult[]> {
    const needle = query.trim().replace(/\s+/g, ' ').toLowerCase()
    if (needle.length === 0 || !isCurrent()) return []
    const results: ChatHistorySearchResult[] = []
    const summaries = await this.enqueue(async (): Promise<ChatConversationSummary[]> => this.list())
    let lastYield = Date.now()
    for (let recordIndex = 0; recordIndex < summaries.length; recordIndex++) {
      if (!isCurrent()) return []
      const summary = summaries[recordIndex]
      try {
        const record = await this.enqueue(async (): Promise<ChatConversation | undefined> => {
          if (!isCurrent() || this.retiredIds.has(summary.id)) return undefined
          return this.readRecord(summary.id)
        })
        if (!isCurrent()) return []
        if (record === undefined) continue
        let match: ChatHistorySearchResult | undefined = undefined
        for (const message of record.messages) {
          if (message.kind === 'notice' || (message.role !== 'user' && message.role !== 'assistant')) continue
          const versions = message.answerVersions
          const currentIndex = message.answerVersionIndex ?? 0
          // Search the visible text first; its streaming checkpoint may be newer than the snapshot.
          for (let index = -1; index < (versions?.length ?? 0); index++) {
            if (index === currentIndex) continue
            const content = index < 0 ? message.content : versions![index].content
            const text = this.searchText(message, content)
            const position = text.toLowerCase().indexOf(needle)
            if (position < 0) continue
            const start = Math.max(0, position - 18)
            const end = Math.min(text.length, Math.max(start + 90, position + needle.length))
            const prefix = index >= 0 ? `第 ${index + 1} 版：` : ''
            match = {
              id: summary.id, title: summary.title, createdAt: summary.createdAt, updatedAt: summary.updatedAt,
              modelName: summary.modelName, messageId: message.id,
              answerVersionIndex: versions === undefined ? undefined : index < 0 ? currentIndex : index,
              excerpt: `${prefix}${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}`
            }
            break
          }
          if (match !== undefined) break
        }
        if (match !== undefined) results.push(match)
        else if (record.title.toLowerCase().indexOf(needle) >= 0) {
          results.push({
            id: summary.id, title: summary.title, createdAt: summary.createdAt, updatedAt: summary.updatedAt,
            modelName: summary.modelName, excerpt: ''
          })
        }
      } catch (_) {
        // A damaged record must not prevent searching the remaining conversations.
      }
      // Allow input and rendering between batches even when file reads complete immediately.
      if (Date.now() - lastYield >= 8) {
        await new Promise<void>((resolve) => setTimeout(resolve, 0))
        lastYield = Date.now()
      }
    }
    return isCurrent() ? results.filter((result: ChatHistorySearchResult) => !this.retiredIds.has(result.id)) : []
  }

  private searchText(message: ChatMessage, content: string): string {
    if (message.role === 'user') return content.replace(/\s+/g, ' ').trim()
    const inlineText = (text: string): string =>
      parseInlineMarkdown(text).map((span: MarkdownSpan) => span.text).join('')
    return parseLightMarkdown(parseAssistantText(content).answer).map((block: MarkdownBlock): string => {
      if (block.type === 'code') return block.text
      if (block.type === 'table') {
        return [block.headers ?? [], ...(block.rows ?? [])]
          .map((row: string[]) => row.map(inlineText).join(' ')).join(' ')
      }
      if (block.items.length > 0) return block.items.map(inlineText).join(' ')
      return inlineText(block.text)
    }).join(' ').replace(/\s+/g, ' ').trim()
  }

  save(conversation: ChatConversation): Promise<ChatConversation> {
    // Capture now, before a queued write can observe another UI state.
    const snapshot = JSON.parse(JSON.stringify(conversation)) as ChatConversation
    return this.enqueue(async (): Promise<ChatConversation> => {
      if (this.retiredIds.has(snapshot.id)) throw new Error('该对话已删除')
      const savedTitle = this.summaries.find((item: ChatConversationSummary) => item.id === snapshot.id)
      if (savedTitle?.titleSource === 'manual' ||
        (snapshot.titleSource === 'temporary' && savedTitle?.titleSource === 'generated')) {
        const latest = await this.readRecord(snapshot.id)
        if (latest.titleSource === 'manual' ||
          conversationTitleSignature(latest) === conversationTitleSignature(snapshot)) {
          snapshot.title = latest.title
          snapshot.titleSource = latest.titleSource
        }
      }
      let attachmentFailed = false
      const directory = this.directory(snapshot.id)
      await this.ensureDirectory(directory)
      for (const message of snapshot.messages) {
        const images = chatImageUris(message)
        if (images.length === 0) continue
        const paths: string[] = []
        for (let position = 0; position < images.length; position++) {
          const destination = `${directory}/image-${message.id}${position === 0 ? '' : '-' + position}`
          if (images[position] === destination) {
            paths.push(destination)
            continue
          }
          const temporaryImage = `${destination}.tmp`
          let source: fs.File | undefined = undefined
          try {
            if (!await this.exists(destination)) {
              source = fs.openSync(images[position], fs.OpenMode.READ_ONLY)
              await fs.copyFile(source.fd, temporaryImage)
              await fs.rename(temporaryImage, destination)
            }
            paths.push(destination)
          } catch (_) {
            attachmentFailed = true
            this.onAttachmentError()
            try { if (await this.exists(temporaryImage)) await fs.unlink(temporaryImage) } catch (_) {}
            break
          } finally {
            if (source) fs.closeSync(source)
          }
        }
        message.imageUnavailable = paths.length !== images.length
        setChatImages(message, message.imageUnavailable ? [] : paths)
      }
      await this.atomicWrite(`${directory}/conversation.json`, JSON.stringify(snapshot))
      this.upsertSummary(snapshot)
      this.activeId = snapshot.id
      await this.writeIndex()
      try { await this.pruneAttachments(snapshot) } catch (_) {
        // A cleanup failure must not turn a committed conversation into a failed save.
      }
      if (attachmentFailed) throw new Error('对话文字已保存，但有图片未能保存。请重试。')
      return snapshot
    })
  }

  rename(id: string, title: string): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      const record = await this.readRecord(id)
      record.title = title.trim()
      record.titleSource = 'manual'
      if (!record.title) throw new Error('请输入对话名称')
      await this.atomicWrite(`${this.directory(id)}/conversation.json`, JSON.stringify(record))
      this.upsertSummary(record)
      await this.writeIndex()
    })
  }

  remove(id: string): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.removeRecord(id)
      await this.writeIndex()
    })
  }

  applyGeneratedTitle(id: string, signature: string, title: string, canApply: () => boolean): Promise<boolean> {
    return this.enqueue(async (): Promise<boolean> => {
      if (this.retiredIds.has(id) || !canApply()) return false
      const record = await this.readRecord(id)
      if (record.titleSource !== 'temporary' || conversationTitleSignature(record) !== signature || !canApply()) return false
      record.title = title
      record.titleSource = 'generated'
      await this.atomicWrite(`${this.directory(id)}/conversation.json`, JSON.stringify(record))
      this.upsertSummary(record)
      // Background naming must not change activeId or conversation chronology.
      await this.writeIndex()
      return true
    })
  }

  clear(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      for (const name of await fs.listFile(this.root)) {
        if (this.validId(name)) await this.removeRecord(name)
        else if (name.startsWith('.deleted-c-')) await this.removeDirectory(`${this.root}/${name}`)
      }
      this.activeId = ''
      await this.writeIndex()
    })
  }

  selectEmpty(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      this.activeId = ''
      await this.writeIndex()
    })
  }

  private enqueue<T>(task: () => Promise<T>): Promise<T> {
    const next = this.queue.then(task)
    this.queue = next.then(() => {}, () => {})
    return next
  }

  private validId(id: string): boolean {
    return typeof id === 'string' && /^c-[a-z0-9-]+$/.test(id)
  }

  private directory(id: string): string {
    if (!this.validId(id)) throw new Error('对话标识无效')
    return `${this.root}/${id}`
  }

  private async readRecord(id: string): Promise<ChatConversation> {
    const path = `${this.directory(id)}/conversation.json`
    try {
      return this.parseRecord(await fs.readText(path), id)
    } catch (_) {
      try {
        const record = this.parseRecord(await fs.readText(`${path}.bak`), id)
        // Preserve damaged data for recovery; never replace another conversation.
        if (await this.exists(path)) await fs.rename(path, `${path}.invalid-${Date.now()}`)
        await fs.rename(`${path}.bak`, path)
        return record
      } catch (_) {
        throw new Error('该对话暂时无法读取，记录仍保留在本机。')
      }
    }
  }

  private parseRecord(text: string, id: string): ChatConversation {
    const record = JSON.parse(text) as ChatConversation
    if (record.version !== 1 || record.id !== id || typeof record.title !== 'string' ||
      !Number.isFinite(record.createdAt) || !Number.isFinite(record.updatedAt) || !Array.isArray(record.messages)) {
      throw new Error('历史记录格式不兼容')
    }
    if (record.origin !== undefined && (typeof record.origin.title !== 'string' ||
      typeof record.origin.conversationId !== 'string' || !Number.isSafeInteger(record.origin.messageId) || record.origin.messageId < 1)) {
      throw new Error('对话来源信息无效')
    }
    record.messages.forEach((message: ChatMessage) => {
      if (!Number.isInteger(message.id) || message.id < 1 || typeof message.content !== 'string' ||
        typeof message.role !== 'string' || typeof message.imageUri !== 'string' ||
        (message.imageUris !== undefined && (!Array.isArray(message.imageUris) ||
          message.imageUris.some((uri: string) => typeof uri !== 'string' || uri.length === 0) ||
          message.imageUris[0] !== message.imageUri))) {
        throw new Error('历史消息格式不兼容')
      }
      if (message.answerVersions !== undefined) {
        if (message.role !== 'assistant' || message.kind === 'notice' || !Array.isArray(message.answerVersions) ||
          message.answerVersions.length < 2 || !Number.isInteger(message.answerVersionIndex) ||
          (message.answerVersionIndex ?? -1) < 0 ||
          (message.answerVersionIndex ?? -1) >= message.answerVersions.length) {
          throw new Error('回答版本格式不兼容')
        }
        message.answerVersions.forEach((version: ChatAnswerVersion) => {
          if (!version || typeof version.content !== 'string' || typeof version.time !== 'string' ||
            typeof version.includeInContext !== 'boolean' || typeof version.thinkingExpanded !== 'boolean') {
            throw new Error('回答版本格式不兼容')
          }
        })
      }
    })
    return record
  }

  private upsertSummary(record: ChatConversation): void {
    const replies = record.messages.filter((message: ChatMessage) => message.kind === 'message' && message.role === 'assistant')
    const summary: ChatConversationSummary = {
      id: record.id, title: record.title, titleSource: record.titleSource, createdAt: record.createdAt, updatedAt: record.updatedAt,
      modelName: replies.length > 0 ? replies[replies.length - 1].modelName ?? '' : ''
    }
    this.summaries = [...this.summaries.filter((item: ChatConversationSummary) => item.id !== record.id), summary]
  }

  private index(): ChatHistoryIndex {
    return { version: 1, activeId: this.activeId, conversations: this.list() }
  }

  private writeIndex(): Promise<void> {
    return this.atomicWrite(`${this.root}/index.json`, JSON.stringify(this.index()))
  }

  private async atomicWrite(path: string, content: string): Promise<void> {
    const temporary = `${path}.tmp`
    const backup = `${path}.bak`
    const file = fs.openSync(temporary, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      const data = new util.TextEncoder().encodeInto(content).buffer as ArrayBuffer
      if (content.length > 0 && data.byteLength === 0) throw new Error('对话记录编码失败')
      let offset = 0
      while (offset < data.byteLength) {
        const written = await fs.write(file.fd, data.slice(offset))
        if (written <= 0) throw new Error('写入对话记录失败')
        offset += written
      }
      await fs.fsync(file.fd)
    } finally {
      fs.closeSync(file)
    }
    if (await this.exists(backup)) await fs.unlink(backup)
    if (await this.exists(path)) await fs.rename(path, backup)
    try {
      await fs.rename(temporary, path)
    } catch (error) {
      if (!await this.exists(path) && await this.exists(backup)) await fs.rename(backup, path)
      throw new Error(`${error}`)
    }
  }

  private async pruneAttachments(record: ChatConversation): Promise<void> {
    const directory = this.directory(record.id)
    const keep: Set<string> = new Set(record.messages.flatMap((message: ChatMessage) => chatImageUris(message)))
    const backupPath = `${directory}/conversation.json.bak`
    if (await this.exists(backupPath)) {
      let backup: ChatConversation
      try { backup = this.parseRecord(await fs.readText(backupPath), record.id) } catch (_) { return }
      backup.messages.forEach((message: ChatMessage) => { chatImageUris(message).forEach((uri: string) => { keep.add(uri) }) })
    }
    for (const name of await fs.listFile(directory)) {
      const path = `${directory}/${name}`
      if (/^image-[1-9][0-9]*(?:-[0-9]+)?$/.test(name) && !keep.has(path)) await fs.unlink(path)
    }
  }

  private async removeRecord(id: string): Promise<void> {
    const directory = this.directory(id)
    const tombstone = `${this.root}/.deleted-${id}-${Date.now()}`
    if (await this.exists(directory)) await fs.rename(directory, tombstone)
    this.retiredIds.add(id)
    this.summaries = this.summaries.filter((item: ChatConversationSummary) => item.id !== id)
    if (this.activeId === id) this.activeId = ''
    if (await this.exists(tombstone)) await this.removeDirectory(tombstone)
  }

  private async removeDirectory(path: string): Promise<void> {
    const stat = await fs.stat(path)
    if (!stat.isDirectory()) {
      await fs.unlink(path)
      return
    }
    for (const name of await fs.listFile(path)) await this.removeDirectory(`${path}/${name}`)
    await fs.rmdir(path)
  }

  private async ensureDirectory(path: string): Promise<void> {
    if (!await this.exists(path)) await fs.mkdir(path, true)
  }

  private async exists(path: string): Promise<boolean> {
    try { return await fs.access(path) } catch (_) { return false }
  }
}
