import { type Card, webAt } from '/lib/board.js'
import { type BrowserTabHandle, browserBridge, browserTabs, mountBrowserTab, tabName } from '/lib/browser-tab.js'
import { ICON, type Mount, type Tab, viewLayer } from '/lib/view.js'
import { esc } from '/lib/words.js'

/**
 * `tower/web`, the web pages opened from a worker, links clicked in its terminal, in Tower.app's browser (spike): a tab
 * on the worker while it has any, a row of its pages over the one open. Each page is the app's tab held by its `web`
 * subject's key, so it is found again, where it was, each time it is drawn; closing one closes the app's tab. Outside
 * Tower.app it has no tab, and a link opens a tab of the browser's own.
 */

const ID = 'tower/web'

const CSS = `:where([data-view="${ID}"]) {
  position: absolute; inset: 0; display: flex; flex-direction: column; gap: var(--sp-s); padding: var(--sp-s);
  & > .web-pages { display: flex; gap: var(--sp-2xs); overflow-x: auto; flex-shrink: 0; }
  & > .web-page { display: flex; flex: 1; min-height: 0; }
  & .web-page-tab { display: inline-flex; align-items: center; gap: var(--sp-2xs); max-width: 16rem; min-height: var(--control);
    padding: 0 var(--sp-2xs) 0 var(--sp-s); font: var(--fs-s) var(--ui); color: var(--muted); background: transparent;
    border: 1px solid var(--line); border-radius: var(--radius-control); cursor: pointer; }
  & .web-page-tab.on { color: var(--ink); background: var(--panel); }
  & .web-page-tab > .what { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
}`

/** The key every `web` subject of worker `card` starts with. */
const prefixOf = (card: string) => `web:${card}/`

/** The app's tabs held for pages opened from worker `card`, in the order the app keeps them. */
const pagesOf = (card: string) => browserTabs().filter((t) => t.claim?.startsWith(prefixOf(card)))

/** How many pages the worker has open, on a tab only while it has one, and only in Tower.app. */
export const tab: Tab = (_board, subject) => {
  const n = browserBridge() ? pagesOf((subject.value as Card).id).length : 0
  return n ? { text: String(n) } : undefined
}

export const mount: Mount = (host, { subject }) => {
  const bridge = browserBridge()
  if (!bridge) throw new Error(`${ID} draws Tower.app's browser tabs: it has no tab outside Tower.app`)
  let card = (subject.value as Card).id
  host.innerHTML = `<style>${viewLayer(CSS)}</style><div class="web-pages" role="tablist" aria-label="web pages"></div><div class="web-page"></div>`
  const strip = host.querySelector<HTMLElement>('.web-pages')!
  const box = host.querySelector<HTMLElement>('.web-page')!
  /** The page open, by its key, and whether the app has listed its tab yet: one gone after that was closed elsewhere. */
  let open: { key: string; handle: BrowserTabHandle; listed: boolean } | undefined
  let shown = true

  const draw = () => {
    strip.innerHTML = pagesOf(card)
      .map((p) => {
        const on = p.claim === open?.key
        return `<button class="web-page-tab ${on ? 'on' : ''}" role="tab" aria-selected="${on}" data-page="${esc(p.claim!)}" data-tip="${esc(p.url || 'no page yet')}">
        <span class="what">${p.loading ? '… ' : ''}${esc(tabName(p))}</span>
        <span class="icon-btn" data-shut="${esc(p.id)}" aria-hidden="true" data-tip="close this page">${ICON.close}</span></button>`
      })
      .join('')
  }

  const shut = () => {
    open?.handle.close()
    open = undefined
    box.replaceChildren()
  }

  const openPage = (key: string) => {
    if (open?.key === key) return
    shut()
    open = { key, handle: mountBrowserTab(box, bridge, { claim: key, url: webAt(key)!.url }), listed: false }
    open.handle.visible(shown)
    draw()
  }

  /** The page open closed elsewhere is let go, not claimed again; with none open, the first of the worker's opens. */
  const onNews = () => {
    const pages = pagesOf(card)
    if (open) {
      const listed = pages.some((p) => p.claim === open!.key)
      if (open.listed && !listed) shut()
      else open.listed ||= listed
    }
    if (!open && pages[0]) openPage(pages[0].claim!)
    draw()
    host.dispatchEvent(new CustomEvent('tab', { bubbles: true }))
  }

  strip.addEventListener('click', (e) => {
    const target = e.target as HTMLElement
    const closing = target.closest<HTMLElement>('[data-shut]')?.dataset.shut
    if (closing) return void bridge.postMessage({ t: 'close', id: closing })
    const page = target.closest<HTMLElement>('[data-page]')?.dataset.page
    if (page) openPage(page)
  })
  addEventListener('tower-browser', onNews)
  onNews()

  return {
    update(_board, at) {
      card = (at.value as Card).id
      draw()
    },
    show(s) {
      if (s.kind !== 'web') return false
      openPage(s.key)
      return true
    },
    visible(on) {
      shown = on
      open?.handle.visible(on)
    },
    tab() {
      const n = pagesOf(card).length
      return n ? { text: String(n) } : undefined
    },
    close() {
      removeEventListener('tower-browser', onNews)
      shut()
    },
  }
}
