import { describe, expect, it } from '@ohos/hypium'
import { parseInlineMarkdown, parseLightMarkdown } from '../../../main/ets/utils/markdown'

import { parseDisplayFormula } from '../../../main/ets/utils/displayFormula'

export default function markdownTest(): void {
  describe('MarkdownParser', () => {
    it('normalizesTableColumnsAndPreservesEmptyCells', 0, () => {
      const blocks = parseLightMarkdown('| A | B | C |\n| --- | --- | --- |\n| 1 | | 3 |\n| 4 | 5 |')
      expect(blocks.length).assertEqual(1)
      expect(JSON.stringify(blocks[0].headers)).assertEqual(JSON.stringify(['A', 'B', 'C']))
      expect(JSON.stringify(blocks[0].rows)).assertEqual(JSON.stringify([['1', '', '3'], ['4', '5', '']]))
    })

    it('keepsOrderedListStartNumber', 0, () => {
      const blocks = parseLightMarkdown('3. third\n4. fourth')
      expect(blocks[0].type).assertEqual('ordered-list')
      expect(blocks[0].startNumber).assertEqual(3)
      expect(JSON.stringify(blocks[0].items)).assertEqual(JSON.stringify(['third', 'fourth']))
    })

    it('recognizesStandaloneMathWithoutChangingCodeOrCurrency', 0, () => {
      const source = '$ \\frac{120\\,\\text{ms}}{80\\,\\text{ms}} = \\frac{3}{2} $'
      const blocks = parseLightMarkdown('Before\n' + source + '\nAfter')
      expect(blocks.map((block) => block.type).join(',')).assertEqual('paragraph,math,paragraph')
      const segments = parseDisplayFormula(blocks[1].text)
      expect(segments[0].text).assertEqual('120 ms')
      expect(segments[0].denominator).assertEqual('80 ms')
      expect(segments[2].denominator).assertEqual('2')
      const fence = String.fromCharCode(96).repeat(3)
      expect(parseLightMarkdown(fence + '\n' + source + '\n' + fence)[0].type).assertEqual('code')
      expect(parseLightMarkdown('$120 and $')[0].type).assertEqual('paragraph')
      expect(parseLightMarkdown('$$\nT=t_1\n$$')[0].type).assertEqual('math')
    })

    it('rendersIncompleteInlineCodeDuringStreaming', 0, () => {
      const spans = parseInlineMarkdown('run `hvigorw')
      expect(spans.length).assertEqual(2)
      expect(spans[1].code).assertTrue()
      expect(spans[1].text).assertEqual('hvigorw')
    })

  })
}
