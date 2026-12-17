/**
 * Tree views run and drawn in a browser (decision `tree-views`): `treeRunner` runs a render export against the board,
 * keeping the view's state and making its calls; `treeMount` draws its tree in a page with the tower's components, the
 * view's Mount; `hostTrees` runs trees for a renderer that draws them itself (Tower Native), told each tree as data.
 */
import type { Board } from '../bridge/board.ts'
import { settingsOf } from './extensions.ts'
import { esc } from './format.ts'
import { morph } from './morph.ts'
import type { Tower } from './shelf-page.ts'
import { subjectAt, type Subject } from './subjects.ts'
import { actList, partAt, treeOf, type Acts, type TreePart, type Render } from './tree.ts'
import { viewLayer } from './view-parts.ts'
import type { Mount } from './views.ts'

/** `tower.call` for a verb a tree names as data: the tower checks its input. */
const caller = (tower: Tower) => (verb: string, input: Record<string, unknown>) =>
  (tower.call as unknown as (verb: string, body: Record<string, unknown>) => Promise<unknown>)(verb, input)

/** What a tree view shows: its tree, or the problem that kept render from drawing one; `failed`, a call that failed, until the next succeeds. */
export type TreeDrawn = { tree: TreePart; failed?: string } | { problem: string }

/** A tree view's own state, what its `set` acts wrote: the view's while it is drawn, never stored. */
export type TreeState = Record<string, unknown>

/** What the viewer did to a part, by its path (`partAt`): pressed a button or a box, typed in a field or pressed Return in it, flipped a toggle. */
export type TreeEvent = { t: 'press' } | { t: 'type'; text: string } | { t: 'submit' } | { t: 'flip' }

/**
 * Runs `render` (its extension `cap`'s) on each board and on each change of the view's state, telling `drawn` what to
 * show; `event` does what a part's acts say, `call` making the tower's calls and `display` showing a subject, by key,
 * as the renderer does. The view's state starts as `start` and is
 * read back with `state`, so a view mounted again (a reload, Back) picks up where it was.
 */
export function treeRunner(
  render: Render,
  cap: string,
  start: TreeState,
  call: (verb: string, input: Record<string, unknown>) => Promise<unknown>,
  display: (subject: string) => void,
  drawn: (d: TreeDrawn) => void,
) {
  let board: Board | undefined
  let subject: Subject | undefined
  let state = start
  let tree: TreePart | undefined
  let failed: string | undefined
  const draw = () => {
    if (!board || !subject) return
    try {
      tree = treeOf(render(subject, { board, state, settings: settingsOf(board, cap) }))
      drawn(failed === undefined ? { tree } : { tree, failed })
    } catch (e) {
      tree = undefined
      drawn({ problem: (e as Error).message })
    }
  }
  const run = async (acts: Acts) => {
    for (const act of actList(acts)) {
      if (act.t === 'set') {
        state = { ...state, [act.key]: act.value }
        draw()
        continue
      }
      if (act.t === 'display') {
        display(act.subject)
        continue
      }
      try {
        await call(act.verb, act.input)
        failed = undefined
      } catch (e) {
        failed = `${act.verb}: ${(e as Error).message}`
        return draw()
      }
    }
    draw()
  }
  return {
    state: (): TreeState => state,
    update(next: Board, on: Subject) {
      board = next
      subject = on
      draw()
    },
    event(path: string, e: TreeEvent): Promise<void> {
      const part = tree && partAt(tree, path)
      if (e.t === 'press' && part?.t === 'button' && !part.disabled) return run(part.act)
      if (e.t === 'press' && part?.t === 'box' && part.act) return run(part.act)
      if (e.t === 'flip' && part?.t === 'toggle') return run(part.act)
      if (e.t === 'type' && part?.t === 'field') return run({ t: 'set', key: part.name, value: e.text })
      if (e.t === 'submit' && part?.t === 'field' && part.act) return run(part.act)
      return Promise.resolve()
    },
  }
}

