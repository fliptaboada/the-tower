/** The library's `/lib/keys.js`: the keymap: commands, chords and their labels. */
export {
  addedCommandOf,
  /** @provisional */ addedKeys,
  /** @provisional */ chordProblem,
  chordLabel,
  commandOf,
  COMMANDS,
  DEFAULT_KEYS,
  /** @provisional */ frameCommandOf,
  /** @provisional */ isAddedId,
  keymapSheetHtml,
  keysHint,
  keyshortcuts,
  keysLabel,
  MOVE_COMMAND,
  /** @provisional */ PANES,
  /** @provisional */ paneSheetHtml,
  panesOf,
  typedInto,
} from '../shared/keymap.ts'
export type {
  /** @provisional */ BoardPane,
  /** @provisional */ Focus,
  /** @provisional */ KeyPress,
  Keys,
} from '../shared/keymap.ts'
export {
  /** @provisional */ APP_GROUP,
  /** @provisional */ isAppCommand,
} from '../shared/app-keys.ts'
