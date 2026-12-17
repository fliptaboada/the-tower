/**
 * Runs in JavaScriptCore. Reuse the same reducers as Tower's other renderers without a DOM.
 * Only the fields painted by the native window cross into Swift, never whole board snapshots or patches.
 */
import { callOf, can, cardSubject, cardsOf, changedBoard, crewFoldsOf, crewTreeIn, floorSubject, goneHome, goneHomeLine, hiresBy, sentHome, settingsOf, shownSubject, subjectAt, type Board, type Card, type Subject } from '/lib/board.js'
import { shownFrom } from '/lib/brief.js'
import { addedTidyOf, branchLine, current, extensionTitle, gistOf, letGoAsk, offDutyVerb, pastCount, resumeAllAsk, sendHomeAsk, shownTitle, statusName, statusWord, strandedOf, tidiedLine, tidyRows, verbHint, verbLabel, worktreeBranch, WORKTREE_STATE_NAME } from '/lib/cards.js'
import { extensionsInOrder } from '/lib/extensions-panel.js'
import type { BoardMsg, ChangeMsg } from '/lib/client.js'
import { terminalTheme } from '/lib/design.js'
import { checkoutDirs, mediaTypeOf, repoName } from '/lib/files.js'
import { addedCommandOf, commandOf, isAppCommand, keysLabel, PANES, type Focus, type KeyPress, type Keys } from '/lib/keys.js'
import { actionId, actionWords, addedActions, badgeGlyphOf, drawnEntry, exemptionsOf, glyphOf, hashOf, headRanked, isCommand, lineId, offeredIn, ordered as layoutOrdered, pickView, rankedActions, rankedBadges, rankedLines, shownTabHref, startedUrl, viewsOf, windowLayoutOf, type Layout, type WinLeaf, type WinNode } from '/lib/layout.js'
import { loop } from '/lib/machine.js'
import { changesHandlers, changesPath, noChanges, type ChangesEvent } from '/lib/changes.js'
import { branchPlaceholder, callsignRefusal, cutNameOf, cutWhy, defaultWhere, effortsOn, formFields, joinable, modelNote, promptPlaceholder, spawnCall, spawnDefaults, spawnSummaryHtml, type SpawnForm, type Where } from '/lib/spawn.js'
import { SHELL_SCROLLBACK, terminalBytes, termHandlers, termOpening, type TermEffect, type TermEvent } from '/lib/terminal.js'
import { BRIEF_CHOICES, PREF_GROUPS, PREF_SECTIONS, settingUnset, settingWrite, type OfferedSetting } from '/lib/settings.js'
import { GENERIC_FACES, PREFS_DEFAULT } from '/lib/viewer.js'
import { ICON } from '/lib/view.js'
import { modelName, plain } from '/lib/words.js'
import type { Pin, ShownPin } from '../../extensions/pins/pins.ts'
import { discard, draftPath, draftsOf, draftTitles, draftToStart, keepUnsent, titleOf, type Draft, type DraftIo } from '../../extensions/drafts/client/drafts.ts'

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

/** The region of a worker's tabs, as the Tower page declares it. */
const PANES_REGION: Parameters<typeof offeredIn>[1] = { id: 'card.panes', subject: 'card', holds: ['views'], scale: 'pane' }

/** The widget under a worker's row in the sidebar, as the Tower page declares it: offered only to views that ask. */
const WIDGET_REGION: Parameters<typeof offeredIn>[1] = { id: 'card.widget', subject: 'card', holds: ['views'], scale: 'row', arity: 'one', optIn: true }

/**
 * The widget on `subject`'s row: the view `card.widget` picks there, as the Tower page's region does, when it is a tree
 * view, the one kind native draws in a row.
 */
const widgetOf = (board: Board, views: ReturnType<typeof viewsOf>, layout: Layout, subject: Subject) => {
  const offered = offeredIn(views, WIDGET_REGION, layout, [], subject).filter(v => v.tree && v.module)
  const v = pickView(board, offered, layout['card.widget']?.order, subject)
  return v?.tree && v.module ? { id: v.id, label: v.words.label, tree: { module: startedUrl(board, v.cap, v.module), export: v.tree, cap: v.cap } } : undefined
}

/** A window layout's view pane, as the Tower page offers it: any view on the pane's subject at pane scale. */
const LAYOUT_PANE: Parameters<typeof offeredIn>[1] = { id: 'window.pane', subject: 'board', holds: ['views'], scale: 'pane' }

/** The kit native gives a view, as the worker tabs' region offers it. */
const NATIVE_KIT: Parameters<typeof offeredIn>[3] = ['region', 'run', 'display', 'go', 'bus', 'toast', 'notice', 'confirm', 'href', 'now']

