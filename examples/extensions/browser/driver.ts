/**
 * The driver (spike): what a worker does in a page, as bodies of async functions the app runs in the tab
 * (`eval` on browser.sock, apps/macos/Sources/BrowserSocket.swift), in a world of their own that shares the page's
 * document but not its scripts. Each answers a JSON string. Their arguments arrive as variables of the same names.
 *
 * A snapshot names each element a worker can act on by a ref (`e12`), kept for the element while its document lives:
 * a ref from a page navigated away from, or an element taken off it, is refused with what to do. It reaches into open
 * shadow roots and frames of the page's own origin; a frame of another origin is named, not entered. What WebKit gives
 * a page's own scripts is all a driver has: its clicks and keys are events it makes, which a page can tell from the
 * user's (`isTrusted`), and a key's default (a character typed, a form sent, focus moved) is done here by hand.
 */

/** The refs, kept in the world's globals, one per element and the same across snapshots, and what every body shares. */
const COMMON = `
const T = (globalThis.__tower ??= { n: 0, refs: new Map(), of: new WeakMap() })
const refOf = (el) => {
  let ref = T.of.get(el)
  if (!ref) { ref = 'e' + ++T.n; T.of.set(el, ref); T.refs.set(ref, new WeakRef(el)) }
  return ref
}
const find = (ref) => {
  const el = T.refs.get(ref)?.deref()
  if (!el || !el.isConnected) throw new Error('no element ' + ref + ' on the page now: take a snapshot again')
  return el
}
const clip = (s, n = 80) => { s = (s || '').replace(/\\s+/g, ' ').trim(); return s.length > n ? s.slice(0, n - 1) + '…' : s }
const isField = (el) => ['INPUT', 'TEXTAREA', 'SELECT'].includes(el.tagName)
const editable = (el) => el.isContentEditable || el.matches('[contenteditable]:not([contenteditable=false])')
const describe = (el) => '<' + el.tagName.toLowerCase() + (el.id ? '#' + el.id : '') + '> ' +
  (el.type === 'checkbox' || el.type === 'radio' ? (el.checked ? 'checked' : 'unchecked') : JSON.stringify(isField(el) ? (el.type === 'password' ? (el.value ? '(a password)' : '') : clip(el.value, 40)) : clip(el.innerText, 40)))
/** The element the focus is in, through shadow roots and frames of the page's origin. */
const focused = () => {
  let el = document.activeElement
  for (;;) {
    if (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement
    else if (el?.tagName === 'IFRAME' && el.contentDocument?.activeElement) el = el.contentDocument.activeElement
    else return el ?? document.body
  }
}
const shown = (el) => el.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && ((r) => r.width > 0 && r.height > 0)(el.getBoundingClientRect())
/** Whether the user can't reach the element now: inert, or behind a modal dialog of its document or of a document framing it. */
const inert = (el) => {
  for (let at = el; at; at = at.ownerDocument.defaultView.frameElement) {
    if (at.closest('[inert]')) return true
    const modal = at.ownerDocument.querySelector('dialog:modal')
    if (modal && !modal.contains(at)) return true
  }
  return false
}
`

