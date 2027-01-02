/**
 * Runs in JavaScriptCore. Reuse the same reducers as Tower's other renderers without a DOM.
 * Only the fields painted by the native window cross into Swift, never whole board snapshots or patches.
 */
import { callOf, can, cardSubject, cardsOf, changedBoard, crewFoldsOf, crewTreeIn, floorSubject, goneHome, goneHomeLine, heldSubjectHome, hiresBy, findCard, itemKey, sentHome, shownSubject, subjectAt, workerKeyOf, type Board, type Card, type Subject } from '/lib/board.js'
import { shownFrom } from '/lib/brief.js'
import { addedTidyOf, attentionOrder, branchLine, current, dismissedOn, DISMISS_ASK_TITLE, DISMISS_OFFER_TITLE, DISMISS_TITLE, extensionTitle, gistOf, isAsk, letGoAsk, needsCount, nextAttended, offDutyVerb, pastCount, resumeAllAsk, seenCall, sendHomeAsk, shownTitle, waitsOnYouOf, statusName, statusWord, strandedOf, tidiedLine, tidyRows, verbHint, verbLabel, worktreeBranch, WORKTREE_STATE_NAME } from '/lib/cards.js'
import { extensionsInOrder } from '/lib/extensions-panel.js'
import type { BoardMsg, ChangeMsg } from '/lib/client.js'
import { terminalTheme } from '/lib/design.js'
import { checkoutDirs, mediaTypeOf, repoName } from '/lib/files.js'
import { addedCommandOf, commandOf, keysLabel, PANES, type Focus, type KeyPress, type Keys } from '/lib/keys.js'
import { nativeKeys, nativeReader, windowKeys } from './keys.ts'
import { actionId, actionWords, addedActions, badgeGlyphOf, drawnEntry, exemptionsOf, glyphOf, hashOf, headRanked, isCommand, lineId, offeredIn, ordered as layoutOrdered, pickView, rankedActions, rankedBadges, rankedLines, shownTabHref, viewsOf, type Layout } from '/lib/layout.js'
import { loop } from '/lib/machine.js'
import { changesHandlers, changesPath, noChanges, type ChangesEvent } from '/lib/changes.js'
import { branchPlaceholder, callsignRefusal, chipsOf, cutNameOf, cutWhy, defaultWhere, effortsOn, formFields, joinable, modelNote, nameRefusal, promptPlaceholder, spawnCall, spawnDefaults, spawnSource, type SpawnForm, type SpawnSource } from '/lib/spawn.js'
import { SHELL_SCROLLBACK, terminalBytes, termHandlers, termOpening, type TermEffect, type TermEvent } from '/lib/terminal.js'
import { BRIEF_CHOICES, PREF_GROUPS, PREF_SECTIONS, settingUnset, settingWrite, type OfferedSetting } from '/lib/settings.js'
import { GENERIC_FACES, PREFS_DEFAULT } from '/lib/viewer.js'
import { ICON, itemPath, keptTitles } from '/lib/view.js'
import { modelName, plain } from '/lib/words.js'
import type { Pin, ShownPin } from '../../extensions/pins/pins.ts'
import type { Replies, Verbs } from '/lib/extension.js'

// The terminal machine ships in the bundle. The server only needs the existing board and routes: `marks/dismiss`,
// `marks/seen` and the board's `dismissed`, `mail` and `finished` came in 2.194, its `snoozed`, which `waitsOnYouOf`
// reads, in 2.195, `hints` of `tower.prefs`, which `ViewerPrefs` decodes, in 2.204, and the board's `openWith`, which
// `pickView` reads, in 2.209.
const REQUIRED_API = '2.209'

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
    const crew = verb === 'send-home' ? sentHome(everyone, card) : verb === 'let-go' ? [card] : undefined
    const ask = verb === 'send-home' ? sendHomeAsk(card, crew!) : verb === 'let-go' ? letGoAsk(card) : undefined
    actions.push({
      id: verb, label: verbLabel('card', verb), hint: verbHint('card', verb, card), ask,
      confirm: ask && crew && confirmOf(card, ask, crew),
      calls: calls.map(([route, body]) => ({ route, body })),
    })
  }
  return actions
}

