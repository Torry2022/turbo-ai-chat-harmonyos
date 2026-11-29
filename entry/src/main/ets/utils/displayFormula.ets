export interface MathSegment {
  text: string
  denominator?: string
}

interface FormulaGroup {
  text: string
  end: number
}

function readGroup(source: string, start: number): FormulaGroup | undefined {
  if (source[start] !== '{') return undefined
  let depth = 1
  for (let index = start + 1; index < source.length; index++) {
    if (source.charCodeAt(index) === 92 && (source[index + 1] === '{' || source[index + 1] === '}')) {
      index++
    } else if (source[index] === '{') {
      depth++
    } else if (source[index] === '}') {
      depth--
      if (depth === 0) return { text: source.slice(start + 1, index), end: index + 1 }
    }
  }
  return undefined
}

function formulaText(source: string): string {
  return source.replace(/\\(?:text|mathrm|operatorname)\{([^{}]*)\}/g, '$1')
    .replace(/\\(?:left|right)\b/g, '')
    .replace(/\\approx\b/g, '≈').replace(/\\times\b/g, '×').replace(/\\cdot\b/g, '·')
    .replace(/\\leq?\b/g, '≤').replace(/\\geq?\b/g, '≥').replace(/\\neq\b/g, '≠')
    .replace(/\\pi\b/g, 'π').replace(/\\alpha\b/g, 'α').replace(/\\beta\b/g, 'β')
    .replace(/\\(?:[,;:]|quad\b|qquad\b)/g, ' ')
    .replace(/_\{(\d+)\}|_(\d)/g, (_mark: string, group: string, single: string) =>
      Array.from(group || single).map((digit: string) => '₀₁₂₃₄₅₆₇₈₉'.charAt(Number(digit))).join(''))
    .replace(/\^\{(\d+)\}|\^(\d)/g, (_mark: string, group: string, single: string) =>
      Array.from(group || single).map((digit: string) => '⁰¹²³⁴⁵⁶⁷⁸⁹'.charAt(Number(digit))).join(''))
}

export function parseDisplayFormula(source: string): MathSegment[] {
  const result: MathSegment[] = []
  const fraction = /\\(?:frac|dfrac|tfrac)\s*/g
  let end = 0
  let match = fraction.exec(source)
  while (match !== null) {
    const numerator = readGroup(source, fraction.lastIndex)
    const denominator = numerator ? readGroup(source, numerator.end) : undefined
    if (numerator && denominator) {
      if (match.index > end) result.push({ text: formulaText(source.slice(end, match.index)) })
      result.push({ text: formulaText(numerator.text), denominator: formulaText(denominator.text) })
      end = denominator.end
      fraction.lastIndex = end
    }
    match = fraction.exec(source)
  }
  if (end < source.length) result.push({ text: formulaText(source.slice(end)) })
  return result
}