/** Every element a worker acts on, and the headings between them, in the document's order. */
export const SNAPSHOT = `${COMMON}
const ACTS = 'a[href],button,input:not([type=hidden]),textarea,select,summary,[role=button],[role=link],[role=checkbox],[role=radio],[role=tab],[role=menuitem],[role=menuitemcheckbox],[role=menuitemradio],[role=option],[role=switch],[role=textbox],[role=combobox],[role=searchbox],[role=slider],[contenteditable]:not([contenteditable=false]),[tabindex]:not([tabindex="-1"])'
const HEADS = 'h1,h2,h3,h4'
const labelled = (el) => el.getAttribute('aria-labelledby')?.split(/\\s+/).map((id) => el.getRootNode().getElementById?.(id)?.innerText ?? '').join(' ')
const nameOf = (el) => clip(el.getAttribute('aria-label') || labelled(el) || el.labels?.[0]?.innerText || (isField(el) || editable(el) ? '' : el.innerText) || el.getAttribute('placeholder') || el.getAttribute('title') || el.getAttribute('alt') || el.querySelector('img[alt]')?.alt || (el.type === 'submit' ? el.value : ''))
const INPUTS = { checkbox: 'checkbox', radio: 'radio', submit: 'button', button: 'button', reset: 'button', image: 'button', search: 'searchbox', range: 'slider', file: 'file' }
const TAGS = { A: 'link', BUTTON: 'button', TEXTAREA: 'textbox', SELECT: 'combobox', SUMMARY: 'button' }
const roleOf = (el) => el.getAttribute('role') || TAGS[el.tagName] || (el.tagName === 'INPUT' ? INPUTS[el.type] || 'textbox' : editable(el) ? 'textbox' : 'clickable')
const stateOf = (el, role) => {
  const out = []
  if (el.tagName === 'SELECT') out.push('= "' + clip(el.selectedOptions[0]?.text, 40) + '"', 'options: ' + [...el.options].slice(0, 12).map((o) => JSON.stringify(clip(o.text, 30))).join(', ') + (el.options.length > 12 ? ', …' : ''))
  else if (role === 'checkbox' || role === 'radio' || role === 'switch') out.push(el.checked || el.getAttribute('aria-checked') === 'true' ? 'checked' : 'unchecked')
  else if (isField(el)) out.push(el.type === 'password' ? (el.value ? '= (a password)' : '= ""') : '= ' + JSON.stringify(clip(el.value, 60)))
  else if (editable(el)) out.push('= ' + JSON.stringify(clip(el.innerText, 60)))
  if (el.tagName === 'A') out.push('→ ' + clip(el.getAttribute('href'), 60))
  if (el.disabled || el.getAttribute('aria-disabled') === 'true') out.push('disabled')
  if (el.getAttribute('aria-expanded')) out.push(el.getAttribute('aria-expanded') === 'true' ? 'expanded' : 'collapsed')
  if (el === focused()) out.push('focused')
  if (inert(el)) out.push('inert: behind a dialog')
  return out.join(' ')
}
/** Each element under \`root\`, in order: an open shadow root's right after its host, a frame's document after the frame. */
function* elements(root, depth) {
  for (const el of root.querySelectorAll('*')) {
    yield [el, depth]
    if (el.shadowRoot) yield* elements(el.shadowRoot, depth)
    if (el.tagName === 'IFRAME' || el.tagName === 'FRAME') {
      let inner = null
      try { inner = el.contentDocument } catch {}
      if (inner?.documentElement) { yield [{ frame: el, inner: true }, depth]; yield* elements(inner, depth + 1) }
      else yield [{ frame: el, inner: false }, depth]
    }
  }
}
const lines = []
const LIMIT = 600
for (const [el, depth] of elements(document, 0)) {
  if (lines.length >= LIMIT) { lines.push('… (more: read the page with text, or eval)'); break }
  const pad = '  '.repeat(depth)
  if (el.frame) {
    if (shown(el.frame)) lines.push(pad + (el.inner ? '[frame ' + clip(el.frame.title || el.frame.name || el.frame.src || 'srcdoc', 60) + ']' : '[frame from ' + clip(el.frame.src, 60) + ': another origin, not reached]'))
    continue
  }
  if (!el.matches(ACTS + ',' + HEADS) || !shown(el)) continue
  if (el.matches(HEADS) && !el.matches(ACTS)) { lines.push(pad + '#'.repeat(+el.tagName[1]) + ' ' + clip(el.innerText)); continue }
  const role = roleOf(el)
  lines.push(pad + '[' + refOf(el) + '] ' + role + ' ' + JSON.stringify(nameOf(el)) + (((s) => (s ? ' ' + s : ''))(stateOf(el, role))))
}
const dialogs = [...document.querySelectorAll('dialog[open],[role=dialog],[aria-modal=true]')].filter(shown)
return JSON.stringify({
  title: document.title,
  url: location.href,
  scroll: Math.round(scrollY) + ' of ' + Math.max(0, document.documentElement.scrollHeight - innerHeight),
  dialogs: dialogs.map(describe),
  lines,
})
`

