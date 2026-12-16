/**
 * Window layouts: the whole window as a tree a renderer draws, kept as a file in the `layouts` collection. Rows and
 * columns split their room by `sizes`, a stack shows one of its panes as tabs, and a leaf is a part of the renderer
 * (its sidebar, its main pane) or a view on a subject. Plain tagged data, checked by `windowLayoutOf`, written by hand
 * or by a worker asked to; each renderer draws it with its own controls. Decision `window-layouts`.
 */

/** A part of the renderer, by the name its docs give it (the tower page's `sidebar` and `main`). */
export type PartLeaf = { t: 'part'; id: string }

/**
 * A view on a subject: `of`, a subject key (`card:<id>`, `floor:<id>`) or `selected`, the worker the viewer selects;
 * `view`, the view's id, else the one the renderer picks for the subject at pane scale.
 */
export type ViewLeaf = { t: 'view'; of: string; view?: string }

/** A pane: what a split's or a stack's child holds. */
export type WinLeaf = PartLeaf | ViewLeaf

/**
 * A node of a window layout: a `row` (side by side) or a `column` (one over the other), its room shared by `sizes`, a
 * weight for each child (even when left out); a `stack`, its panes as tabs, `open` the one shown; or a pane.
 */
export type WinNode =
  | WinLeaf
  | { t: 'row' | 'column'; sizes?: number[]; children: WinNode[] }
  | { t: 'stack'; open?: number; children: WinLeaf[] }

/** A window layout as its file holds it: its `title`, and the tree of the window. */
export type WindowLayout = { title: string; root: WinNode }

/** A node's place in the tree: the index of each child from the root, `''` the root, `0.2` the root's first child's third. */
export type WinPath = string

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)

const childPath = (path: WinPath, n: number): WinPath => (path === '' ? String(n) : `${path}.${n}`)

const at = (path: WinPath) => (path === '' ? 'the root' : `the node at ${path}`)

/** Checks one node, failing at the first that isn't one, naming its path and what belongs there. */
const nodeOf = (v: unknown, path: WinPath): WinNode => {
  if (!isObject(v)) throw new Error(`${at(path)} is no node: give an object with t "row", "column", "stack", "part" or "view"`)
  const extra = (allowed: string[]) => Object.keys(v).find((k) => !allowed.includes(k))
  const refuse = (allowed: string[]) => {
    const key = extra(allowed)
    if (key !== undefined) throw new Error(`${at(path)} (${String(v.t)}) has no key "${key}": it takes ${allowed.join(', ')}`)
  }
  switch (v.t) {
    case 'part': {
      refuse(['t', 'id'])
      if (typeof v.id !== 'string' || !v.id) throw new Error(`${at(path)} (part) needs an id, a part of the renderer such as "sidebar" or "main"`)
      return { t: 'part', id: v.id }
    }
    case 'view': {
      refuse(['t', 'of', 'view'])
      if (typeof v.of !== 'string' || !v.of) throw new Error(`${at(path)} (view) needs of: a subject key such as "board", "floor:<id>" or "card:<id>", or "selected"`)
      if (v.view !== undefined && (typeof v.view !== 'string' || !v.view)) throw new Error(`${at(path)} (view) has a view that is no view id: give one such as "tower/terminal", or leave it out`)
      return { t: 'view', of: v.of, ...(typeof v.view === 'string' && { view: v.view }) }
    }
    case 'row':
    case 'column': {
      refuse(['t', 'sizes', 'children'])
      if (!Array.isArray(v.children) || v.children.length === 0) throw new Error(`${at(path)} (${v.t}) needs children: a list of one node or more`)
      const children = v.children.map((c, n) => nodeOf(c, childPath(path, n)))
      if (v.sizes === undefined) return { t: v.t, children }
      if (!Array.isArray(v.sizes) || v.sizes.length !== children.length || !v.sizes.every((s) => typeof s === 'number' && s > 0))
        throw new Error(`${at(path)} (${v.t}) has sizes that don't fit it: give one positive number for each of its ${children.length} children, or leave sizes out`)
      return { t: v.t, sizes: v.sizes as number[], children }
    }
    case 'stack': {
      refuse(['t', 'open', 'children'])
      if (!Array.isArray(v.children) || v.children.length === 0) throw new Error(`${at(path)} (stack) needs children: a list of one pane or more`)
      const children = v.children.map((c, n) => {
        const node = nodeOf(c, childPath(path, n))
        if (node.t !== 'part' && node.t !== 'view') throw new Error(`${at(childPath(path, n))} is a ${node.t} in a stack: a stack holds panes, a part or a view`)
        return node
      })
      if (v.open === undefined) return { t: 'stack', children }
      if (!Number.isInteger(v.open) || (v.open as number) < 0 || (v.open as number) >= children.length)
        throw new Error(`${at(path)} (stack) opens ${String(v.open)}: give the index of one of its ${children.length} children`)
      return { t: 'stack', open: v.open as number, children }
    }
    default:
      throw new Error(`${at(path)} has t ${JSON.stringify(v.t)}: give "row", "column", "stack", "part" or "view"`)
  }
}

/**
 * A window layout's file, checked: a `title` and a `root` node. Throws at the first thing wrong, naming its path and
 * what belongs there; a part may appear once.
 */
export const windowLayoutOf = (value: unknown): WindowLayout => {
  if (!isObject(value)) throw new Error('a window layout is an object: { "title": …, "root": … }')
  const key = Object.keys(value).find((k) => k !== 'title' && k !== 'root')
  if (key !== undefined) throw new Error(`a window layout has no key "${key}": it takes title and root`)
  if (typeof value.title !== 'string' || !value.title) throw new Error('a window layout needs a title: the words it is listed by')
  const root = nodeOf(value.root, '')
  const parts = leavesOf(root).flatMap(({ leaf }) => (leaf.t === 'part' ? [leaf.id] : []))
  const twice = parts.find((p, n) => parts.indexOf(p) !== n)
  if (twice !== undefined) throw new Error(`the part "${twice}" is placed twice: a part of the renderer is drawn once`)
  return { title: value.title, root }
}

/** Every pane of `root`, depth first, each with its path. */
export const leavesOf = (root: WinNode, path: WinPath = ''): { path: WinPath; leaf: WinLeaf }[] =>
  root.t === 'part' || root.t === 'view' ? [{ path, leaf: root }] : root.children.flatMap((c, n) => leavesOf(c, childPath(path, n)))
