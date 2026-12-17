// The window as a layout (decision `window-layouts`): the layouts extension's `page` setting names an item of the
// `layouts` collection, and the page draws its tree in place of its own frame. Its parts, the sidebar and the main
// pane, move into the panes that name them; a view pane mounts a view on its subject. With no layout named, the page
// keeps its own frame. A file that fails its check keeps the last good one drawn, its problem said above it.
import { cardSubject, settingsOf, subjectAt } from '/lib/board.js'
import { leavesOf, windowLayoutOf } from '/lib/layout.js'
import { esc } from '/lib/words.js'

/**
 * @import { Board, Card, Subject } from '/lib/board.js'
 * @import { Tower } from '/lib/client.js'
 * @import { WindowLayout, WinLeaf, WinNode, WinPath } from '/lib/layout.js'
 */

/** The page's parts a layout places, by the id a `part` pane names. */
const PART_IDS = ['sidebar', 'main']

/**
 * @param {{
 *   tower: Tower,
 *   board: () => Board,
 *   selected: () => string | undefined,
 *   card: (id: string) => Card | undefined,
 *   panes: { hostOf: (key: string, subject: Subject, view: string | undefined) => HTMLElement, keep: (keys: Set<string>) => void },
 *   redraw: () => void,
 * }} deps
 */