/** Clicks `ref` as a pointer would, in its middle, after scrolling it into view; refused when something covers it. */
export const CLICK = `${COMMON}
const el = find(ref)
el.scrollIntoView({ block: 'center', inline: 'center' })
const r = el.getBoundingClientRect()
const x = r.left + r.width / 2, y = r.top + r.height / 2
// Asked of the element's own root (its shadow root, its frame's document), in that root's coordinates.
const at = el.getRootNode().elementFromPoint(x, y)
if (at && !el.contains(at) && !at.contains(el)) throw new Error(ref + ' is covered by ' + describe(at) + ': close what covers it, or act on that')
const target = at && el.contains(at) ? at : el
const view = el.ownerDocument.defaultView
const o = { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, view, button: 0 }
target.dispatchEvent(new view.PointerEvent('pointerover', o))
target.dispatchEvent(new view.MouseEvent('mouseover', o))
target.dispatchEvent(new view.PointerEvent('pointerdown', { ...o, buttons: 1, pointerType: 'mouse', isPrimary: true }))
target.dispatchEvent(new view.MouseEvent('mousedown', { ...o, buttons: 1 }))
el.focus?.({ preventScroll: true })
target.dispatchEvent(new view.PointerEvent('pointerup', { ...o, pointerType: 'mouse', isPrimary: true }))
target.dispatchEvent(new view.MouseEvent('mouseup', o))
target.click()
return JSON.stringify(describe(el))
`

/** Types `text` into `ref`, in place of what it holds unless `append`, as an edit the page hears (`input`). */
export const TYPE = `${COMMON}
const el = find(ref)
const doc = el.ownerDocument
el.scrollIntoView({ block: 'center' })
el.focus()
if (focused() !== el && !el.contains(focused())) throw new Error(ref + ' takes no typing: ' + describe(el))
if (!append) {
  if (typeof el.select === 'function') el.select()
  else doc.execCommand('selectAll')
} else if (typeof el.setSelectionRange === 'function' && el.type !== 'email' && el.type !== 'number') el.setSelectionRange(el.value.length, el.value.length)
const typed = text === '' ? doc.execCommand('delete') : doc.execCommand('insertText', false, text)
if (!typed) {
  // A field the editing commands don't reach: its value set as the page's own setter would, then told.
  const view = doc.defaultView
  const proto = el.tagName === 'TEXTAREA' ? view.HTMLTextAreaElement.prototype : view.HTMLInputElement.prototype
  Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, append ? el.value + text : text)
  el.dispatchEvent(new view.InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }))
}
el.dispatchEvent(new Event('change', { bubbles: true }))
return JSON.stringify(describe(el))
`

/**
 * Presses `key` where the focus is, doing by hand the default a browser would: Enter sends a field's form or clicks a
 * button or link, Space clicks a button or toggles a box, Tab moves the focus, Escape closes a modal dialog, Backspace
 * and Delete delete, a character types. Answers where the focus is after, once the page has had a moment.
 */
