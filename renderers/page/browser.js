import { ICON, morphPanel } from '/lib/view.js'
import { esc } from '/lib/words.js'
import { $ } from './kit.js'

/**
 * @typedef {{ id: string, url: string, title: string, loading: boolean, profile: string, claim?: string }} WebTab
 * @typedef {{ tabs: WebTab[], show?: string }} BrowserNews
 * @typedef {{ postMessage(message: unknown): void }} NativeBridge
 */

/** Tower.app's browser, when this page runs in it (apps/macos/Sources/App.swift); none in a browser tab. */
const native = /** @type {NativeBridge | undefined} */ (/** @type {{ webkit?: { messageHandlers?: { towerBrowser?: NativeBridge } } }} */ (/** @type {unknown} */ (window)).webkit?.messageHandlers?.towerBrowser)

/** The open tab's pane, under the dock's tabs: its least height, and its height until the viewer drags (as a shell's). */
const WEB_MIN_PX = 160
const WEB_DEFAULT = '50vh'

/** What a tab is called on its button: its title, else its host, else new. @param {WebTab} tab */
const tabName = (tab) => tab.title || (tab.url ? new URL(tab.url).host : '') || 'New tab'

/**
 * Browser tabs docked under the main pane, beside the shells (spike): the tabs are Tower.app's, its web views; this page
 * draws their strip and keeps a box in the dock, the pane, which the app lays the open tab over. Opening one closes the
 * open shell, and the reverse. In a browser tab, with no app to hold them, none of this shows.
 * @param {{ closeShell: () => void }} deps
 */
export function browser(deps) {
  /** @type {WebTab[]} */
  let tabs = []
  /** The tab open in the dock. @type {string | undefined} */
  let open

  const split = $('shells-split')
  const pane = $('web-pane')

  function stripHtml() {
    const add = `<button class="tab-add" data-web-new aria-label="new tab" data-tip="new browser tab">${ICON.plus}</button>`
    return `<span class="eyebrow">web</span>${add}` + tabs.map((tab) =>
      `<button class="tab ${tab.id === open ? 'open' : ''}" data-web-tab="${esc(tab.id)}" data-tip="${esc(tab.url || 'no page yet')}">
      <span class="what">${tab.loading ? '… ' : ''}${esc(tabName(tab))}</span>
      <span class="icon-btn" data-web-close="${esc(tab.id)}" aria-hidden="true" data-tip="close this tab">${ICON.close}</span></button>`).join('')
  }

  const render = () => morphPanel($('web-tabs'), stripHtml())

  /** Tells the app where the pane is, in CSS px of the page, so the open tab lies over it. */
  function place() {
    if (!native || !open) return
    const r = pane.getBoundingClientRect()
    native.postMessage({ t: 'place', id: open, rect: { x: r.x, y: r.y, width: r.width, height: r.height } })
  }

  /** @param {string} id */
  function openWeb(id) {
    if (open === id) return place()
    deps.closeShell()
    open = id
    $('main').classList.add('web-open')
    const chrome = /** @type {HTMLElement} */ (pane.parentElement).offsetHeight - pane.offsetHeight
    split.setAttribute('min', `${WEB_MIN_PX + chrome}px`)
    split.setAttribute('default-size', `calc(${WEB_DEFAULT} + ${chrome}px)`)
    split.removeAttribute('disabled')
    render()
    requestAnimationFrame(place)
  }

  /** Takes the tab out of the dock: it keeps its page until it is closed. */
  function closeWeb() {
    if (!open) return
    const id = open
    open = undefined
    native?.postMessage({ t: 'hide', id })
    $('main').classList.remove('web-open')
    split.setAttribute('disabled', '')
    render()
  }

  /** @param {string} id */
  const toggleWeb = (id) => (id === open ? closeWeb() : openWeb(id))

  if (native) {
    $('web-tabs').hidden = false
    new ResizeObserver(place).observe(pane)
    addEventListener('resize', place)
    $('web-tabs').addEventListener('click', (e) => {
      const target = /** @type {HTMLElement} */ (e.target)
      const shut = target.closest('[data-web-close]')
      if (shut) return native.postMessage({ t: 'close', id: /** @type {HTMLElement} */ (shut).dataset.webClose })
      if (target.closest('[data-web-new]')) return native.postMessage({ t: 'open' })
      const tab = /** @type {HTMLElement | null} */ (target.closest('[data-web-tab]'))?.dataset.webTab
      if (tab) toggleWeb(tab)
    })
    addEventListener('tower-browser', (e) => {
      const news = /** @type {CustomEvent<BrowserNews>} */ (e).detail
      // A tab a worker's showing holds is drawn in that worker's tab, never here.
      tabs = news.tabs.filter((t) => !t.claim)
      if (open && !tabs.some((t) => t.id === open)) closeWeb()
      if (news.show) openWeb(news.show)
      render()
    })
    render()
    native.postMessage({ t: 'ready' })
  }

  return { closeWeb }
}
