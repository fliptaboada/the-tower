// The window layout picker: every layout in the collection with a button that makes it the page's, and one that goes
// back to the page's own window. A tree view, so Tower Native draws it with its own controls; each press is a config
// verb, the same write `tower config` makes.
import { type Board, settingsOf, type Subject } from '/lib/board.js'
import { type Act, type CommandKit, type Render, treeMount, type TreePart } from '/lib/view.js'

/** Which renderer's layout the picker sets: the page's. Tower Native's is set the same way once it draws layouts. */
const RENDERER = 'page'

/** The setting as the config holds it, or undefined when it holds none. */
const current = (board: Board): string | undefined => {
  const value = (settingsOf(board, 'layouts') as Record<string, unknown> | undefined)?.[RENDERER]
  return typeof value === 'string' && value.trim() ? value : undefined
}

/** An item's name for the list: its id without the moment it was kept or its extension. */
const nameOf = (id: string) => id.replace(/^\d{8}T\d{6}Z-/, '').replace(/\.json$/, '')

/** The verb that sets the page's layout to `id`, or takes the setting out when `id` is undefined. */
const writeOf = (was: string | undefined, id: string | undefined): Act => {
  const key = ['extensions', 'layouts', 'settings', RENDERER]
  if (id === undefined) return { t: 'call', verb: 'config/remove', input: { key, was } }
  return was === undefined ? { t: 'call', verb: 'config/add', input: { key, value: id } } : { t: 'call', verb: 'config/set', input: { key, value: id, was } }
}

/** `layouts/picker`, on the board. */
export const picker: Render = (subject) => {
  const board = subject.value as Board
  const items = board.collections.find((c) => c.id === 'layouts')?.items ?? []
  const was = current(board)
  const row = (label: string, note: string, on: boolean, act: Act): TreePart => ({
    t: 'stack', axis: 'h', children: [
      { t: 'text', text: label, style: on ? 'heading' : undefined },
      { t: 'text', text: note, style: 'muted' },
      on ? { t: 'badge', text: 'in use', tone: 'ready' } : { t: 'button', label: 'Use', act },
    ],
  })
  return {
    t: 'stack', gap: 'l', children: [
      { t: 'text', text: 'The tower page shows one window layout. Each is a file in the layouts collection: edit one in place, or keep a new one, and every page redraws.', style: 'muted' },
      row("The page's own window", 'the sidebar and the main pane', was === undefined, writeOf(was, undefined)),
      ...items.map((item) => row(nameOf(item.id), item.from ? `from ${item.from}` : item.keptBy ? `kept by ${item.keptBy.callsign}` : 'kept', item.id === was, writeOf(was, item.id))),
      ...(was !== undefined && !items.some((i) => i.id === was) ? [{ t: 'text', text: `The setting names ${was}, which isn't in the collection: the page draws its own window.`, style: 'muted' } as TreePart] : []),
    ],
  }
}

/** The picker as the tower page mounts it, drawn with the tower's components. */
export const mount = treeMount(picker)

/** `layouts/pick`, on the board: the picker, over the page where the renderer draws a dialog, else in its main pane. */
export const openPicker = ({ kit }: { target: Subject; kit: CommandKit }) => kit.display('board', { view: 'layouts/picker' })
