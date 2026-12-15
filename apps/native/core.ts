/**
 * Runs in JavaScriptCore. Reuse the same reducers as Tower's other renderers without a DOM.
 * Only the fields painted by the native window cross into Swift, never whole board snapshots or patches.
 */
import { callOf, can, cardSubject, cardsOf, changedBoard, crewFoldsOf, crewTreeIn, floorSubject, goneHome, goneHomeLine, hiresBy, sentHome, shownSubject, type Board, type Card, type Subject } from '/lib/board.js'
import { shownFrom } from '/lib/brief.js'
import { addedTidyOf, branchLine, current, extensionTitle, gistOf, letGoAsk, offDutyVerb, pastCount, resumeAllAsk, sendHomeAsk, shownTitle, statusName, statusWord, strandedOf, tidiedLine, tidyRows, verbHint, verbLabel, worktreeBranch, WORKTREE_STATE_NAME } from '/lib/cards.js'
import { extensionsInOrder } from '/lib/extensions-panel.js'
import type { BoardMsg, ChangeMsg } from '/lib/client.js'
import { terminalTheme } from '/lib/design.js'
import { mediaTypeOf } from '/lib/files.js'
import { addedCommandOf, commandOf, PANES, type KeyPress, type Keys } from '/lib/keys.js'
import { actionId, actionWords, addedActions, badgeGlyphOf, drawnEntry, exemptionsOf, glyphOf, hashOf, headRanked, isCommand, lineId, offeredIn, pickView, rankedActions, rankedBadges, rankedLines, shownTabHref, viewsOf, type Layout } from '/lib/layout.js'
import { loop } from '/lib/machine.js'
import { SHELL_SCROLLBACK, terminalBytes, termHandlers, termOpening, type TermEffect, type TermEvent } from '/lib/terminal.js'
import { ICON } from '/lib/view.js'
import { plain } from '/lib/words.js'
import type { Pin, ShownPin } from '../../extensions/pins/pins.ts'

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

/** The same actions as the Extensions group of subjectMenu. Project them directly for rows so
 * scrolling a floor doesn't require building every conversation's menu for every board patch.
 * A pin identifies a whole command or verb. A click identifies one particular offer, args included. */
function contributions(board: Board, subject: Subject, layout: Layout) {
  const offered = addedActions(board, subject)
  const badges = rankedBadges(board, subject)
  const exemptions = exemptionsOf(board, subject)
  const row = drawnEntry(layout['card.row'])
  const head = drawnEntry(layout['card.head'])
  const lines = subject.kind === 'card' ? rankedLines(board, (subject.value as Card).id, row) : []
  if (!offered.length && !badges.length && !lines.length && !exemptions.length) return
  const actions = offered.map((action, i) => {
    const words = actionWords(board, action)
    const pin = actionId(action)
    return {
      id: pin + '#' + i, pin, ...words, glyph: glyphOf(board, action),
      pinned: head?.pinned?.includes(pin) ?? false,
      ...(isCommand(action) ? { signature: JSON.stringify([action, words]) } : { verb: action.verb, body: JSON.stringify(action.call) }),
    }
  })
  const ranked = rankedActions(offered, head)
  const slots = head?.actions === undefined ? ranked.length : head.actions + ranked.filter(r => r.pinned).length
  const header = subject.kind === 'card' ? headRanked(badges.slice(0, head?.badges), ranked.slice(0, slots))
    .map(item => item.t === 'badge' ? 'badge-' + badges.indexOf(item.badge) : actions[offered.indexOf(item.ranked.action)].id) : []
  const wrap = row?.overflow === 'wrap'
  const pins = lines.filter(l => row?.pinned?.includes(lineId(l))).length
  const count = wrap && row?.onScreen !== false ? lines.length : (row?.lines ?? 1) + pins
  return {
    key: subject.key, actions, header,
    badges: [...exemptions, ...badges].map((badge, i) => ({
      id: 'badge-' + (i - exemptions.length), ...badge, glyph: badgeGlyphOf(badge),
      exempt: i < exemptions.length,
    })),
    lines: lines.map((line, i) => ({ id: i, pin: lineId(line), text: line.text, pinned: i < pins })),
    rowLines: Math.min(count, lines.length),
    rowBadges: exemptions.length + Math.min(wrap ? badges.length : row?.badges ?? 2, badges.length),
  }
}

