/**
 * Tree views (decision `tree-views`): a view drawn as a tree of parts, plain tagged data its module's render export
 * returns, which every renderer draws with its own controls, the tower page with its components and Tower Native with
 * SwiftUI. The vocabulary is small and grows by addition; an act is what a press does, the view's own state set or a
 * verb of the tower called, so a tree view needs no bridge into any renderer.
 */
import type { Board } from '../bridge/board.ts'
import type { Subject } from './subjects.ts'

/** A part's colour, the board's attention by name: `neutral` the quiet one. */
export type Tone = 'neutral' | 'needs' | 'offered' | 'working' | 'ready' | 'broken'

/**
 * What a press does: `set` the view's own state at `key` to `value`, which draws it again (a field sets its text there
 * as it is typed); `call` a verb of the tower's API with its input, as `tower.call` does; `display` a subject by its
 * key (`card:<id>` a worker), as the renderer's `display` shows it, the worker opened (@since 2.97). A part takes one
 * or a list, done in order, a failed call stopping the rest.
 */
export type Act =
  | { t: 'set'; key: string; value: unknown }
  | { t: 'call'; verb: string; input: Record<string, unknown> }
  | { t: 'display'; subject: string }

/** What a press on a tree part does: one act, or several in order. */
export type Acts = Act | Act[]

/**
 * A part of a tree. `stack` lays its children out down (`v`) or across (`h`), lined up across that by `align`
 * (`start` the top of a row or the left of a column; a row centres them and a column starts them unless told); `box` a
 * framed panel holding its children down, which acts when pressed when it has acts (a card that opens its worker)
 * (`align` and `box` @since 2.97); `text` in a `style`; `badge` a short word
 * in a tone; `button` acts when pressed; `field` is a line of text kept in the view's state at `name` (its `value` what
 * render read there), acting on Return; `toggle` shows `on` and acts when flipped (its acts set what it reads); `progress`
 * a share done, 0 to 1; `divider` a rule.
 */
export type TreePart =
  | { t: 'stack'; axis?: 'v' | 'h'; gap?: 's' | 'm' | 'l'; align?: 'start' | 'center' | 'end'; children: TreePart[] }
  | { t: 'box'; children: TreePart[]; act?: Acts }
  | { t: 'text'; text: string; style?: 'body' | 'heading' | 'muted' | 'mono' }
  | { t: 'badge'; text: string; tone?: Tone }
  | { t: 'button'; label: string; act: Acts; primary?: boolean; disabled?: boolean }
  | { t: 'field'; name: string; value: string; placeholder?: string; act?: Acts }
  | { t: 'toggle'; label: string; on: boolean; act: Acts }
  | { t: 'progress'; value: number; label?: string }
  | { t: 'divider' }

/** What render is handed besides its subject: the board, the view's own state, and its extension's settings. */
export type TreeCtx = { board: Board; state: Readonly<Record<string, unknown>>; settings: unknown }

/** A tree view's render export: the tree it draws of `subject`, read again on each board and each change of its state. */
export type Render = (subject: Subject, ctx: TreeCtx) => TreePart

const TONES: readonly Tone[] = ['neutral', 'needs', 'offered', 'working', 'ready', 'broken']

const fail = (at: string, what: string): never => {
  throw new Error(`${at}: ${what}`)
}

const text = (value: unknown, at: string) => (typeof value === 'string' ? value : fail(at, 'a string'))

const oneOf = <T extends string>(value: unknown, of: readonly T[], at: string): T | undefined =>
  value === undefined || of.includes(value as T) ? (value as T | undefined) : fail(at, `one of ${of.join(', ')}`)

