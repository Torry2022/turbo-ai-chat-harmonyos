import { CodeRun, tokenizePython } from '../vendor/prismPython'
export { CodeRun } from '../vendor/prismPython'

const codeCache: Map<string, CodeRun[]> = new Map()
const MAX_CACHED_BLOCKS = 32
const MAX_HIGHLIGHT_LENGTH = 8192
const MAX_RUNS = 1200

export function codeLanguageLabel(info: string): string {
  const name = info.trim().split(/\s+/, 1)[0]
  return /^(?:py|python)(?:3)?$/i.test(name) ? 'Python' : name
}

export function highlightCode(text: string, language: string, closed: boolean): CodeRun[] {
  if (!closed || !text || text.length > MAX_HIGHLIGHT_LENGTH || codeLanguageLabel(language) !== 'Python') return []
  const cached = codeCache.get(text)
  if (cached !== undefined) return cached

  let runs: CodeRun[] = []
  try {
    const tokens = tokenizePython(text)
    if (tokens.length <= MAX_RUNS) runs = tokens
  } catch (_) {
  }
  if (codeCache.size >= MAX_CACHED_BLOCKS) {
    const oldest = codeCache.keys().next()
    if (!oldest.done) codeCache.delete(oldest.value)
  }
  codeCache.set(text, runs)
  return runs
}

export function sliceCodeRuns(runs: CodeRun[], start: number, end: number): CodeRun[] {
  const result: CodeRun[] = []
  let offset = 0
  for (const run of runs) {
    const next = offset + run.text.length
    if (next > start && offset < end) {
      result.push({ text: run.text.slice(Math.max(0, start - offset), end - offset), style: run.style })
    }
    if (next >= end) break
    offset = next
  }
  return result
}
