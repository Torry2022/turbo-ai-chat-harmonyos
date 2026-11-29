import { ChatViewModel } from '../state/ChatViewModel'
import { SortableModelList } from './SortableModelList'
import { ActionButtonStyle } from './ButtonStyles'
import { ParameterSliderStyle } from './ControlStyles'

@Component
export struct EmbeddingModels {
  @ObjectLink viewModel: ChatViewModel
  @Prop renderVersion: number = 0
  @Prop settings: boolean = false
  onDragStateChange: (dragging: boolean) => void = (_dragging: boolean) => {}
  @Prop runtimeExpanded: boolean = false
  onRuntimeExpandedChange: (expanded: boolean) => void = (_expanded: boolean) => {}

  private controlsEnabled(): boolean {
    return !this.viewModel.busy && !this.viewModel.modelLoading && !this.viewModel.embeddingLoading && !this.viewModel.embedder.busy && !this.viewModel.embeddingImporting
  }


  build() {
    Column({ space: 10 }) {
      if (this.settings) {
        Row() {
          Text('运行配置').fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title')).layoutWeight(1)
          Text(this.runtimeExpanded ? '收起 ▲' : '展开 ▼')
            .fontSize(12).fontColor($r('app.color.button_action_text'))
        }.width('100%').onClick(() => {
          this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
            this.onRuntimeExpandedChange(!this.runtimeExpanded)
          })
        })
        if (!this.runtimeExpanded) {
          Text(this.viewModel.embeddingRuntimeChanged() ? '重新加载后生效' : '推理线程')
            .fontSize(11).fontColor($r('app.color.text_model_hint')).width('100%')
        } else {
          Column({ space: 10 }) {
            Text(`推理线程：${this.viewModel.embeddingThreads}`)
              .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            Slider({ value: this.viewModel.embeddingThreads, min: 1, max: this.viewModel.threadMax, step: 1 })
              .attributeModifier(new ParameterSliderStyle()).enabled(this.controlsEnabled() && !this.viewModel.busy && !this.viewModel.modelLoading)
              .onChange((value: number, mode: SliderChangeMode) => {
                this.viewModel.embeddingThreads = Math.round(value)
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.viewModel.settingFeedback(this.viewModel.embeddingRuntimeHint())
                }
              })
            if (this.viewModel.embeddingRuntimeHint().length > 0) {
              Text(this.viewModel.embeddingRuntimeHint())
                .fontSize(11).fontColor($r('app.color.text_model_hint')).width('100%')
            }
            if (this.viewModel.embeddingRuntimeChanged()) {
              Button('重新加载')
                .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
                .width('100%').enabled(this.controlsEnabled() && !this.viewModel.busy && !this.viewModel.modelLoading)
                .onClick(() => this.viewModel.reloadEmbeddingModel())
            }
          }.width('100%').transition(TransitionEffect.OPACITY)
        }
      } else {
        if (this.viewModel.embeddingProfiles.length === 0) {
          Column({ space: 12 }) {
            Image($r('app.media.model_search_empty')).width(36).height(36)
              .fillColor($r('app.color.text_muted')).opacity(0.65).accessibilityLevel('no')
            Text('尚未安装向量模型').fontSize(13).fontColor($r('app.color.text_muted'))
            Button('前往模型广场')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
              .onClick(() => this.viewModel.openModelMarketDialog())
          }.width('100%').height(156).justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
        } else {
          SortableModelList({
            profiles: this.viewModel.orderedSpecializedModels(this.viewModel.embeddingProfiles),
            selectedId: this.viewModel.embeddingSelectedId, loadedId: this.viewModel.embedder.loadedId,
            interactionEnabled: this.controlsEnabled(),
            onSelect: (id: string) => this.viewModel.selectEmbeddingModel(id),
            onMove: (id: string, index: number) => this.viewModel.moveSpecializedModel('embedding', id, index),
            onDragStateChange: this.onDragStateChange
          })
          Text(this.viewModel.recentModelLoadText(this.viewModel.embeddingSelectedId))
            .fontSize(12).lineHeight(18).fontColor($r('app.color.text_muted')).width('100%')
          if (this.viewModel.embeddingLoading) {
            LoadingProgress().width(24).height(24).color($r('app.color.status_good'))
          }
          if (this.viewModel.embedder.loadedId.length === 0) {
            Button('加载当前模型')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
              .width('100%').enabled(this.controlsEnabled() && !!this.viewModel.selectedEmbeddingModel() && !this.viewModel.busy && !this.viewModel.modelLoading)
              .onClick(() => this.viewModel.loadEmbeddingModel())
          } else {
            Button('释放当前模型')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
              .width('100%').enabled(this.controlsEnabled())
              .onClick(() => this.viewModel.releaseEmbeddingModel())
          }
          if (this.viewModel.selectedEmbeddingModel() !== undefined) {
            Button('删除当前模型')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_danger_background'), $r('app.color.button_danger_text')))
              .width('100%').enabled(this.controlsEnabled())
              .onClick(() => this.viewModel.requestDeleteEmbedding())
          }
          if (this.viewModel.embeddingMessage.length > 0) {
            Text(this.viewModel.embeddingMessage).fontSize(12).lineHeight(18)
              .fontColor($r('app.color.text_secondary')).width('100%')
          }
        }
      }
    }.width('100%')
  }
}