export const PRESS = `${COMMON}
const el = focused()
const doc = el.ownerDocument
const view = doc.defaultView
const CODES = { Enter: 'Enter', Tab: 'Tab', Escape: 'Escape', Backspace: 'Backspace', Delete: 'Delete', ' ': 'Space', ArrowUp: 'ArrowUp', ArrowDown: 'ArrowDown', ArrowLeft: 'ArrowLeft', ArrowRight: 'ArrowRight' }
const init = { key, code: CODES[key] ?? (/^[a-z]$/i.test(key) ? 'Key' + key.toUpperCase() : /^[0-9]$/.test(key) ? 'Digit' + key : ''), bubbles: true, cancelable: true, composed: true, shiftKey: shift }
const go = el.dispatchEvent(new view.KeyboardEvent('keydown', init))
if (key.length === 1) el.dispatchEvent(new view.KeyboardEvent('keypress', init))
const typing = editable(el) || (isField(el) && el.tagName !== 'SELECT' && !['checkbox', 'radio', 'button', 'submit', 'reset'].includes(el.type))
const role = el.getAttribute('role')
if (go) {
  if (key === 'Enter' && el.form && el.tagName === 'INPUT') el.form.requestSubmit()
  else if (key === 'Enter' && (el.tagName === 'BUTTON' || el.tagName === 'A' || role === 'button' || role === 'link')) el.click()
  else if (key === ' ' && !typing && (el.tagName === 'BUTTON' || ['checkbox', 'radio'].includes(el.type) || ['button', 'checkbox', 'switch', 'radio'].includes(role))) el.click()
  else if (key === 'Tab') {
    const all = [...doc.querySelectorAll('a[href],button,input:not([type=hidden]),textarea,select,[tabindex]:not([tabindex="-1"]),[contenteditable]:not([contenteditable=false])')].filter((e) => !e.disabled && e.checkVisibility() && !inert(e))
    all[(all.indexOf(el) + (shift ? -1 : 1) + all.length) % all.length]?.focus()
  } else if (key === 'Escape') {
    const modal = doc.querySelector('dialog:modal')
    if (modal) modal.requestClose ? modal.requestClose() : modal.close()
  } else if (key === 'Backspace' && typing) doc.execCommand('delete')
  else if (key === 'Delete' && typing) doc.execCommand('forwardDelete')
  else if (key.length === 1 && typing) doc.execCommand('insertText', false, key)
}
el.dispatchEvent(new view.KeyboardEvent('keyup', init))
await new Promise((resolve) => setTimeout(resolve, 50))
const now = focused()
return JSON.stringify(now !== doc.body && now.checkVisibility() ? describe(now) : 'nothing (the page)')
`

/** Picks the option of select `ref` whose value or text is `option`. */
export const SELECT = `${COMMON}
const el = find(ref)
if (el.tagName !== 'SELECT') throw new Error(ref + ' is no select: ' + describe(el) + '. Click it, then the option')
const opt = [...el.options].find((o) => o.value === option) ?? [...el.options].find((o) => o.text.trim() === option)
if (!opt) throw new Error(ref + ' has no option ' + JSON.stringify(option) + ': it has ' + [...el.options].map((o) => JSON.stringify(o.text.trim())).join(', '))
el.value = opt.value
el.dispatchEvent(new Event('input', { bubbles: true }))
el.dispatchEvent(new Event('change', { bubbles: true }))
return JSON.stringify(opt.text.trim())
`

/** Scrolls `ref` into view, or the page by `pages` screens (negative: up). */
export const SCROLL = `${COMMON}
if (ref) find(ref).scrollIntoView({ block: 'center' })
else scrollBy(0, pages * innerHeight * 0.85)
return JSON.stringify(Math.round(scrollY) + ' of ' + Math.max(0, document.documentElement.scrollHeight - innerHeight))
`

/** Whether the page's text holds `text` yet. */
export const HAS_TEXT = `return JSON.stringify(document.body ? document.body.innerText.includes(text) : false)`

/**
 * A worker's own script: `js`, the body of an async function, its return value answered as JSON: an element as the
 * snapshot describes one, `undefined` as `{"undefined": true}` (JSON has none).
 */
export const evalBody = (js: string) => `${COMMON}
const value = await (async () => {\n${js}\n})()
return JSON.stringify(value === undefined ? { undefined: true } : value, (_, v) => (v && typeof v === 'object' && typeof v.nodeType === 'number' && typeof v.nodeName === 'string' ? (v.nodeType === 1 ? describe(v) : '#' + v.nodeName) : v))`
