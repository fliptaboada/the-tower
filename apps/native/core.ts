/**
 * Runs in JavaScriptCore. Reuse the same reducers as Tower's other renderers without a DOM.
 * Only the fields painted by the native window cross into Swift, never whole board snapshots or patches.
 */
import { can, cardSubject, cardsOf, changedBoard, crewFoldsOf, crewTreeIn, goneHome, goneHomeLine, hiresBy, sentHome, shownSubject, type Board, type Card } from '/lib/board.js'
import { shownFrom } from '/lib/brief.js'
import { branchLine, current, gistOf, letGoAsk, offDutyVerb, sendHomeAsk, shownTitle, statusName, statusWord, verbHint, verbLabel } from '/lib/cards.js'
import type { BoardMsg, ChangeMsg } from '/lib/client.js'
import { terminalTheme } from '/lib/design.js'
import { addedCommandOf, commandOf, PANES, type KeyPress, type Keys } from '/lib/keys.js'
import { offeredIn, shownTabHref, viewsOf } from '/lib/layout.js'
import { loop } from '/lib/machine.js'
import { terminalBytes, termHandlers, termOpening, type TermEffect, type TermEvent } from '/lib/terminal.js'
import { plain } from '/lib/words.js'

// The terminal machine ships in the bundle. The server only needs the existing board and routes.
const REQUIRED_API = '2.83'

type CrewRow = {
  kind: 'worker' | 'away' | 'fold'
  worker: string
  guides: boolean[]
  foldedBy?: string
  label?: string
}

/** Same heads, hires and departures as the page. Each guide says whether its branch continues below this row. */
function crewsOn(cards: Card[], everyone: Card[], everywhere: ReturnType<typeof hiresBy>) {
  const rows: CrewRow[] = []
  const ordered: Card[] = []
  const hires = hiresBy(cards)
  const fold = crewFoldsOf(cards)
  const visit = (card: Card, guides: boolean[], foldedBy: string | undefined) => {
    ordered.push(card)
    rows.push({ kind: 'worker', worker: card.id, guides, foldedBy })
    if (foldedBy) {
      const children = hires(card)
      children.forEach((child, i) => visit(child, [...guides, i + 1 < children.length], foldedBy))
      return
    }
    const { drawn, home, folded } = fold(card)
    const away = everywhere(card).filter(child => child.project !== card.project && !goneHome(everyone, child))
    const below = (hasNext: boolean) => [...guides, hasNext || folded > 0]
    drawn.forEach((child, i) => visit(child, below(i + 1 < drawn.length || away.length > 0), undefined))
    away.forEach((child, i) => rows.push({ kind: 'away', worker: child.id, guides: below(i + 1 < away.length) }))
    if (folded) {
      rows.push({ kind: 'fold', worker: card.id, guides: [...guides, false], label: goneHomeLine(folded) })
      home.forEach((child, i) => visit(child, [...guides, i + 1 < home.length], card.id))
    }
  }
  for (const { card, depth } of crewTreeIn(cards, [])) if (!depth) visit(card, [], undefined)
  // A finished independent worker leaves the sidebar, but an open pane and search can still show it.
  const listed = new Set(ordered.map(card => card.id))
  ordered.push(...cards.filter(card => !listed.has(card.id)))
  return { rows, ordered }
}

/** The card supplies every call, including the order in which a running crew goes home. */
function workerActions(card: Card, everyone: Card[]) {
  const actions = []
  for (const action of card.actions) {
    const { verb } = action
    if (verb !== 'resume' && verb !== 'carry-on' && verb !== 'send-home' && verb !== 'let-go') continue
    const calls = verb === 'send-home' ? action.call : [action.call]
    const ask = verb === 'send-home' ? sendHomeAsk(card, sentHome(everyone, card)) : verb === 'let-go' ? letGoAsk(card) : undefined
    actions.push({
      id: verb, label: verbLabel('card', verb), hint: verbHint('card', verb, card), ask,
      calls: calls.map(([route, body]) => ({ route, body })),
    })
  }
  return actions
}

