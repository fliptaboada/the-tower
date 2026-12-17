/**
 * Window layouts: the whole window as a tree a renderer draws, kept as a file in the `layouts` collection. Rows and
 * columns split their room by `sizes`, a stack shows one of its panes as tabs, and a leaf is a part of the renderer
 * (its sidebar, its main pane) or a view on a subject. Plain tagged data, checked by `windowLayoutOf`, edited by pure
 * functions over paths; each renderer draws it with its own controls. Decision `window-layouts`.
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
      if (typeof v.of !== 'string' || !v.of) throw new Error(`${at(path)} (view) needs of: a subject key such as "card:<id>", or "selected"`)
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

/** The node at `path`, or undefined when there is none. */
export const winNodeAt = (root: WinNode, path: WinPath): WinNode | undefined =>
  path === ''
    ? root
    : path.split('.').reduce<WinNode | undefined>((node, n) => (node && 'children' in node ? node.children[Number(n)] : undefined), root)

/** Where the node at `path` hangs: its parent's path and its index there; the root has none. */
const parentOf = (path: WinPath): { parent: WinPath; n: number } | undefined => {
  if (path === '') return undefined
  const steps = path.split('.')
  return { parent: steps.slice(0, -1).join('.'), n: Number(steps.at(-1)) }
}

/** `root` with the node at `path` made `f` of it; `path` must name a node. */
const changed = (root: WinNode, path: WinPath, f: (node: WinNode) => WinNode): WinNode => {
  if (path === '') return f(root)
  const [first, ...rest] = path.split('.')
  if (!('children' in root)) throw new Error(`no node at ${path}: ${root.t} has no children`)
  const n = Number(first)
  if (!(n in root.children)) throw new Error(`no node at ${path}`)
  const children = root.children.map((c, i) => (i === n ? changed(c, rest.join('.'), f) : c))
  return { ...root, children } as WinNode
}

/** A row's or column's sizes, even when it gave none. */
const sizesOf = (node: Extract<WinNode, { t: 'row' | 'column' }>): number[] => node.sizes ?? node.children.map(() => 1)

/** Where a pane goes beside another: an edge, `center` meaning in its place, the two swapped. */
export type WinEdge = 'left' | 'right' | 'top' | 'bottom'

const axisOf = (edge: WinEdge): 'row' | 'column' => (edge === 'left' || edge === 'right' ? 'row' : 'column')

/**
 * `root` with `leaf` placed beside the node at `path`, on `edge`, taking half its room: into its row or column when it
 * runs that way, else the two become a new one.
 */
export const winSplit = (root: WinNode, path: WinPath, edge: WinEdge, leaf: WinLeaf): WinNode => {
  const axis = axisOf(edge)
  const before = edge === 'left' || edge === 'top'
  const up = parentOf(path)
  const parent = up && winNodeAt(root, up.parent)
  if (up && parent && parent.t === axis) {
    return changed(root, up.parent, (p) => {
      const line = p as Extract<WinNode, { t: 'row' | 'column' }>
      const sizes = sizesOf(line)
      const half = sizes[up.n] / 2
      const at = before ? up.n : up.n + 1
      const children = [...line.children.slice(0, at), leaf, ...line.children.slice(at)]
      const next = sizes.map((s, i) => (i === up.n ? half : s))
      return { t: line.t, sizes: [...next.slice(0, at), half, ...next.slice(at)], children }
    })
  }
  return changed(root, path, (node) => ({ t: axis, sizes: [1, 1], children: before ? [leaf, node] : [node, leaf] }))
}

/**
 * `root` without the node at `path`: its room goes to its neighbours, and a row, column or stack left with one child
 * becomes that child. The root itself can't be closed.
 */
export const winClose = (root: WinNode, path: WinPath): WinNode => {
  const up = parentOf(path)
  if (!up) throw new Error('the root of a layout can not be closed: a window shows something')
  return changed(root, up.parent, (p) => {
    const line = p as Exclude<WinNode, WinLeaf>
    const children = line.children.filter((_, i) => i !== up.n) as WinNode[]
    if (children.length === 1) return children[0]
    if (line.t === 'stack') return { t: 'stack', open: Math.min(line.open ?? 0, children.length - 1), children: children as WinLeaf[] }
    return { t: line.t, sizes: sizesOf(line).filter((_, i) => i !== up.n), children }
  })
}

/** `root` with the row or column at `path` sharing its room by `sizes`, one positive weight for each child. */
export const winResize = (root: WinNode, path: WinPath, sizes: number[]): WinNode =>
  changed(root, path, (node) => {
    if (node.t !== 'row' && node.t !== 'column') throw new Error(`the node at ${path || 'the root'} is a ${node.t}: only a row or a column has sizes`)
    if (sizes.length !== node.children.length || !sizes.every((s) => s > 0)) throw new Error(`give ${node.children.length} positive sizes`)
    return { ...node, sizes }
  })

/** `root` with the panes at `a` and `b` in each other's place. */
export const winSwap = (root: WinNode, a: WinPath, b: WinPath): WinNode => {
  const one = winNodeAt(root, a)
  const two = winNodeAt(root, b)
  if (!one || !two) throw new Error(`no node at ${!one ? a : b}`)
  return changed(changed(root, a, () => two), b, () => one)
}

/**
 * `root` with the pane at `from` moved beside the node at `to`, on `edge`, or in its place, the two swapped, on
 * `center`: how a pane dropped on another lands.
 */
export const winPlace = (root: WinNode, from: WinPath, to: WinPath, edge: WinEdge | 'center'): WinNode => {
  if (from === to) return root
  if (edge === 'center') return winSwap(root, from, to)
  const leaf = winNodeAt(root, from)
  if (!leaf || (leaf.t !== 'part' && leaf.t !== 'view')) throw new Error(`the node at ${from} is no pane: only a pane is moved`)
  // Mark the target, take the pane out, then find the target again: closing may move it.
  const marked = changed(root, to, (node) => ({ t: 'row', sizes: [1], children: [node], mark: true }) as WinNode)
  const without = winClose(marked, from)
  const target = findMark(without)
  if (target === undefined) throw new Error(`no node at ${to} once the pane is taken out`)
  const unmarked = changed(without, target, (node) => (node as { children: WinNode[] }).children[0])
  return winSplit(unmarked, target, edge, leaf)
}

const findMark = (node: WinNode, path: WinPath = ''): WinPath | undefined => {
  if ((node as { mark?: boolean }).mark) return path
  if (!('children' in node)) return undefined
  for (const [n, c] of node.children.entries()) {
    const found = findMark(c, childPath(path, n))
    if (found !== undefined) return found
  }
  return undefined
}
