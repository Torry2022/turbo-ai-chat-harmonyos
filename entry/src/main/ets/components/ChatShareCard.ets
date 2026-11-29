import { DisplayFormula } from './DisplayFormula'
import fileUri from '@ohos.file.fileuri'
import { StreamingText } from './StreamingText'
import { ChatSharePiece, ChatShareTurn, chatShareStatus } from '../utils/chatShare'
import { MarkdownBlock } from '../utils/markdown'
import { formatPerfMetrics } from '../utils/generationText'

@Component
export struct ChatShareBadge {
  @Prop label: string = ''
  @Prop tone: string = ''
  @Prop dark: boolean = false

  build() {
    if (this.label.length > 0) {
      Text(this.label).fontSize(11)
        .fontColor(this.tone === 'warning' ? (this.dark ? '#F2B35D' : '#825514') :
          this.tone === 'error' ? (this.dark ? '#FF9E9E' : '#C92A32') : (this.dark ? '#A5BAD0' : '#666666'))
        .backgroundColor(this.tone === 'warning' ? (this.dark ? '#3A2A14' : '#FFF0D4') :
          this.tone === 'error' ? (this.dark ? '#4A2830' : '#FBEAEA') : (this.dark ? '#26384D' : '#E7E7E7'))
        .padding({ left: 7, right: 7, top: 2, bottom: 2 }).borderRadius(4)
    }
  }
}

@Component
export struct ChatShareCard {
  @Prop turns: ChatShareTurn[] = []
  @Prop title: string = ''
  @Prop metrics: boolean = false
  @Prop dark: boolean = false
  @Prop cardWidth: number = 420
  @Prop piece: ChatSharePiece = { kind: 'top', index: 0 }

  private ink(): string { return this.dark ? '#EAF4FF' : '#292929' }
  private muted(): string { return this.dark ? '#A5B8CC' : '#58677A' }
  private rule(): string { return this.dark ? '#314256' : '#DEE5ED' }
  private accent(): string { return this.dark ? '#89B6FF' : '#3268D6' }
  private inset(): string { return this.dark ? '#172838' : '#F0F3F7' }

  private sharedModel(): boolean {
    return this.turns.length > 0 && this.turns.every((turn: ChatShareTurn) => turn.model === this.turns[0].model)
  }

  private sharedDay(): boolean {
    return this.turns.length > 0 && this.turns.every((turn: ChatShareTurn) => turn.day === this.turns[0].day)
  }

  private localMetadata(turn: ChatShareTurn): string {
    const values: string[] = []
    if (!this.sharedModel() && turn.model) values.push(turn.model)
    if (!this.sharedDay() && turn.day) values.push(turn.day)
    return values.join('  /  ')
  }

  private tableColumns(count: number): number[][] {
    const groups: number[][] = []
    for (let start = 1; start < count; start += 3) {
      const group = [0]
      for (let index = start; index < Math.min(count, start + 3); index++) group.push(index)
      groups.push(group)
    }
    return groups.length > 0 ? groups : [[0]]
  }

  @Builder
  private TableRow(row: string[], columns: number[], header: boolean) {
    Row() {
      ForEach(columns, (column: number) => {
        Text(row[column] ?? '').fontSize(12).fontColor(this.ink())
          .fontWeight(header ? FontWeight.Medium : FontWeight.Normal)
          .padding({ left: 5, right: 5, top: 7, bottom: 7 }).layoutWeight(1)
      }, (column: number) => String(column))
    }.width('100%').backgroundColor(header ? (this.dark ? '#203447' : '#E9EEF3') : Color.Transparent)
  }

  @Builder
  private Block(block: MarkdownBlock) {
    if (block.type === 'table') {
      Column({ space: 8 }) {
        ForEach(this.tableColumns(block.headers?.length ?? 1), (columns: number[]) => {
          Column() {
            this.TableRow(block.headers ?? [], columns, true)
            ForEach(block.rows ?? [], (row: string[]) => {
              this.TableRow(row, columns, false)
              Divider().color(this.rule()).strokeWidth(1)
            }, (_row: string[], index: number) => String(index))
          }.width('100%').borderRadius(5).clip(true)
        }, (columns: number[]) => columns.join('-'))
      }.width('100%')
    } else if (block.type === 'math') {
      DisplayFormula({ source: block.text, ink: this.ink(), surfaceColor: this.inset() })
    } else if (block.type === 'code') {
      Column({ space: 5 }) {
        if (block.language) {
          Text(block.language).fontSize(11).fontColor(this.muted()).width('100%').textAlign(TextAlign.End)
        }
        Text(block.text).fontFamily('monospace').fontSize(13).lineHeight(20)
          .fontColor(this.ink()).width('100%').wordBreak(WordBreak.BREAK_WORD)
      }.width('100%').padding(10).backgroundColor(this.inset()).borderRadius(6)
    } else if (block.type === 'horizontal-rule') {
      Divider().color(this.rule())
    } else if (block.type === 'ordered-list' || block.type === 'unordered-list') {
      Column({ space: 4 }) {
        ForEach(block.items, (item: string, index: number) => {
          Row({ space: 6 }) {
            Text(block.type === 'ordered-list' ? String((block.startNumber ?? 1) + index) + '.' : '•')
              .fontSize(14).fontColor(this.muted()).width(22).textAlign(TextAlign.End)
            StreamingText({ text: item, color: this.ink(), textSize: 15, textLineHeight: 23 }).layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top)
        }, (_item: string, index: number) => String(index))
      }.width('100%')
    } else if (block.type === 'blockquote') {
      StreamingText({ text: block.text, color: this.muted(), textSize: 15, textLineHeight: 23 })
        .padding(9).backgroundColor(this.inset()).borderRadius(5)
    } else {
      StreamingText({ text: block.text, bold: block.type === 'heading',
        color: this.ink(), textSize: 15, textLineHeight: 23 })
    }
  }

