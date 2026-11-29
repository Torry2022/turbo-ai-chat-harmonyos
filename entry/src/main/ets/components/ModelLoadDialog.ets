import { ActionButtonStyle } from './ButtonStyles'
import { ChatViewModel } from '../state/ChatViewModel'

import { dialogFade, dialogScale } from './DialogMotion'

@Component
export struct ModelLoadDialog {
  @ObjectLink viewModel: ChatViewModel
  @Prop availableWidth: number = 360
  @Prop availableHeight: number = 640
  @State private loadingSweep: boolean = false

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .focusable(false)
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => {
          this.viewModel.dismissTopDialogIfIdle()
        })

      Column({ space: 14 }) {
        Row({ space: 10 }) {
          Image($r('app.media.app_icon'))
            .width(42)
            .height(42)
            .borderRadius(12)
          Column({ space: 2 }) {
            Text(this.viewModel.modelLoadFailure === undefined ? '加载本地模型' :
              this.viewModel.modelLoadFailure.outcome === 'interrupted' ? '模型加载中断' : '模型加载失败')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Text(this.viewModel.modelLoadDialogName())
              .fontSize(12)
              .fontColor($r('app.color.dialog_subtitle'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        Scroll() {
          Column({ space: 14 }) {
            Text(this.viewModel.modelLoadMessage)
              .fontSize(14)
              .lineHeight(21)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')

            if (this.viewModel.modelLoadFailure === undefined) {
              Stack({ alignContent: Alignment.Start }) {
                if (this.viewModel.modelLoadDialogBusy()) {
                  Row()
                    .width('50%')
                    .height(8)
                    .linearGradient({ direction: GradientDirection.Right,
                      colors: [[Color.Transparent, 0], [$r('app.color.status_good'), 0.5], [Color.Transparent, 1]] })
                    .borderRadius(4)
                    .translate({ x: this.loadingSweep ? '200%' : '-100%' })
                    .animation({ duration: 1800, curve: Curve.Linear, iterations: -1 })
                    .onAppear(() => { this.loadingSweep = true })
                    .onDisAppear(() => { this.loadingSweep = false })
                }
              }
              .width('100%')
              .height(8)
              .backgroundColor($r('app.color.control_track'))
              .borderRadius(4)
              .clip(true)

              Row() {
                Text(this.viewModel.modelLoadDialogBusy() ? `已耗时 ${this.viewModel.modelLoadElapsedSeconds} 秒` :
                  (this.viewModel.modelLoadDialogComplete() ? '已完成' : '等待操作'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
              }
              .width('100%')
            }

          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: Math.max(40, this.availableHeight - 220) })
        .scrollBar(BarState.Auto)

        if (!this.viewModel.modelLoadDialogBusy() && this.viewModel.modelLoadFailure !== undefined) {
          Button('复制诊断信息', { type: ButtonType.Normal })
            .fontSize(13).fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
            .height(32).alignSelf(ItemAlign.Start)
            .onClick(() => {
              const attempt = this.viewModel.modelLoadFailure
              if (attempt !== undefined) this.viewModel.copyModelLoadDiagnostics(attempt)
            })
            .id('copy-model-load-diagnostics')
        }
        if (!this.viewModel.modelLoadDialogBusy() && !this.viewModel.modelLoadDialogComplete()) {
          Row({ space: 10 }) {
            Button('关闭')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
              .layoutWeight(1)
              .onClick(() => {
                this.viewModel.closeModelLoadDialog()
              })
            if (this.viewModel.modelLoadDialogCanStart()) {
              Button(this.viewModel.modelLoadFailure === undefined ? '加载模型' : '重新加载')
                .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
                .layoutWeight(1)
                .onClick(() => {
                  this.viewModel.retryModelFromLoadDialog()
                })
            }
          }
          .width('100%')
        }
      }
      .width(Math.max(1, Math.min(560, this.availableWidth - 32)))
      .constraintSize({ maxHeight: Math.max(1, this.availableHeight - 32) })
      .padding(18)
      .backgroundColor($r('app.color.dialog'))
      .border({ width: 1, color: $r('app.color.border') })
      .borderRadius($r('app.float.dialog_radius'))
      .transition(dialogScale())
    }
    .width('100%')
    .height('100%')
    .transition(dialogFade())
  }
}