const actsAt = (acts: unknown, at: string): Acts => {
  const one = (act: unknown, here: string): Act => {
    const a = act as Record<string, unknown> | null
    if (a?.t === 'set') return { t: 'set', key: text(a.key, `${here}.key`), value: a.value }
    if (a?.t === 'call') {
      const input = a.input
      if (typeof input !== 'object' || input === null || Array.isArray(input)) fail(`${here}.input`, 'an object')
      return { t: 'call', verb: text(a.verb, `${here}.verb`), input: input as Record<string, unknown> }
    }
    if (a?.t === 'display') return { t: 'display', subject: text(a.subject, `${here}.subject`) }
    return fail(here, "an act: { t: 'set', key, value }, { t: 'call', verb, input } or { t: 'display', subject }")
  }
  return Array.isArray(acts) ? acts.map((a, n) => one(a, `${at}[${n}]`)) : one(acts, at)
}

/**
 * `part` as a tree the renderers draw, checked: what render returned that isn't one fails here, naming where in the
 * tree (`tree.children[2].act`) and what belongs there, so a mistake shows in place of the view and not in a renderer.
 */
export function treeOf(part: unknown, at = 'tree'): TreePart {
  const p = part as Record<string, unknown> | null
  switch (p?.t) {
    case 'stack':
      if (!Array.isArray(p.children)) fail(`${at}.children`, 'a list of parts')
      return {
        t: 'stack',
        axis: oneOf(p.axis, ['v', 'h'] as const, `${at}.axis`),
        gap: oneOf(p.gap, ['s', 'm', 'l'] as const, `${at}.gap`),
        align: oneOf(p.align, ['start', 'center', 'end'] as const, `${at}.align`),
        children: (p.children as unknown[]).map((c, n) => treeOf(c, `${at}.children[${n}]`)),
      }
    case 'box':
      if (!Array.isArray(p.children)) fail(`${at}.children`, 'a list of parts')
      return {
        t: 'box',
        children: (p.children as unknown[]).map((c, n) => treeOf(c, `${at}.children[${n}]`)),
        act: p.act === undefined ? undefined : actsAt(p.act, `${at}.act`),
      }
    case 'text':
      return { t: 'text', text: text(p.text, `${at}.text`), style: oneOf(p.style, ['body', 'heading', 'muted', 'mono'] as const, `${at}.style`) }
    case 'badge':
      return { t: 'badge', text: text(p.text, `${at}.text`), tone: oneOf(p.tone, TONES, `${at}.tone`) }
    case 'button':
      return { t: 'button', label: text(p.label, `${at}.label`), act: actsAt(p.act, `${at}.act`), primary: p.primary === true, disabled: p.disabled === true }
    case 'field':
      return {
        t: 'field', name: text(p.name, `${at}.name`), value: text(p.value, `${at}.value`),
        placeholder: p.placeholder === undefined ? undefined : text(p.placeholder, `${at}.placeholder`),
        act: p.act === undefined ? undefined : actsAt(p.act, `${at}.act`),
      }
    case 'toggle':
      if (typeof p.on !== 'boolean') fail(`${at}.on`, 'true or false')
      return { t: 'toggle', label: text(p.label, `${at}.label`), on: p.on as boolean, act: actsAt(p.act, `${at}.act`) }
    case 'progress':
      if (typeof p.value !== 'number' || !(p.value >= 0 && p.value <= 1)) fail(`${at}.value`, 'a number from 0 to 1')
      return { t: 'progress', value: p.value as number, label: p.label === undefined ? undefined : text(p.label, `${at}.label`) }
    case 'divider':
      return { t: 'divider' }
    default:
      return fail(at, 'a part: stack, box, text, badge, button, field, toggle, progress or divider, by its t')
  }
}

/** The parts by the path a renderer addresses them with, `0.2.1` the second child of the third child of the root's first. */
export const partAt = (tree: TreePart, path: string): TreePart | undefined =>
  path === '' ? tree : path.split('.').map(Number).reduce<TreePart | undefined>((p, n) => (p?.t === 'stack' || p?.t === 'box' ? p.children[n] : undefined), tree)

/** The acts as a list, in order. */
export const actList = (acts: Acts): Act[] => (Array.isArray(acts) ? acts : [acts])
