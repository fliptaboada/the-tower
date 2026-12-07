/**
 * Browser (spike): the tower's side of Tower.app's tabs. Each verb and read is one request on the app's
 * `browser.sock` in the system root (apps/macos/Sources/BrowserSocket.swift): a JSON line out, a JSON line back.
 * Nothing is kept here: the tabs are the app's, asked each time.
 */
import { createConnection } from 'node:net'
import os from 'node:os'
import path from 'node:path'
import type { StartCtx } from '/lib/extension.js'

type Refusal = { t: 'error'; code: 'not_found' | 'refused' | 'unavailable' | 'invalid'; message: string }
type Tab = { id: string; url: string; title: string; loading: boolean; profile: string }
type Reply = { ok: true; [key: string]: unknown } | { ok: false; code: string; message: string }

const refusal = (code: Refusal['code'], message: string): Refusal => ({ t: 'error', code, message })

/** The app's socket: in the system root, the config's folder. */
const SOCKET = path.join(path.dirname(path.resolve(process.env.TOWER_CONFIG ?? path.join(os.homedir(), '.tower', 'config.json'))), 'browser.sock')

/** How long the app has to answer, a page's picture or text included. */
const ASK_MS = 15_000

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
  refusal((['not_found', 'invalid'].includes(reply.code) ? reply.code : 'refused') as Refusal['code'], reply.message)

const isRefusal = (reply: Reply | Refusal): reply is Refusal => (reply as Refusal).t === 'error'

/** Asks, then shapes an answer with `ok`, or passes a refusal on. */
const asked = async <T>(request: Record<string, unknown>, ok: (reply: Record<string, unknown>) => T): Promise<T | Refusal> => {
  const reply = await ask(request)
  if (isRefusal(reply)) return reply
  return reply.ok ? ok(reply) : asRefusal(reply)
}

export const tabLine = (tab: Tab) => `${tab.id}  ${tab.title || '(untitled)'}  ${tab.url}${tab.loading ? '  (loading)' : ''}${tab.profile === 'default' ? '' : `  [${tab.profile}]`}`

const start = (_ctx: StartCtx) => ({
  reads: {
    tabs: () =>
      asked({ t: 'tabs' }, (r) => {
        const tabs = r.tabs as Tab[]
        return { tabs, said: tabs.length ? tabs.map(tabLine).join('\n') : 'No tabs open.' }
      }),
    'text/<id>': ({ params }: { params: { id: string } }) =>
      asked({ t: 'text', id: params.id }, (r) => ({ url: r.url as string, title: r.title as string, text: r.text as string })),
  },
  verbs: {
    open: (input: { url: string; profile?: string; background?: boolean }) =>
      asked({ t: 'open', ...input }, (r) => ({ tab: r.tab, said: `Opened ${tabLine(r.tab as Tab)}` })),
    focus: ({ id }: { id: string }) => asked({ t: 'focus', id }, () => ({ said: `${id} in front.` })),
    close: ({ id }: { id: string }) => asked({ t: 'close', id }, () => ({ said: `Closed ${id}.` })),
    shot: ({ id, file }: { id: string; file: string }) => asked({ t: 'shot', id, file }, (r) => ({ file: r.file as string })),
  },
  halt: () => {},
})

export default start
