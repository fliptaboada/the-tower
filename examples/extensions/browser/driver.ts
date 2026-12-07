/**
 * The driver (spike): what a worker does in a page, as bodies of async functions the app runs in the tab
 * (`eval` on browser.sock, apps/macos/Sources/BrowserSocket.swift), in a world of their own that shares the page's
 * document but not its scripts. Each answers a JSON string. Their arguments arrive as variables of the same names.
 *
 * A snapshot names each element a worker can act on by a ref (`e12`), kept for the element while its document lives:
 * a ref from a page navigated away from, or an element taken off it, is refused with what to do. What WebKit gives a
 * page's own scripts is all a driver has: its clicks and keys are events it makes, which a page can tell from the
 * user's (`isTrusted`), and a key's default (a character typed, a form sent, focus moved) is done here by hand.
 */

/** The refs, kept in the world's globals: one per element, the same across snapshots. */
const REFS = `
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
const describe = (el) => '<' + el.tagName.toLowerCase() + (el.id ? '#' + el.id : '') + '> "' + clip(el.innerText, 40) + '"'
`

/** Every element a worker acts on, and the headings between them, in the document's order. */
export const SNAPSHOT = `${REFS}
const ACTS = 'a[href],button,input:not([type=hidden]),textarea,select,summary,[role=button],[role=link],[role=checkbox],[role=radio],[role=tab],[role=menuitem],[role=menuitemcheckbox],[role=menuitemradio],[role=option],[role=switch],[role=textbox],[role=combobox],[role=searchbox],[role=slider],[contenteditable=""],[contenteditable=true],[tabindex]:not([tabindex="-1"])'
const HEADS = 'h1,h2,h3,h4'
const shown = (el) => el.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && ((r) => r.width > 0 && r.height > 0)(el.getBoundingClientRect())
const labelled = (el) => el.getAttribute('aria-labelledby')?.split(/\\s+/).map((id) => document.getElementById(id)?.innerText ?? '').join(' ')
const field = (el) => ['INPUT', 'TEXTAREA', 'SELECT'].includes(el.tagName)
const nameOf = (el) => clip(el.getAttribute('aria-label') || labelled(el) || el.labels?.[0]?.innerText || (field(el) ? '' : el.innerText) || el.getAttribute('placeholder') || el.getAttribute('title') || el.getAttribute('alt') || el.querySelector('img[alt]')?.alt || (el.type === 'submit' ? el.value : ''))
const INPUTS = { checkbox: 'checkbox', radio: 'radio', submit: 'button', button: 'button', reset: 'button', image: 'button', search: 'searchbox', range: 'slider', file: 'file' }
const TAGS = { A: 'link', BUTTON: 'button', TEXTAREA: 'textbox', SELECT: 'combobox', SUMMARY: 'button' }
const roleOf = (el) => el.getAttribute('role') || TAGS[el.tagName] || (el.tagName === 'INPUT' ? INPUTS[el.type] || 'textbox' : el.isContentEditable ? 'textbox' : 'clickable')
const stateOf = (el, role) => {
  const out = []
  if (el.tagName === 'SELECT') out.push('= "' + clip(el.selectedOptions[0]?.text, 40) + '"', 'options: ' + [...el.options].slice(0, 12).map((o) => JSON.stringify(clip(o.text, 30))).join(', ') + (el.options.length > 12 ? ', …' : ''))
  else if (role === 'checkbox' || role === 'radio' || role === 'switch') out.push(el.checked || el.getAttribute('aria-checked') === 'true' ? 'checked' : 'unchecked')
  else if (field(el)) out.push(el.type === 'password' ? (el.value ? '= (a password)' : '= ""') : '= ' + JSON.stringify(clip(el.value, 60)))
  else if (el.isContentEditable) out.push('= ' + JSON.stringify(clip(el.innerText, 60)))
  if (el.tagName === 'A') out.push('→ ' + clip(el.getAttribute('href'), 60))
  if (el.disabled || el.getAttribute('aria-disabled') === 'true') out.push('disabled')
  if (el.getAttribute('aria-expanded')) out.push(el.getAttribute('aria-expanded') === 'true' ? 'expanded' : 'collapsed')
  if (el === document.activeElement) out.push('focused')
  return out.join(' ')
}
const lines = []
const LIMIT = 600
for (const el of document.querySelectorAll(ACTS + ',' + HEADS)) {
  if (lines.length >= LIMIT) { lines.push('… (more: read the page with text, or eval)'); break }
  if (!shown(el)) continue
  if (el.matches(HEADS) && !el.matches(ACTS)) { lines.push('#'.repeat(+el.tagName[1]) + ' ' + clip(el.innerText)); continue }
  const role = roleOf(el)
  lines.push('[' + refOf(el) + '] ' + role + ' ' + JSON.stringify(nameOf(el)) + (((s) => (s ? ' ' + s : ''))(stateOf(el, role))))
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
export const CLICK = `${REFS}
const el = find(ref)
el.scrollIntoView({ block: 'center', inline: 'center' })
const r = el.getBoundingClientRect()
const x = r.left + r.width / 2, y = r.top + r.height / 2
const at = document.elementFromPoint(x, y)
if (at && !el.contains(at) && !at.contains(el)) throw new Error(ref + ' is covered by ' + describe(at) + ': close what covers it, or act on that')
const target = at && el.contains(at) ? at : el
const o = { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, view: window, button: 0 }
target.dispatchEvent(new PointerEvent('pointerover', o))
target.dispatchEvent(new MouseEvent('mouseover', o))
target.dispatchEvent(new PointerEvent('pointerdown', { ...o, buttons: 1, pointerType: 'mouse', isPrimary: true }))
target.dispatchEvent(new MouseEvent('mousedown', { ...o, buttons: 1 }))
el.focus?.({ preventScroll: true })
target.dispatchEvent(new PointerEvent('pointerup', { ...o, pointerType: 'mouse', isPrimary: true }))
target.dispatchEvent(new MouseEvent('mouseup', o))
target.click()
return JSON.stringify(describe(el))
`

/** Types `text` into `ref`, in place of what it holds unless `append`, as an edit the page hears (`input`). */
export const TYPE = `${REFS}
const el = find(ref)
el.scrollIntoView({ block: 'center' })
el.focus()
if (document.activeElement !== el && !el.contains(document.activeElement)) throw new Error(ref + ' takes no typing: ' + describe(el))
if (!append) {
  if (typeof el.select === 'function') el.select()
  else document.execCommand('selectAll')
}
const typed = text === '' ? document.execCommand('delete') : document.execCommand('insertText', false, text)
if (!typed) {
  // A field the editing commands don't reach: its value set as the page's own setter would, then told.
  const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype
  Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, append ? el.value + text : text)
  el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }))
}
el.dispatchEvent(new Event('change', { bubbles: true }))
return JSON.stringify(describe(el))
`

/** Presses `key` (Enter, Tab, Escape, Backspace, ArrowDown, a character…) where the focus is, doing its default by hand. */
export const PRESS = `${REFS}
const el = document.activeElement ?? document.body
const CODES = { Enter: 'Enter', Tab: 'Tab', Escape: 'Escape', Backspace: 'Backspace', ' ': 'Space', ArrowUp: 'ArrowUp', ArrowDown: 'ArrowDown', ArrowLeft: 'ArrowLeft', ArrowRight: 'ArrowRight' }
const init = { key, code: CODES[key] ?? (key.length === 1 ? 'Key' + key.toUpperCase() : key), bubbles: true, cancelable: true, composed: true, shiftKey: shift }
const go = el.dispatchEvent(new KeyboardEvent('keydown', init))
if (key.length === 1) el.dispatchEvent(new KeyboardEvent('keypress', init))
if (go) {
  if (key === 'Enter' && el.form && el.tagName === 'INPUT') el.form.requestSubmit()
  else if ((key === 'Enter' || key === ' ') && (el.tagName === 'BUTTON' || el.tagName === 'A' || el.getAttribute('role') === 'button')) el.click()
  else if (key === 'Tab') {
    const all = [...document.querySelectorAll('a[href],button,input:not([type=hidden]),textarea,select,[tabindex]:not([tabindex="-1"]),[contenteditable=true]')].filter((e) => !e.disabled && e.checkVisibility())
    const next = all[(all.indexOf(el) + (shift ? -1 : 1) + all.length) % all.length]
    next?.focus()
  } else if (key === 'Backspace' && (el.isContentEditable || 'value' in el)) document.execCommand('delete')
  else if (key.length === 1 && (el.isContentEditable || 'value' in el)) document.execCommand('insertText', false, key)
}
el.dispatchEvent(new KeyboardEvent('keyup', init))
return JSON.stringify(describe(document.activeElement ?? document.body))
`

/** Picks the option of select `ref` whose value or text is `option`. */
export const SELECT = `${REFS}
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
export const SCROLL = `${REFS}
if (ref) find(ref).scrollIntoView({ block: 'center' })
else scrollBy(0, pages * innerHeight * 0.85)
return JSON.stringify(Math.round(scrollY) + ' of ' + Math.max(0, document.documentElement.scrollHeight - innerHeight))
`

/** Whether the page's text holds `text` yet. */
export const HAS_TEXT = `return JSON.stringify(document.body ? document.body.innerText.includes(text) : false)`

/** A worker's own script: `js`, the body of an async function, its return value answered as JSON. */
export const evalBody = (js: string) => `const value = await (async () => {\n${js}\n})()\nreturn JSON.stringify(value === undefined ? null : value)`
