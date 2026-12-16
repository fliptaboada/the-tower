/**
 * The folders of the extensions the user added, watched (decision `extensions`): a save in one tells `changed`,
 * debounced, and the runner reads the folders again, an extension whose files changed restarting with its dependents.
 * The tower's imperative edge to those folders: the reconcile reads no file event, only the files as they are once
 * told. Dot files and `node_modules` aren't the extension's code (`filesIn` skips them too) and tell nothing.
 */
import { realpathSync } from 'node:fs'
import path from 'node:path'
import { subscribe, type Subscription } from '../subscribe.ts'

/** How long the folders stay quiet before their saves are read: an editor's save is several events. */
export const EXTENSION_WATCH_MS = 150

/** Whether `file`, a real path below the real folder `root`, is the extension's code: no part of it a dot file or `node_modules`. */
export const isCode = (root: string, file: string): boolean =>
  path
    .relative(root, file)
    .split(path.sep)
    .every((part) => part !== 'node_modules' && !part.startsWith('.'))

type Watched = { dir: string; subscription: Promise<Subscription | undefined> }

/**
 * Watches the folders it is `set` to, by extension id, and tells `changed` once their code changed. A watch that
 * stops (its folder removed) or can't start is said on stderr and opened again at the next `set`.
 */
export const watchFolders = (changed: () => void) => {
  const watched = new Map<string, Watched>()
  let timer: NodeJS.Timeout | undefined

  const touched = () => {
    clearTimeout(timer)
    timer = setTimeout(() => {
      timer = undefined
      changed()
    }, EXTENSION_WATCH_MS)
  }

  /** A watch of `dir`, by its real path: the events name real paths. */
  const open = (id: string, dir: string): Watched => {
    const entry: Watched = {
      dir,
      subscription: Promise.resolve()
        .then(() => realpathSync(dir))
        .then((real) =>
          subscribe(
            real,
            [path.join(real, 'node_modules')],
            (paths) => void ((paths === null || paths.some((file) => isCode(real, file))) && touched()),
            (err) => {
              console.error(`extension ${id}: its folder's watch stopped: ${err.message}`)
              if (watched.get(id) === entry) watched.delete(id)
            },
          ),
        )
        .catch((err: Error) => {
          console.error(`extension ${id}: its folder ${dir} can't be watched: ${err.message}`)
          if (watched.get(id) === entry) watched.delete(id)
          return undefined
        }),
    }
    return entry
  }

  const closing = (entry: Watched) => entry.subscription.then((s) => s?.close())

  return {
    /** Watches exactly `folders`, each an extension's folder by its id: one no longer named, or moved, is let go. */
    set: (folders: Map<string, string>) => {
      for (const [id, entry] of watched) {
        if (folders.get(id) === entry.dir) continue
        watched.delete(id)
        void closing(entry)
      }
      for (const [id, dir] of folders) if (!watched.has(id)) watched.set(id, open(id, dir))
    },
    close: async () => {
      clearTimeout(timer)
      timer = undefined
      await Promise.all([...watched.values()].map(closing))
      watched.clear()
    },
  }
}
