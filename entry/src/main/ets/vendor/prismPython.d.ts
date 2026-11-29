export interface CodeRun {
  text: string
  style: string
}

export function tokenizePython(source: string): CodeRun[]
