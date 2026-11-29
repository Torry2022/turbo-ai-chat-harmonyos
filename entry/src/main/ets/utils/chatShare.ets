import { ChatMessage } from '../models/ChatTypes'
import { parseAssistantText } from './thinking'
import { MarkdownBlock, parseLightMarkdown } from './markdown'

export interface ChatShareTurn {
  id: number
  order: number
  question: ChatMessage
  reply: ChatMessage
  answer: string
  thinking: string
  blocks: MarkdownBlock[]
  model: string
  day: string
}

export interface ChatShareStatus {
  label: string
  tone: string
}

export function chatShareStatus(message: ChatMessage): ChatShareStatus {
  if (message.generationState === 'stopped' || message.stopReason === 'user_stop') return { label: '已停止生成', tone: 'muted' }
  if (message.stopReason === 'max_tokens') return { label: '达到输出上限', tone: 'warning' }
  if (message.stopReason === 'timeout') return { label: '生成超时', tone: 'warning' }
  if (message.generationState === 'interrupted') return { label: '生成已中断', tone: 'warning' }
  if (message.generationState === 'failed') return { label: '生成失败', tone: 'error' }
  return { label: '', tone: '' }
}

export function canShareChatReply(message: ChatMessage): boolean {
  return message.role === 'assistant' && message.kind !== 'notice' && message.generationState !== 'generating' &&
    parseAssistantText(message.content).answer.trim().length > 0
}

export function collectChatShareTurns(messages: ChatMessage[]): ChatShareTurn[] {
  const turns: ChatShareTurn[] = []
  let question: ChatMessage | undefined
  let order = 0
  for (const message of messages) {
    if (message.kind === 'notice') continue
    if (message.role === 'user') {
      question = message
      order++
    } else if (question && canShareChatReply(message)) {
      const parts = parseAssistantText(message.content)
      const timestamp = message.completedAt ?? message.createdAt
      const day = timestamp ? new Date(timestamp) : undefined
      const date = day ? [day.getFullYear(), day.getMonth() + 1, day.getDate()].map(value => String(value).padStart(2, '0')).join('-') : ''
      turns.push({ id: message.id, order, question, reply: message, answer: parts.answer.trim(),
        thinking: parts.thinking.trim(), blocks: parseLightMarkdown(parts.answer),
        model: message.modelName || message.perfMetrics?.configuration?.model?.name || message.modelId || '', day: date })
      question = undefined
    }
  }
  return turns
}

export interface ChatSharePiece {
  kind: string
  index: number
  block?: MarkdownBlock
  text?: string
  label?: boolean
}

function splitShareText(text: string, limit: number): string[] {
  const parts: string[] = []
  let start = 0
  while (start < text.length) {
    let end = Math.min(start + limit, text.length)
    if (end < text.length) {
      const line = text.lastIndexOf('\n', end - 1)
      if (line > start + limit / 2) end = line + 1
      const last = text.charCodeAt(end - 1)
      if (last >= 0xD800 && last <= 0xDBFF) end--
    }
    parts.push(text.slice(start, end))
    start = end
  }
  return parts
}

export function chatSharePieces(turns: ChatShareTurn[], thinking: boolean, metrics: boolean): ChatSharePiece[] {
  const pieces: ChatSharePiece[] = [{ kind: 'top', index: 0 }]
  turns.forEach((turn: ChatShareTurn, index: number) => {
    pieces.push({ kind: 'question', index })
    if (thinking && turn.thinking) {
      splitShareText(turn.thinking, 420).forEach((text: string, part: number) =>
        pieces.push({ kind: 'thinking', index, text, label: part === 0 }))
    }
    pieces.push({ kind: 'answer', index })
    for (const block of turn.blocks) {
      if (block.type === 'table' && block.rows && block.rows.length > 3) {
        for (let row = 0; row < block.rows.length; row += 3) {
          pieces.push({ kind: 'block', index, block: { type: block.type, text: block.text, items: block.items,
            language: block.language, headers: block.headers, rows: block.rows.slice(row, row + 3) } })
        }
      } else if (block.items.length > 8) {
        for (let item = 0; item < block.items.length; item += 8) {
          pieces.push({ kind: 'block', index, block: { type: block.type, text: block.text,
            items: block.items.slice(item, item + 8), language: block.language,
            startNumber: (block.startNumber ?? 1) + item } })
        }
      } else if (block.type !== 'math' && block.text.length > 420) {
        for (const text of splitShareText(block.text, 420)) {
          pieces.push({ kind: 'block', index, block: { type: block.type, text, items: block.items,
            language: block.language } })
        }
      } else {
        pieces.push({ kind: 'block', index, block })
      }
    }
    if (chatShareStatus(turn.reply).label || (metrics && turn.reply.perfMetrics)) pieces.push({ kind: 'tail', index })
  })
  pieces.push({ kind: 'footer', index: 0 })
  return pieces
}
