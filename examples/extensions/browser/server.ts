/**
 * Browser (spike): the tower's side of Tower.app's tabs. Each verb and read is one request on the app's
 * `browser.sock` in the system root (apps/macos/Sources/BrowserSocket.swift): a JSON line out, a JSON line back.
 * Nothing is kept here: the tabs are the app's, asked each time. What a worker does inside a page is the driver's
 * (`driver.ts`), run in the tab through the socket's `eval`.
 */
import { createConnection } from 'node:net'
import os from 'node:os'
import path from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'
import type { CallCtx, StartCtx } from '/lib/extension.js'
import { CLICK, evalBody, HAS_TEXT, PRESS, SCROLL, SELECT, SNAPSHOT, TYPE } from './driver.ts'

type Refusal = { t: 'error'; code: 'not_found' | 'refused' | 'unavailable' | 'invalid'; message: string }
type Tab = { id: string; url: string; title: string; loading: boolean; profile: string; claim?: string; failure?: string }
type Reply = { ok: true; [key: string]: unknown } | { ok: false; code: string; message: string }

const refusal = (code: Refusal['code'], message: string): Refusal => ({ t: 'error', code, message })

/** The app's socket: in the system root, the config's folder. */
const SOCKET = path.join(path.dirname(path.resolve(process.env.TOWER_CONFIG ?? path.join(os.homedir(), '.tower', 'config.json'))), 'browser.sock')

/** How long the app has to answer, a page's picture or text included. */
const ASK_MS = 15_000

/** How long an action waits for what it set off (a page loading) to settle, and how often it looks. */
const SETTLE_MS = 10_000
const LOOK_MS = 250

/** One request to the app, its reply parsed; a refusal when the app isn't there or doesn't answer in time. */
export const ask = (request: Record<string, unknown>, socket = SOCKET): Promise<Reply | Refusal> =>
  new Promise((resolve) => {
    const conn = createConnection(socket)
    let data = ''
    const timer = setTimeout(() => {
      conn.destroy()
      resolve(refusal('unavailable', `Tower.app's browser didn't answer in ${ASK_MS / 1000} s`))
    }, ASK_MS)
    conn.on('connect', () => conn.write(`${JSON.stringify(request)}\n`))
    conn.on('data', (chunk) => (data += chunk))
    conn.on('end', () => {
      clearTimeout(timer)
      resolve(JSON.parse(data) as Reply)
    })
    conn.on('error', (err: NodeJS.ErrnoException) => {
      clearTimeout(timer)
      resolve(refusal('unavailable', err.code === 'ENOENT' || err.code === 'ECONNREFUSED' ? `no browser at ${SOCKET}: open Tower.app (\`tower app\`), which serves it` : err.message))
    })
  })

/** The app's refusal as the tower's, its code kept when the tower has it. */
const asRefusal = (reply: { code: string; message: string }): Refusal =>
  refusal((['not_found', 'invalid'].includes(reply.code) ? reply.code : 'refused') as Refusal['code'], reply.message.replace(/^Error: /, ''))

const isRefusal = (reply: unknown): reply is Refusal => typeof reply === 'object' && reply !== null && (reply as Refusal).t === 'error'

/** Asks, then shapes an answer with `ok`, or passes a refusal on. */
const asked = async <T>(request: Record<string, unknown>, ok: (reply: Record<string, unknown>) => T | Promise<T>): Promise<T | Refusal> => {
  const reply = await ask(request)
  if (isRefusal(reply)) return reply
  return reply.ok ? ok(reply) : asRefusal(reply)
}

/** The key a worker's tab is held by: its showing of the page, so its tab row draws it (`webSubject`, src/shared/subjects.ts). */
const claimOf = (session: string, url: string) => `web:${session}/${url}`

/** Whose a tab is, from the caller's side. */
const ownerOf = (tab: Tab, caller?: string) =>
  !tab.claim ? '' : caller && tab.claim.startsWith(`web:${caller}/`) ? '  [yours]' : tab.claim.startsWith('web:') ? '  [a worker’s]' : '  [held]'

export const tabLine = (tab: Tab, caller?: string) =>
  `${tab.id}  ${tab.title || '(untitled)'}  ${tab.url}${tab.loading ? '  (loading)' : ''}${tab.profile === 'default' ? '' : `  [${tab.profile}]`}${ownerOf(tab, caller)}`

