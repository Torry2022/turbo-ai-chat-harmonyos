import { MarkdownBlock } from './markdown'

export const CHAT_TABLE_SCROLL_PREFIX = 'chat-table-scroll-'

export interface MarkdownTableSection {
  columns: number[]
  widths: number[]
}

export function tableColumnWidths(block: MarkdownBlock, measure: (text: string, header: boolean) => number,
  cellPadding: number, minWidth: number, maxWidth: number): number[] {
  const widths: number[] = []
  const includeRow = (row: string[], header: boolean): void => {
    row.forEach((cell: string, column: number) => {
      const width = Math.ceil(measure(cell, header)) + 2 * cellPadding + 2
      widths[column] = Math.min(maxWidth, Math.max(widths[column] ?? minWidth, width))
    })
  }
  if (block.headers) includeRow(block.headers, true)
  block.rows?.forEach((row: string[]) => includeRow(row, false))
  return widths
}

export function tableWidth(widths: number[]): number {
  return widths.reduce((total: number, width: number) => total + width, 0)
}

export function fillTableWidth(widths: number[], available: number): number[] {
  const spare = Math.max(0, Math.floor(available) - tableWidth(widths))
  if (spare === 0 || widths.length === 0) return widths
  const extra = Math.floor(spare / widths.length)
  return widths.map((width: number, column: number) => width + extra + (column < spare % widths.length ? 1 : 0))
}

export function splitTableColumns(widths: number[], available: number): MarkdownTableSection[] {
  if (widths.length === 0) return []
  if (widths.length === 1) return [{ columns: [0], widths: [available] }]
  if (tableWidth(widths) <= available) {
    return [{ columns: widths.map((_width: number, column: number) => column), widths: fillTableWidth(widths, available) }]
  }

  // The first column is the row identifier. Leave room for a data column even when the identifier is long.
  const first = Math.min(widths[0], Math.floor(available / 2))
  const sections: MarkdownTableSection[] = []
  for (let column = 1; column < widths.length;) {
    const columns: number[] = [0]
    const sectionWidths: number[] = [first]
    let used = first
    while (column < widths.length) {
      const width = Math.min(widths[column], available - first)
      if (used + width > available) break
      columns.push(column++)
      sectionWidths.push(width)
      used += width
    }
    sections.push({ columns, widths: [first, ...fillTableWidth(sectionWidths.slice(1), available - first)] })
  }
  return sections
}
