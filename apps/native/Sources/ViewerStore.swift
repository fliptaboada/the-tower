import Observation
import WebKit

/** One store reader for the windows at this origin. No second board subscription.
 * An embedded renderer and the native inbox can change the same viewer preference. */
@MainActor @Observable
final class ViewerStore: NSObject, WKNavigationDelegate {
  private static weak var shared: ViewerStore?
  private let home: URL
  private let page: WKWebView
  private(set) var dismissed: Set<String>?
  private(set) var layout: String?
  private(set) var problem: String?
  private(set) var reviewRevision = 0
  private(set) var splitDiff = false
  /** This viewer's appearance, `tower.prefs`, the record the Tower page and every renderer in these
   * windows keep too: nil until the page has read it. */
  private(set) var prefs: ViewerPrefs?
  /** How the brief draws prompts and answers for this viewer (`brief.markdown`): nil until read. */
  private(set) var briefMarkdown: String?

  static func at(_ home: URL) -> ViewerStore {
    if let shared, shared.home == home { return shared }
    let store = ViewerStore(home)
    shared = store
    return store
  }

  // WebKit retains its message handler. Keep the page's reference back to the store weak.
  private final class Listener: NSObject, WKScriptMessageHandler {
    weak var store: ViewerStore?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
      if let change = message.body as? [String: Any], let prefs = change["prefs"] as? [String: Any] {
        store?.prefs = ViewerPrefs(prefs)
      } else if let json = message.body as? String {
        store?.layout = json
      } else if let change = message.body as? [String: String] {
        if let layout = change["diff"] { store?.splitDiff = layout == "split" }
        if let brief = change["brief"] { store?.briefMarkdown = brief }
        if change["marks"] != nil { store?.reviewRevision += 1 }
      } else if let keys = message.body as? [String] {
        store?.dismissed = Set(keys)
        store?.problem = nil
      } else {
        store?.failed()
      }
    }
  }

  private init(_ home: URL) {
    self.home = home
    let config = WKWebViewConfiguration()
    config.preferences.inactiveSchedulingPolicy = .none
    let listener = Listener()
    config.userContentController.add(listener, name: "preferences")
    page = WKWebView(frame: .zero, configuration: config)
    super.init()
    listener.store = self
    page.navigationDelegate = self
    load()
  }

  func load() {
    problem = nil
    page.loadHTMLString("""
      <!doctype html><meta charset="utf-8">
      <script src="/tower.js"></script>
      <script type="module">
        const post = value => webkit.messageHandlers.preferences.postMessage(value)
        try {
          // tower.js keeps the record in this origin's storage, as each renderer here does, and
          // hears their changes through the storage event.
          post({ prefs: tower.prefs.get() })
          tower.prefs.on(prefs => post({ prefs }))
          window.setPrefs = patch => tower.prefs.set(patch)
          const { readViewer, VIEWER_KEYS } = await import('/lib/viewer.js')
          const readBrief = async () => post({ brief: (await readViewer(tower.store.get)).briefMarkdown })
          window.setBrief = value => tower.store.set(VIEWER_KEYS.briefMarkdown, value)
          tower.store.on(changed => changed === VIEWER_KEYS.briefMarkdown && readBrief())
          await readBrief()
          const { DISMISSED_KEY: key } = await import('/lib/viewer.js')
          const { dismissing } = await import('/lib/cards.js')
          const read = async () => (await tower.store.get(key)) ?? []
          const refresh = async () => post(await read())
          window.changeWait = async (item, hide, waiting, asks) => {
            const current = new Set(await read())
            const keyed = key => ({ key })
            const next = hide ? dismissing({ waiting: waiting.map(keyed), asks: asks.map(keyed) }, current, item)
                              : [...current].filter(k => k !== item)
            tower.store.set(key, next)
            return (await read()).includes(item) === hide
          }
          await refresh()
          const { layoutKey, layoutOf, usableConfigLayout } = await import('/lib/layout.js')
          const native = layoutKey('native')
          const page = (await tower.get('renderers')).renderers.find(r => r.name === 'page')
          const config = usableConfigLayout(page)
          const base = layoutOf(page.layout, config)
          const saved = async () => (await tower.store.get(native)) ?? {}
          const draw = async () => {
            const layout = layoutOf(page.layout, config, await saved())
            post(JSON.stringify({ 'card.row': layout['card.row'], 'card.head': layout['card.head'], 'card.panes': layout['card.panes'] }))
          }
          // Same union of pins as the page. Reading immediately before a write keeps changes made
          // by a second window. Unpinning a config pin belongs only to this viewer.
          window.pin = async (region, id, on) => {
            const stored = await saved()
            const { pinned = [], unpinned = [], ...rest } = stored[region] ?? {}
            const below = base[region]?.pinned ?? []
            const keep = pinned.filter(p => p !== id)
            const drop = unpinned.filter(p => p !== id && below.includes(p))
            if (on && !below.includes(id)) keep.push(id)
            if (!on && below.includes(id)) drop.push(id)
            tower.store.set(native, { ...stored, [region]: { ...rest, pinned: keep, unpinned: drop } })
            const after = layoutOf(page.layout, config, await saved())
            return (after[region]?.pinned ?? []).includes(id) === on
          }
          const layoutKeyForDiff = 'changes.layout'
          const readLayout = async () => post({ diff: await tower.store.get(layoutKeyForDiff) ?? 'unified' })
          window.diffLayout = value => tower.store.set(layoutKeyForDiff, value)
          window.readMarks = async key => await tower.store.get(key) ?? {}
          window.toggleMark = async (key, dir, paths, file) => {
            const { marksToggled } = await import('/lib/changes.js')
            const marks = await readMarks(key)
            const updated = marksToggled({ [dir]: marks }, { dir, files: paths.map(path => ({ path })) }, file)
            tower.store.set(key, updated)
            return (await readMarks(key))[file.path] === updated[file.path]
          }
          post({ marks: 'ready' })
          await readLayout()
          tower.store.on(changed => {
            if (changed.startsWith('viewed:')) post({ marks: changed })
            if (changed === layoutKeyForDiff) readLayout()
            if (changed === key) refresh().catch(() => post(null))
            if (changed === native) draw().catch(() => post(null))
          })
          await draw()
        } catch { post(null) }
      </script>
      """, baseURL: home)
  }

  private func failed() {
    problem = "Couldn’t read your waits or extension pins. Check the connection to Tower and retry."
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed() }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed() }

  func set(_ wait: Board.Wait, dismissed: Bool, on board: Board) async throws {
    let saved = try await page.callAsyncJavaScript("return await changeWait(key, hide, waiting, asks)",
      arguments: ["key": wait.key, "hide": dismissed, "waiting": board.waiting.map(\.key), "asks": board.askKeys],
      in: nil, contentWorld: .page)
    guard saved as? Bool == true else { throw Problem("Couldn’t save the change to Waiting on you. Try again.") }
  }

  func marks(_ key: String) async throws -> [String: String] {
    let result = try await page.callAsyncJavaScript("return await readMarks(key)", arguments: ["key": key],
      in: nil, contentWorld: .page)
    guard let marks = result as? [String: String] else { throw Problem("Couldn’t read viewed files. Refresh Changes.") }
    return marks
  }

  func toggleMark(_ file: ChangesFile, in repo: ChangesRepository) async throws {
    let saved = try await page.callAsyncJavaScript("return await toggleMark(key, dir, paths, file)",
      arguments: ["key": repo.viewedKey, "dir": repo.dir, "paths": repo.files.map(\.path),
                  "file": ["path": file.path, "hash": file.hash]], in: nil, contentWorld: .page)
    guard saved as? Bool == true else { throw Problem("Couldn’t save this viewed mark. Try again.") }
  }

  func setDiffLayout(split: Bool) async throws {
    _ = try await page.callAsyncJavaScript("diffLayout(layout)", arguments: ["layout": split ? "split" : "unified"],
                                          in: nil, contentWorld: .page)
  }

  /** Changes some of this viewer's appearance for every page of theirs, as the Tower page's settings do. */
  func setPrefs(_ patch: [String: Any]) async throws {
    _ = try await page.callAsyncJavaScript("setPrefs(patch)", arguments: ["patch": patch], in: nil, contentWorld: .page)
  }

  /** How the brief draws prompts and answers, for every page of this viewer's. */
  func setBrief(_ value: String) async throws {
    _ = try await page.callAsyncJavaScript("setBrief(value)", arguments: ["value": value], in: nil, contentWorld: .page)
  }

  func pin(_ id: String, to region: String, on: Bool) async throws {
    let saved = try await page.callAsyncJavaScript("return await pin(region, id, on)",
      arguments: ["region": region, "id": id, "on": on], in: nil, contentWorld: .page)
    guard saved as? Bool == true else { throw Problem("Couldn’t save this pin. Try again.") }
  }
}

extension Workspace {
  var waiting: [Board.Wait] {
    let hidden = store?.dismissed ?? []
    return board?.waiting.filter { !hidden.contains($0.key) } ?? []
  }

  var inboxWorkers: [Worker] {
    guard let board else { return [] }
    let cards = Dictionary(uniqueKeysWithValues: board.workers.map { ($0.id, $0) })
    return waiting.sorted { $0.since < $1.since }.compactMap { cards[$0.id] }
  }

  func nextWait() {
    let waits = waiting
    guard !waits.isEmpty else { return }
    let current = waits.firstIndex { $0.id == pane?.workerID } ?? -1
    if let next = board?.worker(waits[(current + 1) % waits.count].id) { select(next) }
  }

  func setWait(_ wait: Board.Wait, dismissed: Bool) {
    guard let store, let board, board.waiting.contains(wait) else { return }
    Task {
      do { try await store.set(wait, dismissed: dismissed, on: board) }
      catch { issue = error.localizedDescription }
    }
  }
}
