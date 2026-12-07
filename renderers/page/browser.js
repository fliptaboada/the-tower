import { browserBridge, mountBrowserTab, tabName } from '/lib/browser-tab.js'
import { ICON, morphPanel } from '/lib/view.js'
import { esc } from '/lib/words.js'
import { $ } from './kit.js'

/**
 * @import { BrowserNews, BrowserTabHandle, WebTab } from '/lib/browser-tab.js'
 */

/** Tower.app's browser, when this page runs in it (apps/macos/Sources/App.swift); none in a browser tab. */
const native = browserBridge()

/** The open tab's pane, under the dock's tabs: its least height, and its height until the viewer drags (as a shell's). */
const WEB_MIN_PX = 160
const WEB_DEFAULT = '50vh'

/**
 * Browser tabs docked under the main pane, beside the shells (spike): the tabs are Tower.app's, its web views; this page
 * draws their strip, and in the pane the open tab's toolbar and the box the app lays its page over
 * (`/lib/browser-tab.js`). Opening one closes the open shell, and the reverse. In a browser tab, with no app to hold
 * them, none of this shows.
 * @param {{ closeShell: () => void }} deps
 */
export function browser(deps) {
  /** @type {WebTab[]} */
  let tabs = []
  /** The tab open in the dock, and its toolbar and box. @type {{ id: string, handle: BrowserTabHandle } | undefined} */
  let open

  const split = $('shells-split')
  const pane = $('web-pane')

  function stripHtml() {
    const add = `<button class="tab-add" data-web-new aria-label="new tab" data-tip="new browser tab">${ICON.plus}</button>`
    return `<span class="eyebrow">web</span>${add}` + tabs.map((tab) =>
      `<button class="tab ${tab.id === open?.id ? 'open' : ''}" data-web-tab="${esc(tab.id)}" data-tip="${esc(tab.url || 'no page yet')}">
      <span class="what">${tab.loading ? '… ' : ''}${esc(tabName(tab))}</span>
      <span class="icon-btn" data-web-close="${esc(tab.id)}" aria-hidden="true" data-tip="close this tab">${ICON.close}</span></button>`).join('')
  }

  const render = () => morphPanel($('web-tabs'), stripHtml())

  /** @param {string} id */
  function openWeb(id) {
    if (!native || open?.id === id) return
    deps.closeShell()
    open?.handle.close()
    $('main').classList.add('web-open')
    const chrome = /** @type {HTMLElement} */ (pane.parentElement).offsetHeight - pane.offsetHeight
    split.setAttribute('min', `${WEB_MIN_PX + chrome}px`)
    split.setAttribute('default-size', `calc(${WEB_DEFAULT} + ${chrome}px)`)
    split.removeAttribute('disabled')
    open = { id, handle: mountBrowserTab(pane, native, { id }) }
    render()
  }

  /** Takes the tab out of the dock: it keeps its page until it is closed. */
  function closeWeb() {
    if (!open) return
    open.handle.close()
    open = undefined
    pane.replaceChildren()
    $('main').classList.remove('web-open')
    split.setAttribute('disabled', '')
    render()
  }

  /** @param {string} id */
  const toggleWeb = (id) => (id === open?.id ? closeWeb() : openWeb(id))

  /**
   * The tabs hidden under a picture of themselves, by id: those a menu or dialog of the page's is open over. The app
   * lays a tab's view on the page, which draws nothing over it; while one of the page's own is open across a tab's box,
   * the box shows the tab's picture and the view hides, so the page draws over it.
   * @type {Set<string>}
   */
  const covered = new Set()
  /** @param {DOMRect} a @param {DOMRect} b */
  const overlaps = (a, b) => a.width > 0 && a.height > 0 && a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom
  /** Whether a tab's box is on screen: a tab kept under another is hidden by `visibility`, which plain `checkVisibility` passes over. @param {Element} box */
  const seen = (box) => box.checkVisibility({ visibilityProperty: true })

  async function coverCheck() {
    if (!native) return
    const overlays = [...document.querySelectorAll(':popover-open, dialog[open]')].map((el) => el.getBoundingClientRect())
    /** @type {Map<string, HTMLElement>} */
    const boxes = new Map([...document.querySelectorAll('[data-browser-tab]')].map((el) => [/** @type {HTMLElement} */ (el).dataset.browserTab ?? '', /** @type {HTMLElement} */ (el)]))
    const under = [...boxes].filter(([, box]) => seen(box) && overlays.some((o) => overlaps(o, box.getBoundingClientRect()))).map(([id]) => id)
    const uncover = [...covered].filter((id) => !under.includes(id))
    if (uncover.length) {
      uncover.forEach((id) => covered.delete(id))
      await native.postMessage({ t: 'uncover', ids: uncover })
      requestAnimationFrame(() => uncover.forEach((id) => (boxes.get(id)?.style.removeProperty('background'), boxes.get(id)?.style.removeProperty('border-color'))))
    }
    const cover = under.filter((id) => !covered.has(id))
    if (!cover.length) return
    cover.forEach((id) => covered.add(id))
    const pictures = /** @type {Record<string, string>} */ (await native.postMessage({ t: 'pictures', ids: cover }))
    const still = cover.filter((id) => covered.has(id) && pictures[id])
    // The picture fills the box's border box, where the app lays the page, its border hidden under it: the page holds still.
    still.forEach((id) => {
      boxes.get(id)?.style.setProperty('background', `center / 100% 100% no-repeat border-box url("${pictures[id]}")`)
      boxes.get(id)?.style.setProperty('border-color', 'transparent')
    })
    // Hidden a frame after its picture is drawn, unless what was open over it has closed meanwhile.
    requestAnimationFrame(() => native.postMessage({ t: 'cover', ids: still.filter((id) => covered.has(id)) }))
  }
  let checking = 0
  const scheduleCover = () => {
    cancelAnimationFrame(checking)
    checking = requestAnimationFrame(() => void coverCheck())
  }

  if (native) {
    // A popover or a dialog opening or closing anywhere on the page.
    document.addEventListener('toggle', scheduleCover, true)
    new MutationObserver(scheduleCover).observe(document.body, { subtree: true, attributes: true, attributeFilter: ['open', 'hidden'] })
    // While a tab's page shows in the main pane, the tips there stand above what they name, off the page, so a tip
    // needs no picture swap (and no flicker): menus and dialogs are still covered. Set as the pointer or the focus
    // arrives, before any tip shows.
    const tipsUp = () => {
      const main = $('main')
      const page = [...main.querySelectorAll('[data-browser-tab]')].some(seen)
      if (page) main.dataset.tipSide = 'top'
      else delete main.dataset.tipSide
    }
    document.addEventListener('pointerover', tipsUp, true)
    document.addEventListener('focusin', tipsUp, true)
    $('web-tabs').hidden = false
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
      if (open && !tabs.some((t) => t.id === open?.id)) closeWeb()
      // A tab to bring into view is the window's page's to show: framed (in the dock), this page leaves it to its framer.
      if (news.show && window.top === window) openWeb(news.show)
      render()
    })
    render()
    native.postMessage({ t: 'ready' })
  }

  return { closeWeb }
}
