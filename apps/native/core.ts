/**
 * Runs in JavaScriptCore. Reuse the same reducers as Tower's other renderers without a DOM.
 * Only the fields painted by the native window cross into Swift, never whole board snapshots or patches.
 */
import type { Board } from '../../src/bridge/board.ts'
import { changedBoard } from '../../src/shared/board-patch.ts'
import { ansi } from '../../src/shared/design.ts'
import { plain } from '../../src/shared/format.ts'
import { addedCommandOf, commandOf, PANES, type KeyPress, type Keys } from '../../src/shared/keymap.ts'
import { loop } from '../../src/shared/loop.ts'
import { can } from '../../src/shared/offered.ts'
import type { BoardMsg, ChangeMsg } from '../../src/shared/shelf-page.ts'
import { current, gistOf, statusName } from '../../src/shared/status-words.ts'
import { cardSubject } from '../../src/shared/subjects.ts'
import { termHandlers, termOpening, type TermEffect, type TermEvent } from '../../src/shared/term-view.ts'
import { terminalBytes } from '../../src/shared/termkeys.ts'
import { offeredIn, viewsOf } from '../../src/shared/views.ts'

declare const API_VERSION: string

function windowOf(board: Board, viewer: string) {
  const views = viewsOf(board).filter(v => v.cap !== 'tower' || ['tower/brief', 'tower/changes', 'tower/shown'].includes(v.id))
  const floors = board.floors.map(f => ({
    id: f.id, name: f.name, color: f.color, spawn: can(f, 'spawn'),
    cards: f.cards.map(c => {
      const offered = offeredIn(views, { id: 'card.panes', subject: 'card', holds: ['views'], scale: 'pane' }, {},
        ['region', 'run', 'display', 'go', 'bus', 'toast', 'notice', 'confirm', 'href', 'now'], cardSubject(c))
      const panels = offered
        .filter(v => (v.id !== 'tower/brief' || can(c, 'brief')) && (v.id !== 'tower/shown' || c.shown.length > 0))
        .map(v => ({ id: v.id, label: v.words.label }))
      const prompt = current(c)?.prompt
      return {
        id: c.id, callsign: c.callsign, project: c.project, floor: f.name,
        runtime: board.runtimes[c.runtime].label, cwd: c.cwd, branch: c.worktree?.branch ?? c.checkout,
        title: (prompt ? plain(prompt) : gistOf(c)?.text ?? statusName(c)).replace(/\s+/g, ' ').trim().slice(0, 240),
        status: statusName(c), attention: c.attention, live: c.live, onDuty: c.onDuty, context: c.context,
        enteredAt: c.enteredAt, panels,
      }
    }),
  }))
  return {
    floors, keys: board.keys, waiting: board.waiting.map(w => w.id),
    active: board.viewers.active, selected: board.viewers.selected?.[viewer],
    extensions: board.extensions.map(e => e.id + '/' + e.state),
    runtimes: Object.entries(board.runtimes).map(([id, r]) => ({ id, label: r.label })),
    problem: !board.hostUp ? 'Host offline. Run tower up in a terminal.' : undefined,
  }
}

export const terminalPalette = () => Object.values(ansi)

export function keyReader(keys: Keys) {
  return (event: KeyPress) => {
    const id = commandOf(keys, event, 'terminal') ?? addedCommandOf(keys, event, 'terminal')
    if (!id) return {}
    return { command: PANES.find(p => p.command === id)?.view ?? id, bytes: terminalBytes(id) }
  }
}

/** One instance per connection. The server always starts a new stream with a whole board. */
export function boardReader(viewer: string) {
  let held: Board | undefined
  const [major, minor] = API_VERSION.split('.').map(Number)
  return (line: string) => {
    const msg: BoardMsg | ChangeMsg = JSON.parse(line)
    const [speaks, version] = msg.v.split('.').map(Number)
    if (speaks !== major || !(version >= minor)) throw new Error('This build needs Tower API ' + API_VERSION + '. The server speaks ' + msg.v + '.')
    if ('error' in msg) throw new Error(msg.error.message)
    if ('change' in msg && !held) throw new Error('A board change arrived before its snapshot.')
    held = 'board' in msg ? msg.board : changedBoard(held!, msg.change)
    return JSON.stringify(windowOf(held, viewer))
  }
}

/** SwiftTerm executes the same ownership, resize, handoff and input effects as the web terminal. */
export function terminalReader() {
  const effects: TermEffect[] = []
  const emit = (effect: TermEffect) => { effects.push(effect) }
  const machine = loop({
    state: termOpening(), handlers: termHandlers(),
    execute: { open: emit, fit: emit, follow: emit, mode: emit, resize: emit, send: emit, 'timer/start': emit, 'timer/cancel': emit },
  })
  return (event: TermEvent) => {
    machine.dispatch(event)
    return effects.splice(0)
  }
}