/** The session of a worker calling, none for anyone else. */
const sessionOf = (ctx: CallCtx) => (ctx.caller.t === 'worker' ? ctx.caller.id : undefined)

/** Runs a driver's body in tab `id` with `args`, its JSON answer parsed. */
const drive = <T>(id: string, js: string, args: Record<string, unknown> = {}) =>
  asked({ t: 'eval', id, js, args }, (r) => JSON.parse(r.value as string) as T)

/** The tab as it stands, once what an action set off has settled: a load it started, done or given up on. */
const settled = async (id: string, waitMs = SETTLE_MS): Promise<Tab | Refusal> => {
  await sleep(LOOK_MS)
  const deadline = Date.now() + waitMs
  for (;;) {
    const reply = await asked({ t: 'tabs' }, (r) => (r.tabs as Tab[]).find((t) => t.id === id) ?? refusal('not_found', `tab ${id} closed`))
    if (isRefusal(reply) || !reply.loading || Date.now() > deadline) return reply
    await sleep(LOOK_MS)
  }
}

/** What an action answers: what it did, then where the tab stands. */
const after = async (id: string, did: string) => {
  const tab = await settled(id)
  if (isRefusal(tab)) return tab
  return failedLoad(tab) ?? { said: `${did}\nNow: ${tab.title || '(untitled)'}  ${tab.url}${tab.loading ? '  (still loading)' : ''}` }
}

/** A load the action set off that failed: refused, saying where the tab stayed. */
const failedLoad = (tab: Tab) =>
  tab.failure ? refusal('refused', `the page didn't load: ${tab.failure.replace(/\.$/, '')}. The tab still shows ${tab.url || 'no page'}`) : undefined

/** What a console entry says, on one line per line of it. */
type ConsoleEntry = { level: string; text: string; frame: string; at: number }
const entryLine = (e: ConsoleEntry) =>
  `${new Date(e.at).toISOString().slice(11, 23)} ${e.level}${e.frame === 'main' ? '' : ` (${e.frame})`}: ${e.text}`

/** Keys under another name: Space is a space. */
const KEYS: Record<string, string> = { Space: ' ' }

type Snapshot = { title: string; url: string; scroll: string; dialogs: string[]; lines: string[] }

const snapshotSaid = (s: Snapshot) =>
  [`${s.title || '(untitled)'}  ${s.url}  (scrolled ${s.scroll} px)`, ...s.dialogs.map((d) => `Open dialog: ${d}`), '', ...(s.lines.length ? s.lines : ['(nothing to act on)'])].join('\n')

