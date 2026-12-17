import { addedCommandOf, addedKeys, COMMANDS, chordProblem, type Focus, type KeyPress, type Keys } from '/lib/keys.js'

/** Commands owned by this window. Their chords never reserve a key on the server. */
const nativeDefaults: Record<string, string> = {
  dock: 'Meta+Shift+D', workers: 'Ctrl+0',
  ...Object.fromEntries(Array.from({ length: 9 }, (_, i) => [`dock-${i + 1}`, `Ctrl+${i + 1}`])),
  'next-tab': 'Ctrl+Tab', 'prev-tab': 'Ctrl+Shift+Tab', 'new-tab': 'Meta+T',
  address: 'Meta+L', reload: 'Meta+R', close: 'Meta+W', back: 'Meta+BracketLeft', forward: 'Meta+BracketRight',
  split: 'Meta+Backslash', 'quick-open': 'Meta+P', 'new-window': 'Meta+Shift+O',
  'latest-shown': 'Ctrl+Shift+5', files: 'Ctrl+Shift+6',
  'text-larger': 'Meta+Equal', 'text-smaller': 'Meta+Minus', 'text-actual': 'Meta+0',
}

const ids = Object.keys(nativeDefaults)
const commands = ids.map(id => ({ id, cap: 'native', path: id, chords: [] }))

/** Use the keymap's parser for the window's overrides, including the canonical spelling menus consume. */
export function nativeKeys(settings: unknown, legacy: Record<string, string | string[] | null>): Keys {
  const path = 'renderers.page.settings.nativeKeys'
  if (!settings || typeof settings !== 'object' || Array.isArray(settings)) throw new Error(`${path} takes an object of command ids`)
  for (const [id, value] of Object.entries(settings)) {
    if (!Object.hasOwn(nativeDefaults, id)) throw new Error(`${path} has no command "${id}"`)
    for (const chord of Array.isArray(value) ? value : value === null ? [] : [value]) {
      const problem = chordProblem(chord)
      if (problem) throw new Error(`${path}.${id}: ${problem}`)
    }
  }
  const written = Object.fromEntries(ids.map(id => [id, Object.hasOwn(legacy, id) ? legacy[id] : nativeDefaults[id]]))
  const { keys } = addedKeys(commands, { ...written, ...settings }, {}, [])
  const used = new Map<string, string>()
  for (const [id, chords] of Object.entries(keys)) {
    for (const chord of chords) {
      const other = used.get(chord)
      if (other && other !== id) throw new Error(`${path}: ${chord} is bound to both ${other} and ${id}. Rebind one or set it to null.`)
      used.set(chord, id)
    }
  }
  return keys
}

/**
 * A shared binding wins in the window too. Remove the shadowed shortcut from menus and hints.
 * Extensions keep their bindings on the board and take the chord in native when the window releases it.
 */
export function windowKeys(shared: Keys, local: Keys): Keys {
  const taken = new Set(COMMANDS.flatMap(c => shared[c.id]))
  return { ...shared, ...Object.fromEntries(ids.map(id => [id, local[id].filter(chord => !taken.has(chord))])) }
}

/** A private map for the global chord matcher. Keep it separate from actual extension ids. */
export function nativeReader(keys: Keys) {
  const local = Object.fromEntries(ids.filter(id => keys[id]?.length).map(id => ['native/' + id, keys[id]]))
  return (event: KeyPress, focus: Focus) => addedCommandOf(local, event, focus)?.slice('native/'.length)
}