/**
 * The shared ask laid out for a dialog: its question, what going ahead means (its last paragraph, as the shared asks
 * end), and each worker it takes off duty, `card` itself marked `target`, so the sheet draws the crew as rows, not text.
 */
const confirmOf = (card: Card, ask: string, crew: Card[]) => {
  const parts = ask.split('\n\n')
  return {
    question: parts[0], means: parts.length > 1 ? parts[parts.length - 1] : '',
    crew: crew.map(c => ({ id: c.id, callsign: c.callsign, status: statusName(c), working: c.status === 'working', target: c.id === card.id })),
  }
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
function menuWait({ call, asked }: Board['waiting'][number]) {
  const wait = { call }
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

/** Where going to an ask leads: the view it opens, else its worker, else the Tower page, which lists it. */
const askPlace = ({ opens, subject }: Board['asks'][number]) =>
  opens ? { hash: hashOf({ view: opens.view, subject: opens.subject ?? 'board' }) }
    : subject.startsWith('card:') ? { worker: subject.slice('card:'.length) } : { hash: '#' }

/** A row's act as its button says it and the exact call it posts. */
const markAct = (label: string, tip: string, route: keyof Verbs, body: object) => ({ label, tip, route, body: JSON.stringify(body) })
const dismissAct = (key: string, tip: string) => markAct('Dismiss', tip, 'marks/dismiss', { keys: [key] })

/** The page of the subject a message was written at the home of (a checkout's review), when the board holds it. */
function homePage(board: Board, views: ReturnType<typeof viewsOf>, home: string) {
  const key = heldSubjectHome(board, home)
  const subject = key && subjectAt(board, key)
  if (!subject) return {}
  const view = pickView(board, views.filter(v => v.on.includes(subject.kind) && v.scales.includes('pane')), undefined, subject)
  return view ? { hash: hashOf({ view: view.id, subject: subject.key }) } : {}
}

/**
 * What waits on the user, as every renderer lists it (`waitsOnYouOf`), in the order to go to them: what needs them,
 * then the workers that finished (`needs` false), uncounted. `worker`: whom going to it selects; `hash`: the page it
 * opens instead, a message's the subject it was written at the home of. `words` on what isn't a worker's wait, an ask
 * or a message. What the user dismissed or snoozed on any device is already left out.
 */
function waitingRows(board: Board, views: ReturnType<typeof viewsOf>) {
  const { waits, asks, stranded, mail, finished } = waitsOnYouOf(board)
  const authorOf = (w: string) => cardsOf(board).find(c => !c.continuedBy && workerKeyOf(c) === w)?.id
  return [
    ...waits.map(w => ({ key: w.key, worker: w.id, since: w.since, needs: true, ...menuWait(w), act: dismissAct(w.key, DISMISS_TITLE) })),
    ...asks.map(a => ({
      key: a.key, since: a.since, needs: true, ...askPlace(a), words: { title: a.title, detail: a.hint ?? `${a.cap} asks` },
      act: dismissAct(a.key, a.sound === 'offer' ? DISMISS_OFFER_TITLE : DISMISS_ASK_TITLE),
    })),
    ...stranded.map(s => ({ key: s.key, worker: s.id, since: s.since, needs: true, act: dismissAct(s.key, 'dismiss this: out of your way while the worker stays stranded') })),
    ...mail.map(m => ({
      key: `mail:${m.m}`, worker: authorOf(m.author.w), ...homePage(board, views, m.home), since: m.at, needs: true, words: { title: `${m.author.name} wrote you`, detail: m.text },
      act: markAct('Acknowledge', 'acknowledge this message: it leaves your pending', 'messaging/ack', { ids: [m.m] }),
    })),
    ...finished.map(w => ({ key: w.key, worker: w.id, since: w.since, needs: false, act: markAct('Mark Seen', 'mark this answer seen on every device', 'marks/dismiss', { keys: [w.key] }) })),
  ]
}

/** The workers whose wait the user has put out of their way or seen, on any device: their cards draw it quiet. */
const quietOn = (board: Board, rows: ReturnType<typeof waitingRows>) => {
  const listed = new Set(rows.map(r => r.key))
  return board.waiting.filter(w => !listed.has(w.key)).map(w => w.id)
}

/** The region of a worker's tabs, as the Tower page declares it. */
const PANES_REGION: Parameters<typeof offeredIn>[1] = { id: 'card.panes', subject: 'card', holds: ['views'], scale: 'pane' }

function windowOf(board: Board, viewer: string, layout: Layout, local: { keys: Keys; problem?: string }) {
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
      // The worker's tabs as the Tower page lays them out (`card.panes`): hidden ones gone, the layout's order first.
      const offered = offeredIn(views, PANES_REGION, layout,
        ['region', 'run', 'display', 'go', 'bus', 'toast', 'notice', 'confirm', 'href', 'now'], collect(cardSubject(c)))
      const panels = offered
        .filter(v => (v.id !== 'tower/brief' || can(c, 'brief')) && (v.id !== 'tower/shown' || c.shown.length > 0))
        .map(v => ({ id: v.id, label: v.words.label }))
      const prompt = current(c)?.prompt
      const gist = gistOf(c)
      const roots = checkoutDirs(f, c.checkout)
      const files = roots.includes(c.cwd) ? [{ id: 'tower/files', label: 'Files' }] : []
      const core = panels.filter(p => p.id === 'tower/brief' || p.id === 'tower/changes')
      const tabs = layoutOrdered([{ id: 'tower/terminal', label: 'Terminal' }, ...core, ...files, ...panels.filter(p => !core.includes(p))],
        layout['card.panes']?.order).filter(t => !layout['card.panes']?.hidden?.includes(t.id))
      // Older sessions can outlive their runtime's entry in the current config.
      const runtime = board.runtimes[c.runtime]
      return {
        id: c.id, callsign: c.callsign, project: c.project, floor: f.name,
        runtime: runtime?.label ?? c.runtime, cwd: c.cwd, branch: c.worktree?.branch ?? c.checkout,
        roots: roots.includes(c.cwd) ? roots.map(path => ({ path, name: repoName(path) })) : [],
        title: (prompt ? plain(prompt) : gist?.text ?? statusName(c)).replace(/\s+/g, ' ').trim().slice(0, 240),
        gist: gist && { kind: gist.kind, text: gist.text.replace(/\s+/g, ' ').trim().slice(0, 400) },
        worktree: branchLine(c), worktreeName: c.worktree?.name ?? '', word: statusWord(c),
        actions: workerActions(c, everyone), offDuty: offDutyVerb(c),
        status: statusName(c), rawStatus: c.status, attention: c.attention, live: c.live, onDuty: c.onDuty, context: c.context,
        enteredAt: c.enteredAt, panels, tabs, askAnswers: !!runtime && !runtime.absent.includes('askAnswers'),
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
  const waiting = waitingRows(board, available)
  return {
    floors, adds, keys: windowKeys(board.keys, local.keys), waiting, needs: needsCount(waitsOnYouOf(board)), quiet: quietOn(board, waiting),
    shells: board.shells.map(({ id, cwd }) => ({ id, cwd })), shellHistory: SHELL_SCROLLBACK,
    pins: sidebarPins(board, available),
    active: board.viewers.active, selected: board.viewers.selected?.[viewer],
    // The Tower page's themes, which native draws as the page does: JSON the store page takes as it is, so a change to
    // any of it (an offer, the config's pick, its tweak sheets) is one change of this string.
    pageThemes: JSON.stringify({
      offered: (board.offeredThemes.page ?? []).map(t => ({ id: t.id, title: t.title })),
      picked: board.offeredThemes.page?.find(t => t.picked)?.id ?? null,
      sheets: board.themes.page ?? [],
    }),
    config: board.config,
    extensions: extensionsInOrder(board.extensions).map(e => ({
      id: e.id, title: e.title, version: e.version, bundled: e.bundled, state: e.state,
      provides: e.provides, hint: extensionTitle(e), problems: e.problems.filter(p => p.level !== 'info').length,
      hash: hashOf({ view: 'tower/extensions', subject: 'board', args: [e.id] }),
      settings: e.state === 'started' ? (e.offeredSettings ?? []).map(s => offeredSetting(s, (e.settings ?? {}) as Record<string, unknown>)) : [],
    })),
    titles: Object.fromEntries(board.extensions.map(e => [e.provides, e.title])),
    dock: dock && { id: dock.id, settings: dock.settings },
    runtimes: Object.entries(board.runtimes).map(([id, r]) => ({ id, label: r.label })),
    problem: !board.hostUp ? 'Host offline. Run tower up in a terminal.' : local.problem,
  }
}

/** A setting the settings dialog draws (`x-settings`), as SwiftUI draws it: a toggle, a choice, or a text or number
 * field. Values cross as JSON text, so Swift compares and writes them without knowing their types. */
function offeredSetting(s: OfferedSetting, values: Record<string, unknown>) {
  const kind = s.type === 'boolean' ? 'toggle' : s.choices ? 'choice' : s.type === 'string' ? 'text' : 'number'
  return {
    key: s.key, tab: s.tab, title: s.title, description: s.description, required: s.required, kind,
    choices: s.choices?.map(c => ({ value: JSON.stringify(c.value), label: c.label, tip: c.tip })) ?? [],
    value: values[s.key] === undefined ? undefined : JSON.stringify(values[s.key]),
  }
}

/** The config edit that sets extension `id`'s `key` to `value` (JSON text), or takes it out when `value` is null,
 * as the config Swift read just now holds it: `settingWrite` and `settingUnset`, as the Tower page's dialog writes.
 * `{}` when there is nothing to take out. */
export const settingEdit = (config: string, id: string, key: string, value: string | null) =>
  value === null ? settingUnset(JSON.parse(config), id, key) ?? {} : settingWrite(JSON.parse(config), id, key, JSON.parse(value))

/** The viewer's appearance as the Tower page's settings describe and group it, where it starts, and the brief's choices, as JSON for Swift to
 * decode: the same sections, choices, words and ranges. */
export const prefsModel = () =>
  ({ json: JSON.stringify({ defaults: PREFS_DEFAULT, sections: PREF_SECTIONS, groups: PREF_GROUPS, brief: BRIEF_CHOICES, generic: GENERIC_FACES }) })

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

/** The command a key press runs where focus is (`board.keys`, the config's overrides in it), as the page matches
 * them: shared commands, the window's own, then extensions. A pane's command comes back as its view; a terminal's editing command
 * as the bytes it types; `app`, whether it is the Mac app's own, which it runs over a renderer's page too. */
export function keyReader(keys: Keys) {
  const local = nativeReader(keys)
  return (event: KeyPress, focus: Focus) => {
    const shared = commandOf(keys, event, focus)
    if (!shared) {
      const command = local(event, focus)
      if (command) return { command, app: true }
    }
    const id = shared ?? addedCommandOf(keys, event, focus)
    if (!id) return {}
    return { command: PANES.find(p => p.command === id)?.view ?? id, bytes: terminalBytes(id), app: false }
  }
}

/** Each bound command's chords in words, as the page's tips name them (`⌃⇧1`, `⌥J · N`), for a hint to show. */
export const keyLabels = (keys: Keys) =>
  ({ json: JSON.stringify(Object.fromEntries(Object.keys(keys).map(id => [id, keysLabel(keys, id)]).filter(([, label]) => label))) })

/**
 * The form `given` fitted to `f`, as the page keeps what was typed when another floor is picked: text stays, a choice
 * stays while the floor still offers it. An empty `where`, sent when another floor is picked, starts at the floor's
 * default, as does one the floor no longer offers. `undefined` opens it.
 */
function fitted(board: Board, f: Board['floors'][number], given: SpawnForm | undefined): SpawnForm {
  const fresh = spawnDefaults(f)
  if (!given) return fresh
  const runtime = board.runtimes[given.runtime] ? given.runtime : fresh.runtime
  const declared = board.runtimes[runtime]
  const custom = declared.absent.includes('modelList')
  const model = custom || declared.models.some(m => m.id === given.model) ? given.model : ''
  const effort = custom || effortsOn(declared, model).includes(given.effort) ? given.effort : ''
  const commands = declared.commands ?? []
  const command = runtime === given.runtime && commands.includes(given.command) ? given.command : f.runtimes[runtime]?.command ?? ''
  const offered = given.where === 'new' ? can(f, 'cut') : given.where === 'worktree' ? joinable(f).length > 0 : given.where === 'main'
  const where: SpawnForm['where'] = offered ? given.where : defaultWhere(f)
  const worktree = joinable(f).some(w => w.repos[0].path === given.worktree) ? given.worktree : fresh.worktree
  const checkout = [f.hub, ...f.repos].includes(given.checkout) ? given.checkout : fresh.checkout
  const fields = formFields(board, f)
  const x: SpawnForm['x'] = {}
  for (const field of fields) {
    const value = given.x[field.cap]?.[field.name]
    if (value && (!field.options || field.options.some(o => o.value === value))) x[field.cap] = { ...x[field.cap], [field.name]: value }
  }
  return { ...given, runtime, model, effort, command, where, worktree, checkout, base: f.bases.includes(given.base) ? given.base : '', x }
}

/**
 * How the worker starts, one fact per chip of the page's form in the chip's own words: where and the model as they
 * read alone, the callsign and each extension's field after their label. The floor is the sheet's header, and a field
 * left empty says nothing.
 */
const spawnSummary = (board: Board, f: Board['floors'][number], v: SpawnForm, fields: ReturnType<typeof formFields>) => {
  const [, where, model, callsign, ...added] = chipsOf(board, f, v, '', fields)
  const capital = (words: string) => words[0].toUpperCase() + words.slice(1)
  return [
    capital(where.words), capital(model.words), `${callsign.label} ${callsign.words}`,
    ...added.filter((_, i) => v.x[fields[i].cap]?.[fields[i].name]?.trim()).map(c => `${c.label}: ${c.words}`),
  ]
}

/**
 * The new-worker sheet on floor `project`: every choice the page's form offers there, read from the same shared form,
 * with the values `given` fitted to it, what Start would do, and why it can't yet. `request` is the exact call the
 * page would send, naming what the sheet was opened on (`from`) as the spawn's `startedFrom` once it has a prompt, as
 * the page's form does. `sources`: what the floor's collections offer to open it on. A floor that is gone or no longer
 * starts workers answers `gone`.
 */
function spawnSheet(board: Board, project: string, given: SpawnForm | undefined, from: SpawnSource | undefined, sources: (f: Board['floors'][number]) => SheetSources) {
  const f = board.floors.find(f => f.id === project)
  if (!f || !can(f, 'spawn')) return { gone: f ? `${f.name} can't start a worker now: the host is down.` : 'That floor is no longer on the board.' }
  const v = fitted(board, f, given)
  const declared = board.runtimes[v.runtime]
  const { label, defaults } = declared
  const fields = formFields(board, f)
  const custom = declared.absent.includes('modelList')
  const repos = [f.hub, ...f.repos]
  const worktrees = joinable(f)
  const cutting = cutWhy(f)
  const fallback = defaultWhere(f)
  const problems: string[] = []
  const callsign = callsignRefusal(board, v)
  if (callsign) problems.push(callsign)
  const nameWhy = nameRefusal(v)
  if (nameWhy) problems.push(nameWhy)
  let request: { route: string; body: string } | undefined
  try {
    // The same merge as tower.js's run: the offered call's body, then the fields the form supplies.
    const [[route, body], fields] = spawnCall(f, v)
    request = { route, body: JSON.stringify({ ...body, ...fields, ...(from && fields.prompt && { startedFrom: startedFromOf(from) }) }) }
  } catch (err) {
    problems.push((err as Error).message)
  }
  const seenModel = custom ? defaults.model : modelName(defaults.model)
  return {
    form: v,
    floor: { id: f.id, name: f.name, color: f.color },
    where: [
      { id: 'new', title: 'New worktree', detail: `Its own branch, in ${repos.map(r => r.split('/').pop()).join(' + ')}`, enabled: !cutting, aside: cutting ?? (fallback === 'new' ? 'default' : undefined) },
      { id: 'worktree', title: 'Existing worktree', detail: worktrees.length ? `Join one of ${worktrees.length} on this floor` : 'None on this floor', enabled: worktrees.length > 0 },
      { id: 'main', title: 'Main checkout', detail: 'Shared with you and every worker there', enabled: true, aside: fallback === 'main' ? 'default' : undefined },
    ],
    worktrees: worktrees.map(w => ({
      path: w.repos[0].path, name: w.name, branch: worktreeBranch(w),
      state: w.sessions.length && w.state !== 'unread' ? `${w.sessions.length} on duty` : WORKTREE_STATE_NAME[w.state],
    })),
    checkouts: repos.map((dir, i) => ({ dir, name: dir.split('/').filter(Boolean).pop() ?? dir, detail: i ? "Its own CLAUDE.md, not the hub's" : 'The hub: its CLAUDE.md and skills' })),
    bases: f.bases.filter(b => b !== f.defaultBase),
    basePlaceholder: f.defaultBase ? `${f.defaultBase} · origin's default` : "Each repo's origin default",
    branchPlaceholder: branchPlaceholder(f, cutNameOf(v)),
    runtimes: Object.entries(board.runtimes).map(([id, r]) => ({ id, label: r.label })),
    runtime: {
      label, custom,
      commands: declared.commands && declared.commands.length > 1 ? declared.commands : [],
      models: declared.models.map(m => ({ id: m.id, label: custom ? m.id : modelName(m.id) || m.id })),
      efforts: effortsOn(declared, v.model.trim()),
      modelDefault: custom ? (declared.models.length ? (seenModel ? `${seenModel} (default)` : `${label}'s default`) : 'provider/model, typed') : seenModel ? `${seenModel} (default)` : `${label}'s default`,
      effortDefault: defaults.effort ? `${defaults.effort} (default)` : `${label}'s default`,
      modelNote: modelNote(declared, v.model),
      prompt: promptPlaceholder(label),
    },
    fields: fields.map(field => ({ id: `${field.cap}.${field.name}`, cap: field.cap, name: field.name, label: field.words.label, hint: field.words.hint, options: field.options })),
    summary: spawnSummary(board, f, v, fields),
    sources: sources(f),
    on: from && { subject: from.subject, title: from.title, ...(from.collection && { collection: from.collection.label, description: from.collection.description }) },
    callsignWhy: callsign,
    nameWhy,
    problems,
    request,
  }
}

/**
 * What the sheet offers to open on, on a floor: the items of each collection that asks for the palette (`palette`), as
 * the page's palette lists them, a group per collection, newest first. Only markdown and plain text are listed, the
 * text `spawnSource` takes as a prompt.
 */
type SheetSources = { label: string; description?: string; items: { subject: string; title: string }[] }[]

/** The types of text `spawnSource` takes as a prompt. */
const PROMPT_TYPES = ['text/markdown', 'text/plain']

/** A source as the spawn and `spawn/unsent` take it: the subject and the version its text was read at. */
const startedFromOf = ({ subject, modifiedAt }: SpawnSource) => ({ subject, ...(modifiedAt !== undefined && { modifiedAt }) })

/**
 * The window's reads and writes, carried out in Swift: `call` posts a verb's JSON body, `text` reads a path as text,
 * each answering through `ok` or `fail` (the error's message and the API's `code`); `titled` says an item's title
 * arrived.
 */
type NativeIo = {
  call(verb: string, body: string, ok: (json: string) => void, fail: (message: string, code: string) => void): void
  text(path: string, ok: (text: string) => void, fail: (message: string, code: string) => void): void
  titled(): void
}

/**
 * What words handed to `spawn/unsent` came to: each keeper's note, and each failure, to say; or, when every keeper
 * that answered failed or the tower couldn't be reached, why they were kept nowhere.
 */
type Handed = { said: string[] } | { unkept: string }

/**
 * The sheet's source as the page's form holds `from`, over the window's I/O: it opens on a subject's text
 * (`spawnSource`), the spawn names it (`startedFrom`), and words it closes on unsent go to whichever extensions keep
 * them (`spawn/unsent`), as the page's form hands them over. What becomes of a source a worker took is its keeper's:
 * drafts deletes its draft from its own server. Each step answers a promise of JSON for Swift to await.
 */
function sheetSources(board: () => Board | undefined) {
  let io: NativeIo | undefined
  /** What the sheet is open on, as the page's form holds `from`. */
  let from: SpawnSource | undefined
  const coded = (message: string, code: string) => Object.assign(new Error(message), { code })
  const call = <V extends keyof Verbs>(verb: V, body: Verbs[V]) =>
    new Promise<Replies[V]>((ok, fail) => io!.call(verb, JSON.stringify(body), json => ok(JSON.parse(json)), (m, c) => fail(coded(m, c))))
  const text = (path: string) => new Promise<string>((ok, fail) => io!.text(path, ok, (m, c) => fail(coded(m, c))))
  const titles = keptTitles((project, collection, id) => text(itemPath(project, collection, id)), () => io?.titled())
  const of = (f: Board['floors'][number]): SheetSources =>
    f.collections.filter(c => c.palette).map(c => ({
      label: c.label,
      ...(c.description && { description: c.description }),
      items: [...c.items]
        .filter(i => PROMPT_TYPES.includes(mediaTypeOf(i.id)))
        .sort((a, b) => b.modifiedAt - a.modifiedAt)
        .map(i => ({ subject: itemKey(f.id, c.id, i.id), title: titles.title(f.id, c.id, i) })),
    }))
  /**
   * Hands `words` typed on `project` to what keeps them, as the page's form does: words as they were opened on are
   * still where they came from, so nothing is handed over.
   */
  const handOver = async (project: string, words: string): Promise<Handed> => {
    if (!words.trim() || words === from?.text) return { said: [] }
    const reply = await call('spawn/unsent', { project, text: words, ...(from && { startedFrom: startedFromOf(from) }) }).catch((err: Error) => err)
    if (reply instanceof Error) return { unkept: `Your prompt was not kept: ${reply.message}` }
    const answers = Object.entries(reply.x)
    const failures = answers.flatMap(([cap, a]) => ('code' in a ? [`${cap}: ${a.message}`] : []))
    const kept = answers.flatMap(([cap, a]) => ('code' in a || !(a.note || a.item) ? [] : [a.note ?? `Your prompt was kept by ${cap}`]))
    return failures.length && !kept.length ? { unkept: `Your prompt was not kept: ${failures.join('; ')}` } : { said: [...kept, ...failures] }
  }
  const answer = (work: Promise<unknown>) => work.then(value => JSON.stringify(value ?? null))
  return {
    of,
    from: () => from,
    prune: (b: Board) => titles.prune(b.floors),
    serve: (given: NativeIo) => void (io = given),
    /** As the sheet opens, and once a worker started on it: on nothing. */
    forget: () => void (from = undefined),
    /**
     * The sheet on `subject`: its text as it is now, or why not (gone, unreadable, none to prompt with), the words
     * typed then left in place; once read, what was typed is handed over as closing the sheet would hand it, and when
     * it could not be kept the sheet stays on it, saying why, as the page's form opens again on such words.
     */
    open: (project: string, subject: string, typed: string) => answer((async () => {
      const b = board()
      const on = b && subjectAt(b, subject)
      if (!on) return { error: 'That item is no longer kept.' }
      const source = await spawnSource({ text }, b, on).catch((err: Error) => err)
      if (source instanceof Error) return { error: source.message }
      if (!source) return { error: `${on.key} has no text to prompt with.` }
      const handed = await handOver(project, typed)
      if ('unkept' in handed) return handed
      from = source
      return { ...handed, text: source.text }
    })()),
    /** The sheet closed unsent: its words handed over, and what became of them. */
    keep: (project: string, words: string) => answer(handOver(project, words)),
  }
}

/** One instance per connection. The server always starts a new stream with a whole board. */
export function boardReader(viewer: string) {
  let held: Board | undefined
  let layout: Layout = {}
  let local: { keys: Keys; problem?: string } = { keys: nativeKeys({}, {}) }
  const [major, minor] = REQUIRED_API.split('.').map(Number)
  const sources = sheetSources(() => held)
  /** The new-worker sheet reads the snapshot this connection holds: `form` is JSON, or null as it opens. */
  const spawn = (project: string, form: string | null) =>
    JSON.stringify(held ? spawnSheet(held, project, form === null ? undefined : JSON.parse(form), sources.from(), sources.of) : { gone: 'Waiting for the board.' })
  /** What `next` went to this round, and the key of the answer last marked seen here, so a board that doesn't carry the
   * mark yet asks no other. */
  let visited: ReadonlySet<string> = new Set()
  let saw: string | undefined
  /** Where the next-wait key goes from the worker `here`, as the page's does: each wait and ask heeded once a round. */
  const next = (here: string | null) => {
    if (!held) return JSON.stringify({ none: 'Waiting for the board.' })
    const attended = attentionOrder(held, { dismissed: dismissedOn(held) })
    const step = nextAttended(attended, visited, { id: here ?? undefined })
    visited = step.visited
    if (!step.to) return JSON.stringify({ none: attended.length ? 'No more workers or requests in the queue' : 'No workers or requests in the queue' })
    return JSON.stringify(isAsk(step.to) ? askPlace(step.to) : { worker: step.to.id })
  }
  /** The call marking the worker `id`, which the user is looking at, seen (`seenCall`), once per answer; null when nothing of it is unseen. */
  const seen = (id: string) => {
    const card = held && findCard(held, id)
    const call = card && seenCall(held!, card)
    const answer = held?.finished.find(w => w.id === id)
    if (!call || !answer || answer.key === saw) return null
    saw = answer.key
    return JSON.stringify({ route: call[0], body: JSON.stringify(call[1]) })
  }
  return Object.assign((line: string | null, settings: string) => {
    if (line === null) {
      const config = JSON.parse(settings)
      try {
        local = { keys: nativeKeys(config.nativeKeys, config.legacy) }
      } catch (error) {
        local = { keys: local.keys, problem: String(error) }
      }
      layout = config.layout
      return held ? JSON.stringify(windowOf(held, viewer, layout, local)) : null
    }
    const msg: BoardMsg | ChangeMsg = JSON.parse(line)
    const [speaks, version] = msg.v.split('.').map(Number)
    if (speaks !== major || !(version >= minor)) throw new Error('This build needs Tower API ' + REQUIRED_API + '. The server speaks ' + msg.v + '.')
    if ('error' in msg) throw new Error(msg.error.message)
    if ('change' in msg && !held) throw new Error('A board change arrived before its snapshot.')
    held = 'board' in msg ? msg.board : changedBoard(held!, msg.change)
    sources.prune(held)
    return JSON.stringify(windowOf(held, viewer, layout, local))
  }, { next, seen, spawn, serve: sources.serve, forgetSource: sources.forget, openSource: sources.open, keepUnsent: sources.keep })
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

/** Use the web reader's decisions on polling, turn ends and rebased commits.
 * Swift holds the diff text. Only the comparison and commit metadata cross
 * back here, so the machine never keeps a second copy of a large diff. */
export function changesReader(id: string, scope: string) {
  const state = { ...noChanges(), scopes: { [id]: scope } }
  type Step = { poll?: number; read?: { n: number; path: string; scope: string }; draw?: true }
  let step: Step
  const machine = loop({
    state, handlers: changesHandlers,
    execute: {
      read: ({ slot, key, n }) => { step.read = { n, path: changesPath(slot, key), scope: key } },
      draw: () => { step.draw = true },
      'timer/start': ({ ms }) => { step.poll = ms },
      'timer/cancel': () => { step.poll = 0 },
      toast: () => { step.draw = true },
      keep: () => { throw new Error('The native viewer store handles viewed marks.') },
    },
  })
  return (event: ChangesEvent) => {
    step = {}
    machine.dispatch(event)
    return JSON.stringify(step)
  }
}
