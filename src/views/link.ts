import type { Board, CardShown } from '/lib/board.js'
import { shownTitle } from '/lib/cards.js'
import type { Tower } from '/lib/client.js'
import { documentCss, frameLook } from '/lib/design.js'
import { type Mount, type Mounted, viewLayer } from '/lib/view.js'
import { esc } from '/lib/words.js'

/**
 * `tower/link`, the view of an address a worker showed (`text/uri-list`): a url framed as it is, a link as a page whose
 * one click opens it, as a browser opens no tab by itself.
 */

const ID = 'tower/link'

const CSS = `:where([data-view="${ID}"]) {
  & > iframe { flex: 1; min-height: 0; width: 100%; border: 0; background: #fff; }
  & > iframe.doc { background: var(--panel); }
  & > .native { flex: 1; min-height: 0; }
}`

const DOC_CSS = `article { max-width: 980px; margin: 0; padding: var(--sp-xl) var(--sp-3xl) 48px; }`

type Address = CardShown & { card: string; project: string }

/** The link page, a document frame: the design's tokens and `article`, its link opening a tab of its own. */
const linkPage = (tower: Tower, callsign: string, s: Address) =>
  `<!doctype html><html ${frameLook(tower).root}><meta charset="utf-8"><base target="_blank">${frameLook(tower).links}<style>${documentCss}${DOC_CSS}</style><article><h4>${esc(callsign)} asks you to open</h4><h2>${esc(shownTitle(s))}</h2><p><code>${esc(s.target)}</code></p>
    <p><a href="${esc(s.target)}" rel="noreferrer"><b>Open ↗</b></a></p></article>`

/** The callsign of the worker that showed `s`, as the board holds it. */
const callsignOf = (board: Board, s: Address) => board.floors.flatMap((f) => f.cards).find((c) => c.id === s.card)?.callsign ?? s.card

type NativeBridge = { postMessage(message: unknown): Promise<unknown> }
type BrowserNews = { tabs: { id: string }[] }

/** Tower.app's browser, when the page runs in it (apps/macos/Sources/App.swift); none in a browser tab. */
const native = (globalThis as { webkit?: { messageHandlers?: { towerBrowser?: NativeBridge } } }).webkit?.messageHandlers?.towerBrowser

/**
 * The address in a real browser tab of Tower.app's (spike): the view keeps an empty box and the app lays a tab over it,
 * signed in as the user's tabs are and never refused framing, so a url and a link alike open in place. The tab is
 * claimed by the showing's subject, so the same showing finds the same tab, where it was, each time it is drawn.
 */
const mountNative = (host: HTMLElement, bridge: NativeBridge, key: string, s: Address): Mounted => {
  host.innerHTML = `<style>${viewLayer(CSS)}</style><div class="native" title="${esc(shownTitle(s))}"></div>`
  const box = host.querySelector<HTMLElement>('.native')!
  let id: string | undefined
  let shown = true
  let closed = false
  const place = () => {
    if (!id || closed) return
    const r = box.getBoundingClientRect()
    void bridge.postMessage(shown && r.width && r.height ? { t: 'place', id, rect: { x: r.x, y: r.y, width: r.width, height: r.height } } : { t: 'hide', id })
  }
  const claim = async () => {
    id = (await bridge.postMessage({ t: 'claim', key, url: s.target })) as string
    // Marks the box as a tab's, for a renderer that draws its picture there while a menu of its is open over it.
    box.dataset.browserTab = id
    place()
  }
  void claim()
  const resized = new ResizeObserver(place)
  resized.observe(box)
  // A tab closed elsewhere (`tower x browser close`) is claimed again, fresh.
  const onNews = (e: Event) => id && !(e as CustomEvent<BrowserNews>).detail.tabs.some((t) => t.id === id) && ((id = undefined), void claim())
  addEventListener('resize', place)
  addEventListener('tower-browser', onNews)
  return {
    update() {},
    visible(on) {
      shown = on
      place()
    },
    close() {
      if (id) void bridge.postMessage({ t: 'hide', id })
      closed = true
      resized.disconnect()
      removeEventListener('resize', place)
      removeEventListener('tower-browser', onNews)
    },
  }
}

export const mount: Mount = (host, { tower, board: first, subject }) => {
  let board = first
  const s = subject.value as Address
  if (native) return mountNative(host, native, subject.key, s)
  host.innerHTML =
    s.kind === 'url'
      ? `<style>${viewLayer(CSS)}</style><iframe title="${esc(shownTitle(s))}" src="${esc(s.target)}" allow="clipboard-read; clipboard-write"></iframe>`
      : `<style>${viewLayer(CSS)}</style><iframe class="doc" title="${esc(shownTitle(s))}" sandbox="allow-same-origin allow-popups allow-popups-to-escape-sandbox"></iframe>`
  const frame = host.querySelector('iframe')!
  const draw = () => s.kind === 'link' && (frame.srcdoc = linkPage(tower, callsignOf(board, s), s))
  draw()
  const offs = [tower.onScheme(draw), tower.prefs.on(draw), tower.onThemes(draw)]
  return {
    update(next) {
      board = next
    },
    close: () => offs.forEach((off) => off()),
  }
}
