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
  /** The Tower page's theme as this screen has it, for the settings' picker: nil until the page has drawn one. */
  private(set) var themeChoice: ThemeChoice?
  /** The board's latest `pageThemes`, and whether the page has defined what draws them. */
  @ObservationIgnored private var themes: String?
  @ObservationIgnored private var drawsThemes = false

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
      if let change = message.body as? [String: Bool], change["themes"] == true {
        store?.readyForThemes()
      } else if let change = message.body as? [String: Any], let choice = change["themeChoice"] as? [String: Any] {
        store?.themeChoice = ThemeChoice(choice)
      } else if let change = message.body as? [String: Any], let theme = change["theme"] as? [String: Any] {
        ThemePalette.shared.take(theme)
      } else if let change = message.body as? [String: Any], let prefs = change["prefs"] as? [String: Any] {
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
    drawsThemes = false
    page.loadHTMLString("""
      <!doctype html><html data-tower-themes-of="page"><meta charset="utf-8">
      <script src="/tower.js"></script>
      <script type="module">
        const post = value => webkit.messageHandlers.preferences.postMessage(value)
        try {
          // tower.js keeps the record in this origin's storage, as each renderer here does, and
          // hears their changes through the storage event.
          post({ prefs: tower.prefs.get() })
          tower.prefs.on(prefs => post({ prefs }))
          window.setPrefs = patch => tower.prefs.set(patch)
          // The Tower page's drawn theme, its colours as its pages compute them in each scheme: the screen's choice
          // (tower.theme's key for the page, this page being themed as the page) while an extension offers it, else
          // the config's. With none picked, the page's Default: the design's own tokens and the config's tweak sheets.
          const { computedColors } = await import('/lib/viewer.js')
          const screenKey = 'theme:page'
          let themes, screen, drawing = 0
          const heardScreen = kept => { screen = kept && typeof kept === 'object' && 'theme' in kept ? kept.theme : undefined }
          heardScreen(await tower.store.get(screenKey))
          window.useTheme = pick => tower.theme.use(pick)
          window.followTheme = () => tower.theme.follow()
          window.makeTheme = async pick => { await tower.theme.pick(pick); tower.theme.follow() }
          const drawTheme = async () => {
            if (!themes) return
            const turn = ++drawing
            const offers = screen === null || (screen !== undefined && themes.offered.some(t => t.id === screen))
            const drawn = offers ? screen : themes.picked
            // What the settings' theme picker shows: whether the screen follows the tower's, the screen's choice, the
            // tower's and the one drawn, among the page's choices; null is Default.
            post({ themeChoice: { following: !offers, screen: offers ? screen : null, tower: themes.picked, drawn, offered: themes.offered } })
            const frame = document.createElement('iframe')
            frame.style.cssText = 'position: absolute; width: 0; height: 0; border: 0; visibility: hidden'
            const loaded = new Promise(done => frame.addEventListener('load', done, { once: true }))
            frame.srcdoc = '<!doctype html><link rel="stylesheet" href="/design.css">'
              + '<link rel="stylesheet" href="' + tower.theme.sheet(drawn) + '"><body>'
            document.body.append(frame)
            await loaded
            const root = frame.contentDocument.documentElement
            const contrast = tower.prefs.get().contrast
            if (contrast) root.dataset.contrast = contrast
            const read = scheme => (root.dataset.scheme = scheme, computedColors(frame.contentDocument.body))
            const theme = { id: drawn, light: read('light'), dark: read('dark') }
            frame.remove()
            if (turn === drawing) post({ theme })
          }
          window.followThemes = json => { themes = JSON.parse(json); return drawTheme() }
          tower.store.on(async changed => {
            if (changed !== screenKey) return
            heardScreen(await tower.store.get(screenKey))
            await drawTheme()
          })
          tower.prefs.on(() => drawTheme())
          post({ themes: true })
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
          const { keys: legacy = {} } = await tower.get('config')
          const { nativeKeys = {} } = page.settings
          const config = usableConfigLayout(page)
          const base = layoutOf(page.layout, config)
          const saved = async () => (await tower.store.get(native)) ?? {}
          const draw = async () => {
            const layout = layoutOf(page.layout, config, await saved())
            post(JSON.stringify({ nativeKeys, legacy, layout: {
              'card.row': layout['card.row'], 'card.head': layout['card.head'], 'card.panes': layout['card.panes']
            } }))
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

  /** The Tower page's themes as the board has them (`Board.pageThemes`): the store page draws the one the page does
   * and answers with its colours. */
  func followTheme(_ themes: String) async throws {
    self.themes = themes
    if drawsThemes { try await drawTheme(themes) }
  }

  private func drawTheme(_ themes: String) async throws {
    _ = try await page.callAsyncJavaScript("return await followThemes(themes)", arguments: ["themes": themes],
                                          in: nil, contentWorld: .page)
  }

  /** Draws `pick` (nil, Default) on this screen, as the Theme dialog's Use here: every page of this viewer's takes it. */
  func useTheme(_ pick: String?) async throws {
    _ = try await page.callAsyncJavaScript("useTheme(pick)", arguments: ["pick": pick ?? NSNull()], in: nil, contentWorld: .page)
  }

  /** Takes this screen back to the tower's theme. */
  func followTowerTheme() async throws {
    _ = try await page.callAsyncJavaScript("followTheme()", arguments: [:], in: nil, contentWorld: .page)
  }

  /** Makes `pick` (nil, Default) the tower's theme, the config's `renderers.page.theme`, and this screen follow it. */
  func makeTowerTheme(_ pick: String?) async throws {
    _ = try await page.callAsyncJavaScript("return await makeTheme(pick)", arguments: ["pick": pick ?? NSNull()],
                                          in: nil, contentWorld: .page)
  }

  /** The page can draw themes now, after it loads or loads again: the latest themes go to it. */
  fileprivate func readyForThemes() {
    drawsThemes = true
    guard let themes else { return }
    Task { do { try await drawTheme(themes) } catch { failed() } }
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