/** The Pins board fold outlives a worker's card. A document stays pinned by its original
 * session and target, but its latest showing can belong to a resumed worker. */
function sidebarPins(board: Board, views: ReturnType<typeof viewsOf>) {
  const part = board.x?.pins as { pins: Pin[]; shown?: ShownPin[] } | undefined
  if (!Array.isArray(part?.pins)) return []
  const entries: (Pin | ShownPin)[] = [...part.pins, ...(part.shown ?? [])]
  const readers = views.filter(v => v.cap === 'tower' && v.on.includes('shown'))
  return entries.sort((a, b) => b.at - a.at).map(pin => {
    const floor = board.floors.find(f => f.id === pin.project)?.name ?? pin.project
    if (!('target' in pin)) return { ...pin, floor, title: pin.callsign, worker: pin.session, page: '#' + pin.session }
    const worker = pin.subject?.slice('shown:'.length).split('/')[0] ?? pin.session
    // The page can look up an archived card by ID. Its short form for files needs a live
    // card, so use the full address with the showing's key and the reader for its type.
    const type = pin.target.startsWith('/') ? mediaTypeOf(pin.target) : 'text/uri-list'
    const reader = pin.subject && pickView(board, readers, undefined, { kind: 'shown', key: pin.subject, value: { type } })
    const page = reader && hashOf({ view: 'tower/card', subject: 'card:' + worker, pane: { view: reader.id, subject: pin.subject } })
    return { ...pin, floor, worker, page }
  })
}

/** Floor menus use the same subjects, calls and locations as the page. Keep the exact plan
 * on Tidy, so clicking an old menu can never authorize a new set of removals. */
function floorMenu(board: Board, f: Board['floors'][number]) {
  const subject = floorSubject(f).key
  const editor = callOf(f, 'editor')
  const tidy = callOf(f, 'tidy')
  const stranded = strandedOf(f)
  return {
    past: pastCount(f), archive: hashOf({ view: 'tower/archive', subject }),
    collections: f.collections.map(c => ({
      label: c.label, hint: c.description, count: c.items.length,
      hash: hashOf({ view: 'tower/collection', subject: `collection:${f.id}/${c.id}` }),
    })),
    shelf: (f.shelf ?? []).map((s, n) => ({
      label: s.label, ...('link' in s ? { url: s.link } : { hash: hashOf({ view: 'tower/shelf', subject: `shelf:${f.id}/${n}` }) }),
    })),
    directories: [f.hub, ...f.repos], editor: editor && { route: editor[0], body: editor[1] },
    trees: f.worktrees.map(w => ({
      name: w.name, branch: worktreeBranch(w), state: WORKTREE_STATE_NAME[w.state],
      paths: w.state === 'lost' ? [] : w.repos.map(r => r.path),
    })),
    tidy: tidy && {
      body: JSON.stringify(tidy[1]), route: tidy[0],
      rows: tidyRows(f, Date.now(), addedTidyOf(board, f)).map(({ what, does, title }) => ({ what, does, title })),
    },
    resume: stranded.length ? {
      question: resumeAllAsk(f, stranded),
      calls: stranded.map(c => {
        const [route, body] = callOf(c, 'carry-on') ?? callOf(c, 'resume')!
        return { id: c.id, label: c.callsign, route, body: JSON.stringify(body) }
      }),
    } : undefined,
  }
}

/** The reply includes skipped items and any extension that could not apply its part. */
export const tidyReport = (reply: string) => ({ text: tidiedLine(JSON.parse(reply)) })

/** The menu bar can answer one choice by label or a command whose full text it shows.
 * Plans, writes, multi-part questions and screens without a call belong in the terminal. */