const CSS = viewLayer(`:where([data-tree]) {
  display: flex; flex-direction: column; gap: var(--sp-m); padding: var(--sp-l); color: var(--ink); font: var(--fs-m)/1.4 var(--ui);
  & .tv-stack { display: flex; flex-direction: column; gap: var(--sp-m); min-width: 0; }
  & .tv-stack.tv-h { flex-direction: row; flex-wrap: wrap; align-items: center; }
  & .tv-stack.tv-s { gap: var(--sp-xs); } & .tv-stack.tv-l { gap: var(--sp-xl); }
  & .tv-stack.tv-start { align-items: flex-start; } & .tv-stack.tv-center { align-items: center; } & .tv-stack.tv-end { align-items: flex-end; }
  & .tv-box { display: flex; flex-direction: column; gap: var(--sp-xs); min-width: 0; padding: var(--sp-m); background: var(--panel);
    border: 1px solid var(--line); border-radius: var(--radius-card); }
  & .tv-box[data-path] { cursor: pointer; } & .tv-box[data-path]:hover { border-color: var(--line-strong); }
  & .tv-box[data-path]:focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }
  & .tv-text { margin: 0; }
  & .tv-heading { color: var(--heading); font: var(--display-weight) var(--fs-l)/1.2 var(--display); }
  & .tv-muted { color: var(--muted); }
  & .tv-mono { font-family: var(--mono); font-size: var(--fs-s); }
  & .tv-badge { align-self: flex-start; padding: var(--sp-2xs) var(--sp-m); border-radius: var(--radius-pill); font-size: var(--fs-s); font-weight: var(--label-weight);
    background: var(--c, var(--panel-2)); color: var(--on, var(--ink)); }
  & .tv-badge[data-tone="needs"] { --c: var(--needs); --on: var(--on-needs); }
  & .tv-badge[data-tone="offered"] { --c: var(--offered); --on: var(--on-offered); }
  & .tv-badge[data-tone="working"] { --c: var(--working); --on: var(--on-working); }
  & .tv-badge[data-tone="ready"] { --c: var(--ready); --on: var(--on-ready); }
  & .tv-badge[data-tone="broken"] { --c: var(--broken); --on: var(--on-broken); }
  & .tv-field { min-width: 12rem; font: inherit; padding: var(--sp-s) var(--sp-m); color: var(--ink); background: var(--panel);
    border: 1px solid var(--line-strong); border-radius: var(--radius-control); }
  & .tv-toggle { display: inline-flex; align-items: center; gap: var(--sp-s); }
  & .tv-progress { display: flex; flex-direction: column; gap: var(--sp-2xs); }
  & .tv-progress progress { width: 100%; accent-color: var(--accent); }
  & hr { width: 100%; margin: 0; border: 0; border-top: 1px solid var(--line); }
  & .tv-problem { margin: 0; color: var(--broken-text); font-family: var(--mono); font-size: var(--fs-s); white-space: pre-wrap; }
}
:where([data-tree][data-scale="row"], [data-tree][data-scale="chip"]) {
  padding: 0; gap: var(--sp-xs); font-size: var(--fs-s);
  & .tv-stack { gap: var(--sp-s); } & .tv-stack.tv-l { gap: var(--sp-m); }
  & .tv-heading { font-size: var(--fs-m); }
  & .tv-progress { flex: 1; min-width: 4rem; }
  & button { padding: var(--sp-2xs) var(--sp-m); font-size: var(--fs-s); }
  & .tv-field { min-width: 0; flex: 1; padding: var(--sp-2xs) var(--sp-s); }
}`)

const childrenHtml = (children: TreePart[], path: string, scope: string): string =>
  children.map((c, n) => partHtml(c, path === '' ? String(n) : `${path}.${n}`, scope)).join('')

/** A part as html, each control carrying its path; a field's id, under `scope`, keeps its focus across a redraw. */
export const partHtml = (part: TreePart, path: string, scope: string): string => {
  const at = `data-path="${path}"`
  switch (part.t) {
    case 'stack':
      return `<div class="tv-stack${part.axis === 'h' ? ' tv-h' : ''}${part.gap && part.gap !== 'm' ? ` tv-${part.gap}` : ''}${part.align ? ` tv-${part.align}` : ''}">${childrenHtml(part.children, path, scope)}</div>`
    case 'box':
      return part.act
        ? `<div class="tv-box" role="button" tabindex="0" ${at}>${childrenHtml(part.children, path, scope)}</div>`
        : `<div class="tv-box">${childrenHtml(part.children, path, scope)}</div>`
    case 'text':
      return `<p class="tv-text${part.style && part.style !== 'body' ? ` tv-${part.style}` : ''}">${esc(part.text)}</p>`
    case 'badge':
      return `<span class="tv-badge"${part.tone ? ` data-tone="${part.tone}"` : ''}>${esc(part.text)}</span>`
    case 'button':
      return `<button type="button" ${at}${part.primary ? ' class="primary"' : ''}${part.disabled ? ' disabled' : ''}>${esc(part.label)}</button>`
    case 'field':
      return `<input class="tv-field" type="text" id="${esc(`${scope}/field:${path}`)}" ${at} value="${esc(part.value)}"${part.placeholder ? ` placeholder="${esc(part.placeholder)}"` : ''}>`
    case 'toggle':
      return `<label class="tv-toggle"><input type="checkbox" ${at}${part.on ? ' checked' : ''}>${esc(part.label)}</label>`
    case 'progress':
      return `<div class="tv-progress">${part.label ? `<span class="tv-muted">${esc(part.label)}</span>` : ''}<progress max="1" value="${part.value}"></progress></div>`
    case 'divider':
      return '<hr>'
  }
}