/** A worker's views native draws only in its main pane: one terminal and one editor per worker. */
const MAIN_ONLY = ['tower/terminal', 'tower/files']

/**
 * The layout the layouts extension's `native` setting names (decision `window-layouts`), with when its file last
 * changed, so Swift reads it again on each save; `modifiedAt` null when the collection holds no such item.
 */
function layoutNamed(board: Board) {
  const id = (settingsOf(board, 'layouts') as Record<string, unknown> | undefined)?.native
  if (typeof id !== 'string' || !id.trim()) return undefined
  const item = board.collections.find(c => c.id === 'layouts')?.items.find(i => i.id === id)
  return { id, modifiedAt: item?.modifiedAt ?? null }
}

/**
 * A pane of the layout as native draws it: a part of the window; a tree view on a subject, which native draws itself;
 * a worker's view the Tower page draws, in a web pane; or why it shows nothing.
 */
function drawnLeaf(board: Board, layout: Layout, leaf: WinLeaf, selected: string | null) {
  if (leaf.t === 'part') return leaf
  const key = leaf.of === 'selected' ? (selected ? `card:${selected}` : undefined) : leaf.of
  if (!key) return { t: 'view', label: 'The selected worker', why: 'Select a worker to show it here.' }
  const subject = subjectAt(board, key)
  if (!subject) return { t: 'view', label: key, why: `Nothing on the board is ${key}: a worker gone home, or a key misspelled.` }
  const offered = offeredIn(viewsOf(board), LAYOUT_PANE, layout, NATIVE_KIT, subject)
  const v = leaf.view ? offered.find(o => o.id === leaf.view) : pickView(board, offered, undefined, subject)
  if (!v) return { t: 'view', label: leaf.view ?? key, why: leaf.view ? `${key} offers no view ${leaf.view}.` : `No view draws ${key} in a pane.` }
  const card = subject.kind === 'card' ? (subject.value as Card) : undefined
  const label = card ? `${v.words.label} · ${card.callsign}` : v.words.label
  if (v.tree && v.module) return { t: 'view', label, subject: key, tree: { module: startedUrl(board, v.cap, v.module), export: v.tree, cap: v.cap } }
  if (card && MAIN_ONLY.includes(v.id)) return { t: 'view', label, why: `Tower Native shows ${card.callsign}'s ${v.words.label.toLowerCase()} in the main pane.` }
  if (card) return { t: 'view', label, worker: card.id, view: v.id }
  return { t: 'view', label, why: `${v.words.label} is drawn by the Tower page only: Tower Native draws tree views here.` }
}

function drawnNode(board: Board, layout: Layout, node: WinNode, selected: string | null): unknown {
  if (node.t === 'part' || node.t === 'view') return drawnLeaf(board, layout, node, selected)
  if (node.t === 'stack') return { t: 'stack', open: node.open ?? 0, children: node.children.map(c => drawnLeaf(board, layout, c, selected)) }
  return { t: node.t, sizes: node.sizes ?? node.children.map(() => 1), children: node.children.map(c => drawnNode(board, layout, c, selected)) }
}

