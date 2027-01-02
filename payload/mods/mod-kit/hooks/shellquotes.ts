export type ShellMark = 'bare' | 'opens' | 'closes' | 'single' | 'double' | 'escapes' | 'escaped'

export const shellMarks = (line: string): { marks: ShellMark[]; closed: boolean } => {
  const marks: ShellMark[] = []
  let quote = ''
  for (let at = 0; at < line.length; at++) {
    const ch = line[at] as string
    if (quote === "'") {
      if (ch === "'") quote = ''
      marks.push(ch === "'" ? 'closes' : 'single')
    } else if (ch === '\\' && at + 1 < line.length) {
      marks.push('escapes', 'escaped')
      at++
    } else if (quote === '"') {
      if (ch === '"') quote = ''
      marks.push(ch === '"' ? 'closes' : 'double')
    } else if (ch === '"' || ch === "'") {
      quote = ch
      marks.push('opens')
    } else marks.push('bare')
  }
  return { marks, closed: quote === '' }
}
