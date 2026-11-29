import { CodeRun } from '../utils/codeHighlight'

@Component
export struct CodeBlockText {
  @Prop text: string = ''
  @Prop runs: CodeRun[] = []
  @Prop ink: ResourceColor = $r('app.color.code_text')
  @Prop dark: boolean = false
  @Prop selectable: boolean = false
  @Prop textLineHeight: number = 19
  onSelectionChange: (start: number, end: number) => void = () => {}

  private inkFor(style: string): ResourceColor {
    switch (style) {
      case 'keyword': return this.dark ? '#D7A6F5' : '#6F278F'
      case 'string': return this.dark ? '#8BD7AF' : '#116B48'
      case 'number': return this.dark ? '#F0B679' : '#9A4B0F'
      case 'comment': return this.dark ? '#A5B8CC' : '#536174'
      case 'function': return this.dark ? '#9BBEFF' : '#2459A8'
      default: return this.ink
    }
  }

  build() {
    Text() {
      if (this.runs.length > 0) {
        ForEach(this.runs, (run: CodeRun) => {
          Span(run.text).fontFamily('monospace').fontSize(13).fontColor(this.inkFor(run.style))
        }, (run: CodeRun, index: number) => `${index}:${run.style}:${run.text}`)
      } else {
        Span(this.text).fontFamily('monospace').fontSize(13).fontColor(this.ink)
      }
    }
    .width('100%').fontSize(13).fontFamily('monospace').lineHeight(this.textLineHeight)
    .textContentAlign(TextContentAlign.TOP)
    .wordBreak(WordBreak.BREAK_WORD)
    .copyOption(this.selectable ? CopyOptions.LocalDevice : CopyOptions.None)
    .textSelectable(this.selectable ? TextSelectableMode.SELECTABLE_FOCUSABLE : TextSelectableMode.UNSELECTABLE)
    .onTextSelectionChange((start: number, end: number) => this.onSelectionChange(start, end))
  }
}