function windowOf(board: Board, viewer: string) {
  const dock = board.extensions.find(e => e.provides === 'dock' && e.state === 'started')
  const views = viewsOf(board).filter(v => v.cap !== 'tower' || ['tower/brief', 'tower/changes', 'tower/shown'].includes(v.id))
  const everyone = cardsOf(board)
  const everywhere = hiresBy(everyone)
  const floors = [...board.floors].reverse().map((f, index) => {
    const { rows, ordered } = crewsOn(f.cards, everyone, everywhere)
    const cards = ordered.map(c => {
      const offered = offeredIn(views, { id: 'card.panes', subject: 'card', holds: ['views'], scale: 'pane' }, {},
        ['region', 'run', 'display', 'go', 'bus', 'toast', 'notice', 'confirm', 'href', 'now'], cardSubject(c))
      const panels = offered
        .filter(v => (v.id !== 'tower/brief' || can(c, 'brief')) && (v.id !== 'tower/shown' || c.shown.length > 0))
        .map(v => ({ id: v.id, label: v.words.label }))
      const prompt = current(c)?.prompt
      const gist = gistOf(c)
      return {
        id: c.id, callsign: c.callsign, project: c.project, floor: f.name,
        runtime: board.runtimes[c.runtime].label, cwd: c.cwd, branch: c.worktree?.branch ?? c.checkout,
        title: (prompt ? plain(prompt) : gist?.text ?? statusName(c)).replace(/\s+/g, ' ').trim().slice(0, 240),
        gist: gist && { kind: gist.kind, text: gist.text.replace(/\s+/g, ' ').trim().slice(0, 400) },
        worktree: branchLine(c), word: statusWord(c),
        actions: workerActions(c, everyone), offDuty: offDutyVerb(c),
        status: statusName(c), attention: c.attention, live: c.live, onDuty: c.onDuty, context: c.context,
        enteredAt: c.enteredAt, panels,
        // The board already keeps the most recent showing per target, in chronological order.
        shown: c.shown.map(s => ({
          id: shownSubject(c, s).key, label: shownTitle(s), target: s.target, kind: s.kind,
          href: shownTabHref(c, s), session: shownFrom(c.lineage, s)?.mark,
        })).reverse(),
        agents: c.subagentRuns.filter(run => run.running).map(run => run.description),
      }
    })
    return { id: f.id, number: board.floors.length - index, name: f.name, color: f.color, spawn: can(f, 'spawn'), cards, rows }
  })
  return {
    floors, keys: board.keys, waiting: board.waiting.map(({ id, key, since }) => ({ id, key, since })),
    askKeys: board.asks.map(a => a.key),
    active: board.viewers.active, selected: board.viewers.selected?.[viewer],
    extensions: board.extensions.map(e => e.id + '/' + e.state),
    titles: Object.fromEntries(board.extensions.map(e => [e.provides, e.title])),
    dock: dock && { id: dock.id, settings: dock.settings },
    runtimes: Object.entries(board.runtimes).map(([id, r]) => ({ id, label: r.label })),
    problem: !board.hostUp ? 'Host offline. Run tower up in a terminal.' : undefined,
  }
}

export const terminalPalette = () => {
  const colors = terminalTheme('dark')
  return [
    colors.black, colors.red, colors.green, colors.yellow, colors.blue, colors.magenta, colors.cyan, colors.white,
    colors.brightBlack, colors.brightRed, colors.brightGreen, colors.brightYellow, colors.brightBlue,
    colors.brightMagenta, colors.brightCyan, colors.brightWhite,
  ]
}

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
  const [major, minor] = REQUIRED_API.split('.').map(Number)
  return (line: string) => {
    const msg: BoardMsg | ChangeMsg = JSON.parse(line)
    const [speaks, version] = msg.v.split('.').map(Number)
    if (speaks !== major || !(version >= minor)) throw new Error('This build needs Tower API ' + REQUIRED_API + '. The server speaks ' + msg.v + '.')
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
  return (event: TermEvent | { type: 'grid'; cols: number; rows: number }) => {
    // SwiftTerm can report its new grid on the next frame during a live drag. A callback may
    // refine a size we own, but must never take control from the terminal in another window.
    const state = machine.state()
    if (event.type === 'grid') {
      if (state.t !== 'owning') return []
      event = { ...event, type: 'fitted', then: '' }
    }
    if (event.type === 'fitted' && !event.then && state.t === 'owning'
        && state.pty.cols === event.cols && state.pty.rows === event.rows) return []
    machine.dispatch(event)
    return effects.splice(0)
  }
}