const start = (_ctx: StartCtx) => ({
  reads: {
    tabs: (_q: unknown, ctx: CallCtx) =>
      asked({ t: 'tabs' }, (r) => {
        const tabs = r.tabs as Tab[]
        return { tabs, said: tabs.length ? tabs.map((t) => tabLine(t, sessionOf(ctx))).join('\n') : 'No tabs open.' }
      }),
    'text/<id>': ({ params }: { params: { id: string } }) =>
      asked({ t: 'text', id: params.id }, (r) => ({ url: r.url as string, title: r.title as string, text: r.text as string })),
    'console/<id>': ({ params }: { params: { id: string } }) =>
      asked({ t: 'console', id: params.id }, (r) => {
        const entries = r.entries as ConsoleEntry[]
        return { entries, said: entries.length ? entries.map(entryLine).join('\n') : 'Nothing said to the console since the tab opened.' }
      }),
    'snapshot/<id>': async ({ params }: { params: { id: string } }) => {
      const s = await drive<Snapshot>(params.id, SNAPSHOT)
      return isRefusal(s) ? s : { ...s, said: snapshotSaid(s) }
    },
  },
  verbs: {
    open: async (input: { url: string; profile?: string; background?: boolean }, ctx: CallCtx) => {
      const session = sessionOf(ctx)
      // A worker's page is its own: held for it, drawn in its tab row, out of the dock's.
      const opened = await asked(session ? { t: 'claim', key: claimOf(session, input.url), url: input.url } : { t: 'open', ...input }, (r) => r.tab as Tab)
      if (isRefusal(opened)) return opened
      const tab = await settled(opened.id)
      if (isRefusal(tab)) return tab
      return failedLoad(tab) ?? { tab, said: `Opened ${tabLine(tab, session)}` }
    },
    focus: ({ id }: { id: string }) => asked({ t: 'focus', id }, () => ({ said: `${id} in front.` })),
    close: ({ id }: { id: string }) => asked({ t: 'close', id }, () => ({ said: `Closed ${id}.` })),
    shot: ({ id, file }: { id: string; file: string }) => asked({ t: 'shot', id, file }, (r) => ({ file: r.file as string })),
    navigate: async ({ id, url }: { id: string; url: string }) => {
      const sent = await asked({ t: 'navigate', id, url }, () => true)
      return isRefusal(sent) ? sent : after(id, `Went to ${url}.`)
    },
    go: async ({ id, action }: { id: string; action: string }) => {
      const sent = await asked({ t: 'go', id, action }, () => true)
      return isRefusal(sent) ? sent : after(id, `${action[0].toUpperCase()}${action.slice(1)}.`)
    },
    click: async ({ id, ref }: { id: string; ref: string }) => {
      const what = await drive<string>(id, CLICK, { ref })
      return isRefusal(what) ? what : after(id, `Clicked ${ref} ${what}.`)
    },
    type: async ({ id, ref, text: given, append, submit }: { id: string; ref: string; text: string; append?: boolean; submit?: boolean }) => {
      // Text on stdin ends in the newline a heredoc or `<<<` adds: not the worker's to type (`--submit` presses Enter).
      const text = given.replace(/\n$/, '')
      const what = await drive<string>(id, TYPE, { ref, text, append: append ?? false })
      if (isRefusal(what)) return what
      if (submit) {
        const sent = await drive<string>(id, PRESS, { key: 'Enter', shift: false })
        if (isRefusal(sent)) return sent
      }
      return after(id, `Typed ${JSON.stringify(text)} into ${ref} ${what}${submit ? ', and pressed Enter' : ''}.`)
    },
    press: async ({ id, key: named, shift }: { id: string; key: string; shift?: boolean }) => {
      const key = KEYS[named] ?? named
      const at = await drive<string>(id, PRESS, { key, shift: shift ?? false })
      return isRefusal(at) ? at : after(id, `Pressed ${shift ? 'Shift+' : ''}${named}; the focus is on ${at}.`)
    },
    select: async ({ id, ref, option }: { id: string; ref: string; option: string }) => {
      const picked = await drive<string>(id, SELECT, { ref, option })
      return isRefusal(picked) ? picked : after(id, `Picked ${JSON.stringify(picked)} in ${ref}.`)
    },
    scroll: async ({ id, ref, pages }: { id: string; ref?: string; pages?: number }) => {
      const at = await drive<string>(id, SCROLL, { ref: ref ?? '', pages: pages ?? 1 })
      return isRefusal(at) ? at : { said: `Scrolled to ${at} px.` }
    },
    wait: async ({ id, text, ms }: { id: string; text?: string; ms?: number }) => {
      const limit = ms ?? SETTLE_MS
      const tab = await settled(id, limit)
      if (isRefusal(tab)) return tab
      if (text === undefined) return { said: `${tab.loading ? 'Still loading' : 'Loaded'}: ${tab.title || '(untitled)'}  ${tab.url}` }
      const deadline = Date.now() + limit
      for (;;) {
        const has = await drive<boolean>(id, HAS_TEXT, { text })
        // A page navigating away mid-look has no document to ask: look again.
        if (!isRefusal(has) && has) return { said: `The page says ${JSON.stringify(text)}.` }
        if (Date.now() > deadline) return refusal('refused', `the page didn't say ${JSON.stringify(text)} in ${limit / 1000} s: take a snapshot to see what it says`)
        await sleep(LOOK_MS)
      }
    },
    eval: async ({ id, js }: { id: string; js: string }) => {
      const value = await drive<unknown>(id, evalBody(js))
      if (isRefusal(value)) return value
      const nothing = typeof value === 'object' && value !== null && Object.keys(value).length === 1 && (value as { undefined?: boolean }).undefined === true
      return nothing ? { value: null, said: 'undefined' } : { value, said: JSON.stringify(value, null, 2) }
    },
  },
  halt: () => {},
})

export default start
