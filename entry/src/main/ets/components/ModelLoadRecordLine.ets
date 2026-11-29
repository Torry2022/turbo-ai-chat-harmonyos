import { ChatViewModel } from '../state/ChatViewModel'

@Component
export struct ModelLoadRecordLine {
  @ObjectLink viewModel: ChatViewModel
  @Prop modelId: string = ''
  @Prop renderVersion: number = 0

  build() {
    Row({ space: 8 }) {
      Text(this.viewModel.recentModelLoadText(this.modelId, this.renderVersion))
        .fontSize(12).lineHeight(18).fontColor($r('app.color.text_muted'))
        .layoutWeight(1)
      if (this.viewModel.lastModelLoadIssue?.modelId === this.modelId) {
        Button('查看详情', { type: ButtonType.Normal }).fontSize(12).fontColor($r('app.color.link'))
          .height(28).padding({ left: 8, right: 0 }).backgroundColor(Color.Transparent)
          .enabled(!this.viewModel.busy)
          .onClick(() => this.viewModel.openModelLoadIssueDetails(this.modelId))
      }
    }.width('100%')
  }
}