function menuWait({ id, key, since, call, asked }: Board['waiting'][number]) {
  const wait = { id, key, since, call }
  if (!call || !asked) return wait
  if (asked.t === 'permission' && asked.touches.t === 'command' && !asked.writes) {
    return { ...wait, asked: { text: 'Run ' + asked.tool + '?', detail: asked.description, command: asked.touches.value } }
  }
  if (asked.t === 'question' && asked.questions.length === 1) {
    const [question] = asked.questions
    if (!question.many) return { ...wait, asked: { text: question.text, options: question.options } }
  }
  return wait
}

function windowOf(board: Board, viewer: string, layout: Layout) {
  const dock = board.extensions.find(e => e.provides === 'dock' && e.state === 'started')
  const available = viewsOf(board)
  const views = available.filter(v => v.cap !== 'tower' || ['tower/brief', 'tower/changes', 'tower/shown'].includes(v.id))
  const everyone = cardsOf(board)
  const everywhere = hiresBy(everyone)
  const adds: Record<string, ReturnType<typeof contributions>> = {}
  const collect = (subject: Subject) => {
    const items = contributions(board, subject, layout)
    if (items) adds[subject.key] = items
    return subject
  }
  const floors = [...board.floors].reverse().map((f, index) => {
    collect(floorSubject(f))
    const { rows, ordered } = crewsOn(f.cards, everyone, everywhere)
    const cards = ordered.map(c => {
      const offered = offeredIn(views, { id: 'card.panes', subject: 'card', holds: ['views'], scale: 'pane' }, {},
        ['region', 'run', 'display', 'go', 'bus', 'toast', 'notice', 'confirm', 'href', 'now'], collect(cardSubject(c)))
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
        enteredAt: c.enteredAt, panels, askAnswers: !board.runtimes[c.runtime].absent.includes('askAnswers'),
        // The board already keeps the most recent showing per target, in chronological order.
        shown: c.shown.map(s => ({
          id: collect(shownSubject(c, s)).key, label: shownTitle(s), target: s.target, kind: s.kind,
          href: shownTabHref(c, s), session: shownFrom(c.lineage, s)?.mark,
        })).reverse(),
        agents: c.subagentRuns.filter(run => run.running).map(run => run.description),
      }
    })
    const shell = callOf(f, 'shell')
    return { id: f.id, number: board.floors.length - index, name: f.name, color: f.color, spawn: can(f, 'spawn'),
      shell: shell && { route: shell[0], body: shell[1] }, menu: floorMenu(board, f), cards, rows }
  })
  return {
    floors, adds, keys: board.keys, waiting: board.waiting.map(menuWait),
    shells: board.shells.map(({ id, cwd }) => ({ id, cwd })), shellHistory: SHELL_SCROLLBACK,
    askKeys: board.asks.map(a => a.key),
    pins: sidebarPins(board, available),
    active: board.viewers.active, selected: board.viewers.selected?.[viewer],
    config: board.config,
    extensions: extensionsInOrder(board.extensions).map(e => ({
      id: e.id, title: e.title, version: e.version, bundled: e.bundled, state: e.state,
      provides: e.provides, hint: extensionTitle(e), problems: e.problems.filter(p => p.level !== 'info').length,
      hash: hashOf({ view: 'tower/extensions', subject: 'board', args: [e.id] }),
    })),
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

/** Load the library's symbols once, separately from board traffic. */
export const glyphs = () => ICON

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
  let layout: Layout = {}
  const [major, minor] = REQUIRED_API.split('.').map(Number)
  return (line: string | null, settings: string) => {
    if (line === null) {
      layout = JSON.parse(settings)
      return held ? JSON.stringify(windowOf(held, viewer, layout)) : null
    }
    const msg: BoardMsg | ChangeMsg = JSON.parse(line)
    const [speaks, version] = msg.v.split('.').map(Number)
    if (speaks !== major || !(version >= minor)) throw new Error('This build needs Tower API ' + REQUIRED_API + '. The server speaks ' + msg.v + '.')
    if ('error' in msg) throw new Error(msg.error.message)
    if ('change' in msg && !held) throw new Error('A board change arrived before its snapshot.')
    held = 'board' in msg ? msg.board : changedBoard(held!, msg.change)
    return JSON.stringify(windowOf(held, viewer, layout))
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
