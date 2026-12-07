/**
 * A tab of Tower.app's browser in a box of a renderer's (spike): the toolbar drawn here, in the tower's look and theme,
 * and below it an empty box the app lays the tab's web view over. The app answers `webkit.messageHandlers.towerBrowser`
 * (apps/macos/Sources/App.swift) and tells the page of every change to its tabs as a `tower-browser` event; outside
 * Tower.app there is no bridge, and a renderer draws its own fallback.
 */
import { ICON } from './icons.ts'

/** The app's side, when the page runs in Tower.app: every request answers a promise. */
export type BrowserBridge = { postMessage(message: unknown): Promise<unknown> }

/** A tab as the app lists it. `claim` is the key a box holds it by (a worker's showing). */
export type WebTab = { id: string; url: string; title: string; loading: boolean; profile: string; canGoBack: boolean; canGoForward: boolean; claim?: string }

/** A `tower-browser` event's detail: the tabs; a tab to bring into view (`show`); a tab whose address to focus (⌘L). */
export type BrowserNews = { tabs: WebTab[]; show?: string; address?: string }

/** Which tab a box holds: one by its id (the dock's), or the one held for a key, opened on `url` the first time. */
export type TabSource = { id: string } | { claim: string; url: string }

/** A tab mounted in a box: shown or hidden with its renderer's tab, taken off the page when the box goes. */
export type BrowserTabHandle = { visible(on: boolean): void; close(): void }

/** Tower.app's browser, when this page runs in it. */
export const browserBridge = (): BrowserBridge | undefined =>
  (globalThis as { webkit?: { messageHandlers?: { towerBrowser?: BrowserBridge } } }).webkit?.messageHandlers?.towerBrowser

/**
 * The app's tabs as it last told this page, one list for every reader of it here (a view's tab, a renderer's strip),
 * since the modules of one page share this one. A cache of the app's state: the app holds the tabs.
 */
let told: WebTab[] = []

/** The app's tabs as it last told this page: none outside Tower.app, and none until its first word. */
export const browserTabs = (): readonly WebTab[] => told

const atLoad = browserBridge()
if (atLoad) {
  addEventListener('tower-browser', (e) => (told = (e as CustomEvent<BrowserNews>).detail.tabs))
  void (atLoad.postMessage({ t: 'tabs' }) as Promise<WebTab[]>).then((tabs) => (told = tabs))
}

/** The tab the app holds for `key`, opened on `url` the first time: in `browserTabs` as soon as it answers. */
export const claimTab = async (bridge: BrowserBridge, key: string, url: string): Promise<WebTab> => {
  const tab = (await bridge.postMessage({ t: 'claim', key, url })) as WebTab
  told = [...told.filter((t) => t.id !== tab.id), tab]
  return tab
}

/** What a tab is called: its title, else its host, else new. */
export const tabName = (tab: WebTab): string => tab.title || (tab.url ? new URL(tab.url).host : '') || 'New tab'

const RELOAD = `<svg class="icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M13 8a5 5 0 1 1-1.6-3.7"/><path d="M13.2 2.3v3.2H10"/></svg>`

/** The toolbar's look, from the design's tokens, so it follows the theme and scheme as every control does. */
export const BROWSER_TAB_CSS = `
.tower-browser { display: flex; flex-direction: column; flex: 1; min-height: 0; gap: var(--sp-s); }
.tower-browser-bar { display: flex; align-items: center; gap: var(--sp-2xs); }
.tower-browser-bar .icon-btn { color: var(--muted); }
.tower-browser-bar .icon-btn:disabled { opacity: .35; }
.tower-browser-bar [data-go="forward"] .icon { transform: scaleX(-1); }
.tower-browser-bar form { display: flex; flex: 1; min-width: 0; }
.tower-browser-bar input { flex: 1; min-width: 0; min-height: var(--control); padding: 0 var(--sp-m); margin-left: var(--sp-xs);
  font: var(--fs-s) var(--mono); color: var(--ink); background: var(--panel); border: 1px solid var(--line); border-radius: var(--radius-control); }
.tower-browser-bar input:focus { outline: 2px solid var(--focus, var(--deco)); outline-offset: -1px; }
.tower-browser-bar input:not(:focus) { color: var(--muted); }
.tower-browser-page { flex: 1; min-height: 0; background: var(--panel); border: 1px solid var(--line); border-radius: var(--radius-control); }
`

/**
 * A rect of this document's, in the window's CSS px, where the app lays tabs: offset by each frame this page runs in
 * (a renderer the dock frames), out to the window's page. A frame's content starts inside its border and padding.
 */
const inWindow = (r: DOMRect): { x: number; y: number; width: number; height: number } => {
  let { x, y } = r
  for (let w: Window = window; w !== w.parent && w.frameElement; w = w.parent) {
    const frame = w.frameElement as HTMLElement
    const at = frame.getBoundingClientRect()
    const style = w.parent.getComputedStyle(frame)
    x += at.x + frame.clientLeft + parseFloat(style.paddingLeft)
    y += at.y + frame.clientTop + parseFloat(style.paddingTop)
  }
  return { x, y, width: r.width, height: r.height }
}