/** What a tree view shows, as html. */
export const drawnHtml = (d: TreeDrawn, scope: string): string =>
  'problem' in d
    ? `<p class="tv-problem">This view's render failed: ${esc(d.problem)}</p>`
    : `${d.failed ? `<p class="tv-problem">${esc(d.failed)}</p>` : ''}${partHtml(d.tree, '', scope)}`

/**
 * A tree view's Mount, for its module to export beside render: `export const mount = treeMount(render)`. It draws the
 * tree in the page with the tower's components, as the manifest's `export` names it, while `tree` names render for a
 * renderer that draws the tree itself.
 */
export const treeMount =
  (render: Render): Mount =>
  (host, ctx) => {
    const cap = (host.dataset.view ?? '').split('/')[0]
    host.dataset.tree = ''
    if (ctx.scale) host.dataset.scale = ctx.scale
    const style = host.ownerDocument.createElement('style')
    style.textContent = CSS
    const body = host.ownerDocument.createElement('div')
    host.replaceChildren(style, body)
    // What it kept is its state, as `kept` below answered it when this view was last left here.
    const runner = treeRunner(render, cap, (ctx.kept as TreeState | undefined) ?? {}, caller(ctx.tower), (key) => ctx.kit.display(key), (d) =>
      morph(body, drawnHtml(d, ctx.scope)),
    )
    const pathOf = (e: Event) => (e.target as HTMLElement).closest<HTMLElement>('[data-path]')?.dataset.path
    const on = (type: string, fn: (e: Event, path: string) => void) =>
      host.addEventListener(type, (e) => {
        const path = pathOf(e)
        if (path !== undefined) fn(e, path)
      })
    const pressable = (e: Event) => (e.target as HTMLElement).closest('button, .tv-box[data-path]')
    on('click', (e, path) => pressable(e) && void runner.event(path, { t: 'press' }))
    on('change', (e, path) => (e.target as HTMLInputElement).type === 'checkbox' && void runner.event(path, { t: 'flip' }))
    on('input', (e, path) => void runner.event(path, { t: 'type', text: (e.target as HTMLInputElement).value }))
    on('keydown', (e, path) => {
      const key = (e as KeyboardEvent).key
      const box = (e.target as HTMLElement).matches('.tv-box')
      if (box && (key === 'Enter' || key === ' ')) {
        e.preventDefault()
        void runner.event(path, { t: 'press' })
      } else if (!box && key === 'Enter') void runner.event(path, { t: 'submit' })
    })
    runner.update(ctx.board, ctx.subject)
    return { update: (board, subject) => runner.update(board, subject), kept: () => runner.state(), close: () => host.replaceChildren() }
  }

/** A tree a renderer runs for a view on a subject: its module's URL, the export that renders and the extension it is of. */
export type HostedTree = { module: string; export: string; cap: string; subject: string }

/**
 * Runs tree views on the board this page follows, for a renderer that draws them itself: `mount` one under an id,
 * `event` on one, `close` it; `drawn` is told each one's tree, a problem that kept it from drawing, or `gone` once its
 * subject left the board; `display`, a subject a press asked the renderer to show, by key.
 */
export function hostTrees(tower: Tower, drawn: (id: string, d: TreeDrawn | { gone: true }) => void, display: (subject: string) => void) {
  const runners = new Map<string, { runner: ReturnType<typeof treeRunner>; subject: string }>()
  let board: Board | undefined
  const update = (id: string) => {
    const hosted = runners.get(id)
    if (!board || !hosted) return
    const subject = subjectAt(board, hosted.subject)
    if (subject) hosted.runner.update(board, subject)
    else drawn(id, { gone: true })
  }
  tower.subscribe((next) => {
    board = next
    for (const id of runners.keys()) update(id)
  })
  return {
    async mount(id: string, tree: HostedTree) {
      const exported = ((await import(tree.module)) as Record<string, unknown>)[tree.export]
      if (typeof exported !== 'function') return drawn(id, { problem: `${tree.module} exports no function ${tree.export}` })
      // Mounted again over a running one (its module reloaded on a restart), it keeps that one's state.
      const runner = treeRunner(exported as Render, tree.cap, runners.get(id)?.runner.state() ?? {}, caller(tower), display, (d) => runners.has(id) && drawn(id, d))
      runners.set(id, { runner, subject: tree.subject })
      update(id)
    },
    event: (id: string, path: string, e: TreeEvent) => runners.get(id)?.runner.event(path, e),
    close: (id: string) => void runners.delete(id),
  }
}