export function windowLayout(deps) {
  const { tower, board, selected, card, panes, redraw } = deps
  const home = /** @type {HTMLElement} */ (document.getElementById('side-split'))
  /** @type {Record<string, HTMLElement>} */
  const parts = { sidebar: /** @type {HTMLElement} */ (document.querySelector('aside.side')), main: /** @type {HTMLElement} */ (document.getElementById('main')) }
  /** Where each part sits in the page's own frame, a panel of the split: where it goes back. @type {Record<string, HTMLElement>} */
  const homes = {}
  /** Every part back in the page's own frame. */
  const goHome = () => {
    for (const id of PART_IDS) if (homes[id] && parts[id].parentElement !== homes[id]) homes[id].append(parts[id])
  }

  /** The item read last, `<id> <modifiedAt>`: a change of either reads it again. @type {string | undefined} */
  let wanted
  /** The last layout that passed its check, and what is wrong with the one named now. @type {WindowLayout | undefined} */
  let good
  /** @type {string | undefined} */
  let problem
  /** The tab each stack shows, as the viewer picked it, by the stack's path. @type {Map<WinPath, number>} */
  const opened = new Map()
  /** The window drawn, and what its skeleton was drawn from. @type {HTMLElement | undefined} */
  let root
  /** @type {string | undefined} */
  let drawnFrom

  /** @param {string} id @param {string} sig */
  const read = async (id, sig) => {
    try {
      const next = windowLayoutOf(JSON.parse(await tower.text(`collection/_tower/layouts/${encodeURIComponent(id)}`)))
      if (wanted !== sig) return
      good = next
      problem = undefined
    } catch (e) {
      if (wanted !== sig) return
      problem = `The layout ${id}: ${/** @type {Error} */ (e).message}`
    }
    redraw()
  }

  /** Back to the page's own frame: its parts in it, the layout's views closed. */
  const unmount = () => {
    if (!root) return
    goHome()
    home.hidden = false
    root.remove()
    root = undefined
    drawnFrom = undefined
    panes.keep(new Set())
  }

  /** What a view pane shows: its subject, or why it has none. @param {Extract<WinLeaf, { t: 'view' }>} leaf @returns {Subject | string} */
  const subjectOfLeaf = (leaf) => {
    if (leaf.of === 'selected') {
      const id = selected()
      const c = id ? card(id) : undefined
      return c ? cardSubject(c) : 'Select a worker: this pane shows the one selected.'
    }
    return subjectAt(board(), leaf.of) ?? `${leaf.of} isn't on the board: a worker gone home, or a key mistyped in the layout.`
  }

  /** A pane's name on its stack's tab. @param {WinLeaf} leaf */
  const tabName = (leaf) => {
    if (leaf.t === 'part') return leaf.id
    const subject = subjectOfLeaf(leaf)
    const on = typeof subject === 'string' ? leaf.of : subject.kind === 'card' ? /** @type {Card} */ (subject.value).callsign : subject.key
    return leaf.view ? `${leaf.view.split('/').at(-1)} · ${on}` : on
  }

  /** The skeleton of `node` at `path`: rows and columns, stacks with their tabs, an empty slot per pane shown. @param {WinNode} node @param {WinPath} path @returns {string} */
  const skeleton = (node, path) => {
    const at = (/** @type {number} */ n) => (path === '' ? String(n) : `${path}.${n}`)
    if (node.t === 'part' || node.t === 'view') return `<div class="win-pane" data-pane="${esc(path)}"></div>`
    if (node.t === 'stack') {
      const open = Math.min(opened.get(path) ?? node.open ?? 0, node.children.length - 1)
      const tabs = node.children.map((c, n) => `<button class="win-tab${n === open ? ' on' : ''}" data-win-stack="${esc(path)}" data-win-tab="${n}">${esc(tabName(c))}</button>`).join('')
      return `<div class="win-stack"><div class="win-tabs" role="tablist">${tabs}</div>${skeleton(node.children[open], at(open))}</div>`
    }
    const sizes = node.sizes ?? node.children.map(() => 1)
    return `<div class="win-${node.t}">${node.children.map((c, n) => `<div class="win-cell" style="flex: ${sizes[n]} 1 0">${skeleton(c, at(n))}</div>`).join('')}</div>`
  }

  /** Draws `layout`: its skeleton again when it changed, then each shown pane filled. @param {WindowLayout} layout */
  const draw = (layout) => {
    if (!root) {
      for (const id of PART_IDS) homes[id] ??= /** @type {HTMLElement} */ (parts[id].parentElement)
      root = Object.assign(document.createElement('div'), { className: 'win', id: 'window' })
      home.before(root)
      home.hidden = true
    }
    const html = skeleton(layout.root, '')
    const from = `${problem ?? ''}\n${html}`
    if (from !== drawnFrom) {
      drawnFrom = from
      // The parts go back home first, so a skeleton drawn again never drops them with the old one.
      goHome()
      const unplaced = Object.assign(document.createElement('div'), { className: 'win-unplaced', hidden: true })
      root.replaceChildren(
        ...(problem ? [Object.assign(document.createElement('div'), { className: 'win-problem', textContent: `${problem}. Showing ${layout.title}, the last good one.` })] : []),
        Object.assign(document.createElement('div'), { className: 'win-body', innerHTML: html }),
        unplaced,
      )
    }
    const shown = new Set()
    const placed = new Set()
    for (const { path, leaf } of leavesOf(layout.root)) {
      const slot = /** @type {HTMLElement | null} */ (root.querySelector(`[data-pane="${CSS.escape(path)}"]`))
      if (!slot) continue
      if (leaf.t === 'part') {
        const part = parts[leaf.id]
        slot.dataset.part = leaf.id
        if (!part) slot.textContent = `This page has no part "${leaf.id}": it draws ${PART_IDS.join(' and ')}.`
        else if (part.parentElement !== slot) slot.replaceChildren(part)
        if (part) placed.add(leaf.id)
        continue
      }
      const subject = subjectOfLeaf(leaf)
      if (typeof subject === 'string') {
        slot.replaceChildren(Object.assign(document.createElement('p'), { className: 'win-empty', textContent: subject }))
        continue
      }
      shown.add(path)
      const host = panes.hostOf(path, subject, leaf.view)
      if (host.parentElement !== slot) slot.replaceChildren(host)
    }
    const unplaced = /** @type {HTMLElement} */ (root.querySelector('.win-unplaced'))
    for (const id of PART_IDS) if (!placed.has(id) && parts[id].parentElement !== unplaced) unplaced.append(parts[id])
    panes.keep(shown)
  }

  /** Draws the window as the setting and the item stand now: called on each paint of the page. */
  function paint() {
    const setting = /** @type {Record<string, unknown> | undefined} */ (settingsOf(board(), 'layouts'))?.page
    const id = typeof setting === 'string' ? setting.trim() : ''
    if (!id) {
      wanted = undefined
      good = undefined
      problem = undefined
      return unmount()
    }
    const item = board().collections.find((c) => c.id === 'layouts')?.items.find((i) => i.id === id)
    if (!item) {
      wanted = undefined
      problem = `No layout ${id} in the layouts collection: name one of ${board().collections.find((c) => c.id === 'layouts')?.items.map((i) => i.id).join(', ') || 'its items'}`
    } else if (`${id} ${item.modifiedAt}` !== wanted) {
      wanted = `${id} ${item.modifiedAt}`
      void read(id, wanted)
    }
    if (!good) return unmount()
    draw(good)
  }

  document.addEventListener('click', (e) => {
    const tab = /** @type {HTMLElement | null} */ (/** @type {Element} */ (e.target).closest('[data-win-tab]'))
    if (!tab) return
    opened.set(/** @type {string} */ (tab.dataset.winStack), Number(tab.dataset.winTab))
    paint()
  })

  /** The note the sidebar draws while the layout named can't be drawn and none was before it: the page's own frame is drawn. */
  const noteHtml = () => (problem && !good ? `<span class="layout-problems" tabindex="0" data-tip="${esc(problem)}">the window layout can't be drawn: the page's own window instead</span>` : '')

  return { paint, noteHtml }
}
