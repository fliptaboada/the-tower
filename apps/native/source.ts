/**
 * The local grammars and Tower's diff rules, used by the native text views.
 * JavaScriptCore gets strings, returns UTF-16 ranges, and never runs file contents.
 */
import hljs from 'highlight.js/lib/common'
import type { Emitter } from 'highlight.js'
import { langOf } from '/lib/files.js'
import { fileRows, splitRows, type Row } from '../../src/shared/changes-lines.ts'
import { wordRanges, type CharRange } from '../../src/shared/words.ts'
import type { DiffFile } from '/lib/changes.js'

// Ranges stay compact as they cross to TextKit. Scopes with no special colour
// inherit their parent's colour, e.g. punctuation inside a string.
type Token = [number, number, number]
const styles: Record<string, number> = {
  keyword: 1, selector: 1, meta: 1, tag: 1, operator: 1, doctag: 1,
  string: 2, regexp: 2, link: 2, bullet: 2, symbol: 2, addition: 2,
  number: 3, literal: 3, deletion: 3,
  comment: 4, quote: 4,
  title: 5, section: 5, function: 5, name: 5,
  type: 6, class: 6, built_in: 6, 'title.class': 6, 'title.class.inherited': 6,
  attr: 7, attribute: 7, variable: 7, property: 7, params: 7, subst: 7,
}

type Tokens = Emitter & { ranges: Token[]; offset: number; openNode(name: string): void; closeNode(): void }
// highlight.js calls this factory with new. Its output is just ranges, never markup.
function emitter(): Tokens {
  const ranges: Token[] = []
  const stack: number[] = []
  const startScope = (name: string) => { stack.push(styles[name] ?? styles[name.split('.')[0]] ?? stack.at(-1) ?? 0) }
  const endScope = () => { stack.pop() }
  return {
    ranges, offset: 0, startScope, endScope, openNode: startScope, closeNode: endScope,
    addText(text) {
      const style = stack.at(-1)
      if (style && text.length) ranges.push([this.offset, this.offset + text.length, style])
      this.offset += text.length
    },
    __addSublanguage(child: Tokens) {
      for (const [from, to, style] of child.ranges) ranges.push([this.offset + from, this.offset + to, style])
      this.offset += child.offset
    },
    toHTML: () => '', finalize() {},
  }
}
hljs.configure({ __emitter: emitter as unknown as new () => Tokens })

function tokens(path: string, content: string): Token[] {
  if (content.length > 300_000 || content.split('\n').some(line => line.length > 12000)) return []
  const ext = path.split(/[/.]/).at(-1)!.toLowerCase()
  const language = ext === 'tsx' ? 'ts' : ext === 'jsx' ? 'js' : langOf(path) || ext
  if (!hljs.getLanguage(language)) return []
  return (hljs.highlight(content, { language, ignoreIllegals: true })._emitter as Tokens).ranges
}

export const paint = (path: string, text: string) => JSON.stringify(tokens(path, text))

type Line = { kind: string; text: string; old?: number; now?: number; tokens?: Token[]; words?: CharRange[]; section?: number; expanded?: boolean }
const lineOf = (row: Row): Line => {
  if (row.hunk) return { kind: '@', text: '' }
  return { kind: row.line[0] || ' ', text: row.cls === 'eof' ? row.line : row.line.slice(1), old: row.old, now: row.now }
}

/** Highlight each side with its unchanged prefix, including comments begun above a hunk. */
function colour(path: string, rows: Row[], lines: Line[], side: 'old' | 'now') {
  const starts: [number, Line][] = []
  let content = ''
  for (const [index, row] of rows.entries()) {
    if (row.hunk) {
      if (row.hunk.before?.length) content += row.hunk.before.join('\n') + '\n'
    } else if (row[side] != null) {
      const line = lines[index]
      if (side === 'now' || !row.now) starts.push([content.length, line])
      content += line.text + '\n'
    }
    if (content.length > 300_000) return
  }
  if (!starts.length) return
  const spans = tokens(path, content)
  let i = 0
  for (const [at, line] of starts) {
    const end = at + line.text.length
    while (i < spans.length && spans[i][1] <= at) i++
    for (let j = i; j < spans.length && spans[j][0] < end; j++) {
      const [from, to, style] = spans[j]
      line.tokens ??= []
      line.tokens.push([Math.max(0, from - at), Math.min(end, to) - at, style])
    }
  }
}

/** Split views share a row count, including empty mates and no-newline markers. */
export function diff(json: string, split: boolean, expanded: number[] = []) {
  const file: DiffFile = JSON.parse(json)
  const hunks = file.hunks ?? []
  const open = new Set(expanded)
  // Use only unchanged lines carried by this exact diff, including for a
  // historical commit. They count on both sides of the hunk.
  const projection = hunks.map((hunk, i) => {
    const prefix = hunk.before
    if (!open.has(i) || !prefix?.length) return hunk
    return { ...hunk, old: hunk.old - prefix.length, new: hunk.new - prefix.length,
      before: [], lines: [...prefix.map(s => ' ' + s), ...hunk.lines] }
  })
  const all = fileRows({ ...file, hunks: projection })
  if (hunks.length === 1 && hunks[0].new <= 1 && hunks[0].old <= 1 && !hunks[0].before?.length) all.shift()
  let size = 0
  const stop = all.findIndex((row, i) => i >= 12000 || (size += (row.hunk ? row.hunk.heading : row.line).length) > 1_000_000)
  const rows = stop < 0 ? all : all.slice(0, stop)
  const lines = rows.map(lineOf)
  let section = 0
  for (const line of lines) {
    if (line.kind !== '@') continue
    const hunk = hunks[section]
    const n = hunk.before?.length
    if (n) {
      line.section = section
      line.expanded = open.has(section)
      line.text = (line.expanded ? 'Hide ' : 'Show ') + n + (n === 1 ? ' unchanged line' : ' unchanged lines')
    } else {
      line.text = '−' + hunk.old + '   +' + hunk.new + (hunk.heading ? '    ' + hunk.heading : '')
    }
    section++
  }
  colour(file.path, rows, lines, 'old')
  colour(file.path, rows, lines, 'now')
  const pairs = splitRows(rows)
  for (const pair of pairs) {
    if (pair.hunk != null) continue
    const { old, now } = pair
    if (old == null || now == null || old === now) continue
    const ranges = wordRanges(lines[old].text, lines[now].text)
    if (ranges) { lines[old].words = ranges.old; lines[now].words = ranges.now }
  }
  const gap = { kind: 'gap', text: '' }
  const notice = { kind: '!', text: 'Preview limit reached. Open the file for the remaining lines.' }
  const column = (side: 'old' | 'now') => pairs.map(p => {
    const index = p.hunk ?? p[side]
    return index == null ? gap : lines[index]
  })
  const result = split ? [column('old'), column('now')] : [lines]
  if (stop >= 0) for (const side of result) side.push(notice)
  return JSON.stringify(result)
}