  @Builder
  private Question(turn: ChatShareTurn, first: boolean) {
    Column({ space: 8 }) {
      if (first) {
        Text('“').fontSize(34).lineHeight(31).fontWeight(FontWeight.Bold).fontColor(this.accent())
      }
      if (turn.question.content.trim()) {
        Text(turn.question.content.trim()).fontSize(first && this.turns.length === 1 ? 24 : 20)
          .fontWeight(FontWeight.Bold).fontColor(this.ink()).width('100%').wordBreak(WordBreak.BREAK_WORD)
      }
      if (turn.question.imageUri && !turn.question.imageUnavailable) {
        Image(turn.question.imageUri.startsWith('/') ? fileUri.getUriFromPath(turn.question.imageUri) : turn.question.imageUri)
          .width('100%').constraintSize({ maxHeight: 320 }).objectFit(ImageFit.Contain).borderRadius(7)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private AnswerLabel(turn: ChatShareTurn) {
    Row({ space: 6 }) {
      Column().width(5).height(5).borderRadius(3).backgroundColor(this.accent())
      Text('回答').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.muted()).flexShrink(0)
      Blank()
      if (this.localMetadata(turn)) {
        Text(this.localMetadata(turn)).fontSize(11).fontColor(this.muted()).textAlign(TextAlign.End).flexShrink(1)
      }
    }.width('100%')
  }

  @Builder
  private Footer() {
    if (this.turns.length > 0 && ((this.sharedModel() && this.turns[0].model) ||
      (this.sharedDay() && this.turns[0].day))) {
      Divider().color(this.rule())
      Row() {
        if (this.sharedModel()) Text(this.turns[0].model).fontSize(11).fontColor(this.muted()).flexShrink(1)
        Blank()
        if (this.sharedDay()) Text(this.turns[0].day).fontSize(11).fontColor(this.muted())
      }.width('100%')
    }
  }

  @Builder
  private Section() {
    if (this.piece.kind === 'top') {
      if (this.title) {
        Text(this.title).fontSize(26).fontWeight(FontWeight.Bold).fontColor(this.ink())
          .width('100%').wordBreak(WordBreak.BREAK_WORD)
        Divider().color(this.rule())
      } else {
        Column().height(1)
      }
    } else if (this.piece.kind === 'question') {
      if (this.piece.index > 0 && this.turns[this.piece.index].order - this.turns[this.piece.index - 1].order > 1) {
        Text('中间省略 ' + (this.turns[this.piece.index].order - this.turns[this.piece.index - 1].order - 1) + ' 轮')
          .fontSize(11).fontColor(this.muted()).width('100%').textAlign(TextAlign.Center).margin({ bottom: 15 })
      }
      this.Question(this.turns[this.piece.index], this.piece.index === 0)
    } else if (this.piece.kind === 'thinking') {
      Column({ space: 4 }) {
        if (this.piece.label) {
          Text('深度思考').fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor(this.dark ? '#A9B9C8' : '#626262')
        }
        Text(this.piece.text ?? '').fontSize(13).lineHeight(20).fontColor(this.dark ? '#92A6B8' : '#626262')
          .width('100%').wordBreak(WordBreak.BREAK_WORD)
      }.alignItems(HorizontalAlign.Start).width('100%').padding(10).borderRadius(8)
        .backgroundColor(this.dark ? '#172331' : '#F1F1F1')
    } else if (this.piece.kind === 'answer') {
      this.AnswerLabel(this.turns[this.piece.index])
    } else if (this.piece.block) {
      this.Block(this.piece.block)
    } else if (this.piece.kind === 'tail') {
      ChatShareBadge({ label: chatShareStatus(this.turns[this.piece.index].reply).label,
        tone: chatShareStatus(this.turns[this.piece.index].reply).tone, dark: this.dark })
      if (this.metrics && this.turns[this.piece.index].reply.perfMetrics) {
        Text(this.statistics(this.turns[this.piece.index])).fontSize(11).lineHeight(17).fontColor(this.muted())
      }
    } else if (this.piece.kind === 'footer') {
      this.Footer()
    }
  }

  private statistics(turn: ChatShareTurn): string {
    return turn.reply.perfMetrics ? formatPerfMetrics(turn.reply.perfMetrics) : ''
  }

  build() {
    Column() {
      Column({ space: 8 }) {
        this.Section()
      }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: 23, right: 23, top: this.piece.kind === 'top' ? (this.title ? 18 : 4) :
            this.piece.kind === 'question' ? (this.piece.index === 0 ? 14 : 30) : 8,
          bottom: this.piece.kind === 'footer' ? 21 : this.piece.kind === 'question' ? 8 : 3 })
        .backgroundColor(this.dark ? '#0D1A28' : '#FDFDFD')
        .borderRadius({ topLeft: this.piece.kind === 'top' ? 14 : 0, topRight: this.piece.kind === 'top' ? 14 : 0,
          bottomLeft: this.piece.kind === 'footer' ? 14 : 0, bottomRight: this.piece.kind === 'footer' ? 14 : 0 })
    }.width(this.cardWidth)
      .padding({ left: 12, right: 12, top: this.piece.kind === 'top' ? 12 : 0, bottom: this.piece.kind === 'footer' ? 12 : 0 })
      .backgroundColor(this.dark ? '#06121F' : '#E9EEF2')
  }
}