/**
 * Mounts a tab in `host`: the toolbar, and the box the app lays the page over, placed again whenever the box changes
 * size or the window does. The box carries `data-browser-tab`, for a renderer that draws the tab's picture there while
 * a menu of its own is open over it, and `data-tip-avoid`, so every tip on the page stands clear of it and none needs
 * a picture. A claimed tab closed elsewhere is claimed again, fresh.
 */
export function mountBrowserTab(host: HTMLElement, bridge: BrowserBridge, source: TabSource): BrowserTabHandle {
  host.innerHTML = `<style>${BROWSER_TAB_CSS}</style><div class="tower-browser">
    <div class="tower-browser-bar">
      <button class="icon-btn" data-go="back" aria-label="back" data-tip="back">${ICON.back}</button>
      <button class="icon-btn" data-go="forward" aria-label="forward" data-tip="forward">${ICON.back}</button>
      <button class="icon-btn" data-go="reload" aria-label="reload" data-tip="reload">${RELOAD}</button>
      <form><input type="text" spellcheck="false" autocomplete="off" placeholder="Search or type an address" aria-label="address"></form>
    </div>
    <div class="tower-browser-page" data-tip-avoid></div>
  </div>`
  const box = host.querySelector<HTMLElement>('.tower-browser-page')!
  const input = host.querySelector<HTMLInputElement>('input')!
  const [back, forward, reload] = [...host.querySelectorAll<HTMLButtonElement>('[data-go]')]
  let id = 'id' in source ? source.id : undefined
  let shown = true
  let closed = false

  const place = () => {
    if (!id || closed) return
    const r = inWindow(box.getBoundingClientRect())
    void bridge.postMessage(shown && r.width && r.height ? { t: 'place', id, rect: r } : { t: 'hide', id })
  }

  /** The toolbar as the tab stands: its address unless the user is typing one, its history, loading or not. */
  const draw = (tab: WebTab) => {
    if (document.activeElement !== input) input.value = tab.url
    back.disabled = !tab.canGoBack
    forward.disabled = !tab.canGoForward
    reload.dataset.go = tab.loading ? 'stop' : 'reload'
    reload.innerHTML = tab.loading ? ICON.close : RELOAD
    reload.setAttribute('aria-label', reload.dataset.go)
    reload.dataset.tip = reload.dataset.go
  }

  /** A claim on its way: news arriving meanwhile waits for it rather than claiming again. */
  let claiming: Promise<void> | undefined

  /** Draws the tab as `tabs` has it; a claimed tab missing from them (never claimed yet, or closed) is claimed. */
  const take = async (tabs: WebTab[]) => {
    const tab = tabs.find((t) => t.id === id)
    if (tab) return draw(tab)
    if (!('claim' in source) || claiming) return
    claiming = (async () => {
      const claimed = await claimTab(bridge, source.claim, source.url)
      id = claimed.id
      box.dataset.browserTab = id
      draw(claimed)
      place()
    })()
    await claiming
    claiming = undefined
  }

  const onNews = (e: Event) => {
    const news = (e as CustomEvent<BrowserNews>).detail
    void take(news.tabs)
    if (id && news.address === id) {
      input.focus()
      input.select()
    }
  }

  host.querySelector('.tower-browser-bar')!.addEventListener('click', (e) => {
    const go = (e.target as HTMLElement).closest<HTMLElement>('[data-go]')?.dataset.go
    if (go && id) void bridge.postMessage({ t: 'go', id, action: go })
  })
  host.querySelector('form')!.addEventListener('submit', (e) => {
    e.preventDefault()
    if (!id || !input.value.trim()) return
    void bridge.postMessage({ t: 'navigate', id, text: input.value })
    input.blur()
  })
  input.addEventListener('focus', () => input.select())
  input.addEventListener('keydown', (e) => e.key === 'Escape' && input.blur())

  const handle: BrowserTabHandle = {
    visible(on) {
      shown = on
      place()
    },
    close() {
      if (closed) return
      if (id) void bridge.postMessage({ t: 'hide', id })
      closed = true
      resized.disconnect()
      removeEventListener('resize', place)
      removeEventListener('tower-browser', onNews)
      removeEventListener('pagehide', handle.close)
    },
  }

  if (id) box.dataset.browserTab = id
  const resized = new ResizeObserver(place)
  resized.observe(box)
  addEventListener('resize', place)
  addEventListener('tower-browser', onNews)
  // A page going away (a frame the dock closes, a reload) takes its tab off the window: nothing else would.
  addEventListener('pagehide', handle.close)
  void (bridge.postMessage({ t: 'tabs' }) as Promise<WebTab[]>).then(async (tabs) => {
    await take(tabs)
    place()
    // A tab with no page yet waits on an address.
    if (!tabs.find((t) => t.id === id)?.url) input.focus()
  })

  return handle
}
