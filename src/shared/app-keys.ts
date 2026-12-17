/** The former Mac app command group, retained for clients of the original keymap. */
export const APP_GROUP = 'Mac app'

/** Recognize ids from the original Mac app command group for clients reading older boards. */
export const isAppCommand = (id: string): boolean => /^dock-[1-9]$/.test(id) || [
  'dock', 'workers', 'next-tab', 'prev-tab', 'new-tab', 'address', 'reload', 'close', 'back', 'forward',
  'split', 'quick-open', 'new-window', 'latest-shown', 'files', 'text-larger', 'text-smaller', 'text-actual',
].includes(id)
