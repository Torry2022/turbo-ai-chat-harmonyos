import { MathSegment, parseDisplayFormula } from '../utils/displayFormula'

@Component
export struct DisplayFormula {
  @Prop source: string = ''
  @Prop ink: ResourceColor = $r('app.color.text_body')
  @Prop surfaceColor: ResourceColor = $r('app.color.code_background')

  private segments(): MathSegment[] {
    return parseDisplayFormula(this.source)
  }

  private fractionWidth(segment: MathSegment): number {
    return Math.max(27, Math.min(150, Math.max(segment.text.length, segment.denominator?.length ?? 0) * 9 + 12))
  }

  build() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, alignItems: ItemAlign.Center }) {
      ForEach(this.segments(), (seg: MathSegment) => {
        if (seg.denominator !== undefined) {
          Column({ space: 2 }) {
            Text(seg.text).fontSize(15).fontColor(this.ink).textAlign(TextAlign.Center)
            Row().width('100%').height(1).backgroundColor(this.ink)
            Text(seg.denominator).fontSize(15).fontColor(this.ink).textAlign(TextAlign.Center)
          }.width(this.fractionWidth(seg))
            .padding({ left: 4, right: 4 }).margin({ left: 2, right: 2 })
        } else {
          Text(seg.text).fontSize(17).lineHeight(24).fontColor(this.ink)
            .constraintSize({ maxWidth: '100%' }).wordBreak(WordBreak.BREAK_WORD)
        }
      }, (_seg: MathSegment, index: number) => String(index))
    }.width('100%').padding(10).backgroundColor(this.surfaceColor).borderRadius(6)
      .accessibilityText(this.source)
  }
}