/** A layout's file as native draws it, checked as every renderer checks it, or what is wrong with it. */
function drawnLayout(board: Board, layout: Layout, id: string, text: string, selected: string | null) {
  let checked: ReturnType<typeof windowLayoutOf>
  try {
    checked = windowLayoutOf(JSON.parse(text))
  } catch (e) {
    return { problem: `The layout ${id}: ${(e as Error).message}` }
  }
  return { title: checked.title, root: drawnNode(board, layout, checked.root, selected) }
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
      // The worker's tabs as the Tower page lays them out (`card.panes`): hidden ones gone, the layout's order first.
      const offered = offeredIn(views, PANES_REGION, layout,
        ['region', 'run', 'display', 'go', 'bus', 'toast', 'notice', 'confirm', 'href', 'now'], collect(cardSubject(c)))
      const panels = offered
        .filter(v => (v.id !== 'tower/brief' || can(c, 'brief')) && (v.id !== 'tower/shown' || c.shown.length > 0))
        .map(v => ({
          id: v.id, label: v.words.label,
          // A tree view (`tree`), which native draws itself from the tree its module renders. Its URL names when its
          // extension last started, so a restart (its folder read again) imports the module anew and redraws it.
          tree: v.tree && v.module ? { module: startedUrl(board, v.cap, v.module), export: v.tree, cap: v.cap } : undefined,
        }))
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
        enteredAt: c.enteredAt, panels, tabs, widget: widgetOf(board, views, layout, cardSubject(c)),
        askAnswers: !!runtime && !runtime.absent.includes('askAnswers'),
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
    // The Tower page's themes, which native draws as the page does: JSON the store page takes as it is, so a change to
    // any of it (an offer, the config's pick, its tweak sheets) is one change of this string.
    pageThemes: JSON.stringify({
      offered: (board.offeredThemes.page ?? []).map(t => ({ id: t.id, title: t.title })),
      picked: board.offeredThemes.page?.find(t => t.picked)?.id ?? null,
      sheets: board.themes.page ?? [],
    }),
    config: board.config,
    windowLayout: layoutNamed(board),
    extensions: extensionsInOrder(board.extensions).map(e => ({
      id: e.id, title: e.title, version: e.version, bundled: e.bundled, state: e.state,
      provides: e.provides, hint: extensionTitle(e), problems: e.problems.filter(p => p.level !== 'info').length,
      hash: hashOf({ view: 'tower/extensions', subject: 'board', args: [e.id] }),
      settings: e.state === 'started' ? (e.offeredSettings ?? []).map(s => offeredSetting(s, (e.settings ?? {}) as Record<string, unknown>)) : [],
    })),
    titles: Object.fromEntries(board.extensions.map(e => [e.provides, e.title])),
    dock: dock && { id: dock.id, settings: dock.settings },
    runtimes: Object.entries(board.runtimes).map(([id, r]) => ({ id, label: r.label })),
    problem: !board.hostUp ? 'Host offline. Run tower up in a terminal.' : undefined,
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
 * them: the keymap's, then an extension's. A pane's command comes back as its view; a terminal's editing command
 * as the bytes it types; `app`, whether it is the Mac app's own, which it runs over a renderer's page too. */
export function keyReader(keys: Keys) {
  return (event: KeyPress, focus: Focus) => {
    const id = commandOf(keys, event, focus) ?? addedCommandOf(keys, event, focus)
    if (!id) return {}
    return { command: PANES.find(p => p.command === id)?.view ?? id, bytes: terminalBytes(id), app: isAppCommand(id) }
  }
}

/** Each bound command's chords in words, as the page's tips name them (`⌃⇧1`, `⌥J · N`), for a hint to show. */
export const keyLabels = (keys: Keys) =>
  ({ json: JSON.stringify(Object.fromEntries(Object.keys(keys).map(id => [id, keysLabel(keys, id)]).filter(([, label]) => label))) })

/** A fact of the form's summary as text runs, the names the page sets in bold marked so. */
const factRuns = (html: string) =>
  html.replace(/^<span>|<\/span>$/g, '').split(/(<b>.*?<\/b>)/).filter(Boolean).map(part => {
    const bold = part.startsWith('<b>')
    const text = (bold ? part.slice(3, -4) : part)
      .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&')
    return { text, bold }
  })

/** A worktree's name: what the cut verb takes, as the page's field checks it. */
const WORKTREE_NAME = /^[A-Za-z0-9][A-Za-z0-9._-]*$/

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
  const where: Where = offered ? given.where : defaultWhere(f)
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
 * The new-worker sheet on floor `project`: every choice the page's form offers there, read from the same shared form,
 * with the values `given` fitted to it, what Start would do, and why it can't yet. `request` is the exact call the
 * page would send. A floor that is gone or no longer starts workers answers `gone`.
 */
function spawnSheet(board: Board, project: string, given: SpawnForm | undefined, drafts: (f: Board['floors'][number]) => SheetDrafts | undefined) {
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
  const nameWhy = v.where === 'new' && v.name.trim() && !WORKTREE_NAME.test(v.name.trim()) ? 'A worktree name starts with a letter or digit and holds only letters, digits, dots, dashes and underscores.' : ''
  if (nameWhy) problems.push(nameWhy)
  let request: { route: string; body: string } | undefined
  try {
    // The same merge as tower.js's run: the offered call's body, then the fields the form supplies.
    const [[route, body], fields] = spawnCall(f, v)
    request = { route, body: JSON.stringify({ ...body, ...fields }) }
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
    summary: spawnSummaryHtml(f, v, declared, fields).match(/<span>.*?<\/span>/g)?.map(factRuns) ?? [],
    drafts: drafts(f),
    callsignWhy: callsign,
    nameWhy,
    problems,
    request,
  }
}

/** A floor's drafts as the sheet lists them, newest first, and the draft the sheet is open on, if any. */
type SheetDrafts = { items: { id: string; title: string }[]; on?: { id: string; title: string } }

/**
 * The window's reads and writes, carried out in Swift: `call` posts a verb's JSON body, `text` reads a path as text,
 * each answering through `ok` or `fail` (the error's message and the API's `code`); `failed` says a draft write failed;
 * `titled` says a draft's title arrived.
 */
type NativeIo = {
  call(verb: string, body: string, ok: (json: string) => void, fail: (message: string, code: string) => void): void
  text(path: string, ok: (text: string) => void, fail: (message: string, code: string) => void): void
  failed(message: string): void
  titled(): void
}

/**
 * The drafts client the page runs (`/x/drafts/drafts.js`), over the window's I/O: the sheet opens on a draft as the
 * page's form does, keeps its prompt in that draft or a new one when it closes unsent, and deletes it once a worker
 * starts on it. Each step answers a promise of JSON for Swift to await.
 */
function sheetDrafts(board: () => Board | undefined) {
  let io: NativeIo | undefined
  /** The draft the sheet is open on, as the page's form holds `on`. */
  let on: Draft | undefined
  const coded = (message: string, code: string) => Object.assign(new Error(message), { code })
  const draftIo: DraftIo = {
    call: ((verb: string, body: unknown) =>
      new Promise((ok, fail) => io!.call(verb, JSON.stringify(body), json => ok(JSON.parse(json)), (m, c) => fail(coded(m, c))))) as DraftIo['call'],
    read: (project, id) => new Promise((ok, fail) => io!.text(draftPath(project, id), ok, (m, c) => fail(coded(m, c)))),
    failed: err => io!.failed(err.message),
  }
  const titles = draftTitles(draftIo.read, () => io?.titled())
  /** What the sheet lists on `f`: none while drafts are off there. */
  const of = (f: Board['floors'][number]): SheetDrafts | undefined => {
    const kept = draftsOf(f)
    if (!kept) return undefined
    const items = [...kept.items].sort((a, b) => b.modifiedAt - a.modifiedAt).map(i => ({ id: i.id, title: titles.title(f.id, i) }))
    return { items, ...(on?.id && { on: { id: on.id, title: titleOf(on.text) } }) }
  }
  /** Keeps `text` as `keepUnsent` does: in the draft open, else a new one on `project`; says where, or nothing. */
  const keep = async (project: string, text: string) => {
    const from = on
    on = undefined
    const kept = await keepUnsent(draftIo, from?.project ?? project, from, text)
    return kept && `${from ? 'Your edits were kept in the draft' : 'Your prompt was kept as a draft'}: ${titleOf(kept.text)}`
  }
  const answer = (work: Promise<unknown>) => work.then(value => JSON.stringify(value ?? null))
  return {
    of,
    serve: (given: NativeIo) => void (io = given),
    /** As the sheet opens: on no draft. */
    forget: () => void (on = undefined),
    /** The sheet on the draft `id`: what was typed kept first, then the draft's text as it is on disk now, or why not. */
    open: (project: string, id: string, typed: string) => answer((async () => {
      // An unedited draft has nothing to keep; anything else typed is kept as closing the sheet would keep it.
      let kept: string | undefined
      if (typed.trim() && typed !== on?.text) kept = await keep(project, typed)
      else on = undefined
      const d = await draftToStart(draftIo, board()?.floors ?? [], project, id)
      if (typeof d === 'string') return { error: d, kept }
      on = d
      return { text: d.text, kept }
    })()),
    /** The sheet closed unsent: the prompt kept, and where. */
    keep: (project: string, text: string) => answer(keep(project, text)),
    /** A worker started on the sheet: the draft it was open on is deleted, as the page deletes it. */
    started: () => answer((async () => {
      const d = on
      on = undefined
      if (d) await discard(draftIo, d)
    })()),
  }
}

/** One instance per connection. The server always starts a new stream with a whole board. */
export function boardReader(viewer: string) {
  let held: Board | undefined
  let layout: Layout = {}
  const [major, minor] = REQUIRED_API.split('.').map(Number)
  const drafts = sheetDrafts(() => held)
  /** The new-worker sheet reads the snapshot this connection holds: `form` is JSON, or null as it opens. */
  const spawn = (project: string, form: string | null) =>
    JSON.stringify(held ? spawnSheet(held, project, form === null ? undefined : JSON.parse(form), drafts.of) : { gone: 'Waiting for the board.' })
  /** The layout file `id` holds, `text`, as native draws it on the board this connection holds, `selected` the worker the window shows. */
  const windowLayout = (id: string, text: string, selected: string | null) =>
    JSON.stringify(held ? drawnLayout(held, layout, id, text, selected) : { problem: 'Waiting for the board.' })
  return Object.assign((line: string | null, settings: string) => {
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
  }, { spawn, windowLayout, serve: drafts.serve, forgetDraft: drafts.forget, openDraft: drafts.open, keepUnsent: drafts.keep, spawnStarted: drafts.started })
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
