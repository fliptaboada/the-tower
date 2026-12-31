// The window: one WKWebView on the tower's address, with what a browser gives a page and a WKWebView doesn't (dialogs,
// links that leave the tower opening in the default browser) and the Mac's menus. Closing the window hides it, so the
// page keeps its connection and its state until the app quits; quitting leaves the tower running.

import AppKit
import WebKit

/** A web view that leaves the app's own ⌘ keys to the menu, and every other key to the page (a terminal's keymap). */
final class TowerWebView: WKWebView {
  static let appKeys: Set<String> = ["q", "w", "h", "m"]

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
    if mods == .command, let key = event.charactersIgnoringModifiers, TowerWebView.appKeys.contains(key),
      NSApp.mainMenu?.performKeyEquivalent(with: event) == true
    {
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

/**
 The window. While the find field has focus, the page's scripts and WebKit can't take it: a match or a Shift would
 otherwise hand it to the page as the user types. A click into the page hands the page focus, as WebKit asks for it only
 once the page has handled the click, after the mouse-down has passed; ⌘F gives it back to the field.
 */
final class TowerWindow: NSWindow {
  static let clicks: Set<NSEvent.EventType> = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
  weak var page: NSView?
  weak var findField: NSTextField?

  var findHasFocus: Bool {
    guard let findField else { return false }
    return !findField.isHiddenOrHasHiddenAncestor && findField.currentEditor() != nil
  }

  override func sendEvent(_ event: NSEvent) {
    if TowerWindow.clicks.contains(event.type), findHasFocus, let page, page.bounds.contains(page.convert(event.locationInWindow, from: nil)) {
      super.makeFirstResponder(page)
    }
    super.sendEvent(event)
  }

  @discardableResult
  override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
    if findHasFocus, let page, (responder as? NSView)?.isDescendant(of: page) == true { return false }
    return super.makeFirstResponder(responder)
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandlerWithReply {
  let tower = Tower.bundled
  var window: TowerWindow!
  var web: TowerWebView!
  var findBar: FindBar!
  /** The tower's address once it is up: the origin whose pages stay in the window. */
  var home: URL?
  var titleWatch: NSKeyValueObservation?
  var attention: Attention!
  /** Whether `start` is waiting for the tower to answer. */
  var waiting = false
  let renderersMenu = NSMenu(title: "Renderer")
  /** Windows the page opened with no address yet (`createWebViewWith`), held until they are given one. */
  var blanks = Set<WKWebView>()
  var replacements: [WKDownload: (staged: URL, destination: URL)] = [:]
  /** The browser's tabs (spike), and the socket the tower drives them through. */
  let browser = Browser()
  var browserSocket: BrowserSocket?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.mainMenu = mainMenu()
    let config = WKWebViewConfiguration()
    config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "towerBrowser")
    config.mediaTypesRequiringUserActionForPlayback = []
    config.preferences.isElementFullscreenEnabled = true
    // Hidden (⌘W) the page keeps hearing the board, as a background tab does, and rings.
    config.preferences.inactiveSchedulingPolicy = .throttle
    web = TowerWebView(frame: .zero, configuration: config)
    web.isInspectable = true
    web.navigationDelegate = self
    web.uiDelegate = self
    window = TowerWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Tower"
    window.tabbingMode = .disallowed
    // Under pointer lock a window that doesn't accept mouse-moved events hands the page the mouse's travel only while a
    // button is held: Tower 3D's mouse-look turns only on a drag.
    window.acceptsMouseMovedEvents = true
    findBar = FindBar(web: web, close: { [weak self] in self?.hideFind() })
    findBar.isHidden = true
    let content = NSStackView(views: [findBar, web])
    content.orientation = .vertical
    content.alignment = .width
    content.spacing = 0
    window.contentView = content
    window.page = web
    window.findField = findBar.field
    window.delegate = self
    window.center()
    window.setFrameAutosaveName("Tower")
    titleWatch = web.observe(\.title) { [weak self] web, _ in
      if let title = web.title, !title.isEmpty { self?.window.title = title }
    }
    window.makeKeyAndOrderFront(nil)
    attention = Attention(open: { [weak self] id in self?.openSession(id) }, watching: { [weak self] id in self?.isWatching(id) ?? false })
    NSApp.activate()
    startBrowserHost()
    startBrowserSocket()
    start()
  }

  /** `browser.sock` in the system root: the config's folder, as for the daemons' sockets. */
  func startBrowserSocket() {
    let socket = BrowserSocket(path: (tower.config as NSString).deletingLastPathComponent + "/browser.sock", browser: browser)
    do {
      try socket.start()
      browserSocket = socket
    } catch {
      NSLog("Tower: the browser socket at \(socket.path) didn't start: \(error)")
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    browserSocket?.stop()
  }

  /** The web view the View menu acts on: the browser tab in front, else the tower's page. */
  var currentWeb: WKWebView { browser.current?.web ?? web }

  @objc func newTab() { browser.open(nil) }

  /** ⌘L: the address field of the tab the focus is in, which the page draws; a new tab when it is in none. */
  @objc func openLocation() {
    guard let tab = browser.current else {
      browser.open(nil)
      return
    }
    window.makeFirstResponder(web)
    tellPage(["address": tab.id])
  }

  /** ⌘2: the tab in view, else the newest, else a new one. */
  @objc func showBrowser() {
    if let id = browser.list.last(where: { $0.claim == nil })?.id { _ = browser.focus(id) } else { browser.open(nil) }
  }

  /**
   * The browser's side of the renderer in the window: told of every change to the tabs, as a `tower-browser` event on the
   * page whose detail is `{ tabs, show?, address? }`; `show`, a tab to bring into view, also brings the window to front;
   * `address`, a tab whose address field to focus (⌘L).
   */
  func startBrowserHost() {
    browser.host = web
    browser.onChange = { [weak self] show in
      guard let self else { return }
      if show != nil { self.showTower() }
      self.tellPage(show.map { ["show": $0] } ?? [:])
    }
  }

  func tellPage(_ extra: [String: Any]) {
    let detail = extra.merging(["tabs": browser.list.map(\.json)]) { a, _ in a }
    guard let json = try? JSONSerialization.data(withJSONObject: detail), let text = String(data: json, encoding: .utf8) else { return }
    // To the page and every frame in it at its origin, down through frames in frames: a renderer the dock frames listens
    // as the page does. A frame at another origin (a shelf page) can't be reached, and is passed over.
    web.evaluateJavaScript("""
      (function tell(w) {
        w.dispatchEvent(new w.CustomEvent('tower-browser', { detail: \(text) }))
        for (let i = 0; i < w.frames.length; i++) {
          const f = w.frames[i]
          let same = false
          try { same = f.location.origin === location.origin } catch {}
          if (same) tell(f)
        }
      })(window)
      """)
  }

  /**
   * What the renderer asks of the browser (`webkit.messageHandlers.towerBrowser`), from the tower's own page only:
   * `{t:'ready'}` once it listens; `{t:'place', id, rect:{x,y,width,height}}` lays tab `id` over its box, in CSS px;
   * `{t:'hide', id}` takes it off; `{t:'open', url?}` and `{t:'close', id}`; `{t:'outside', url}` opens an http(s)
   * address in the default browser, outside the app (a ⌘-clicked link); `{t:'claim', key, url}` answers
   * the tab held for `key` as `tabs` lists it, opened on `url` the first time (a worker's showing); `{t:'tabs'}` answers the tabs;
   * `{t:'go', id, action}` (back, forward, reload, stop) and `{t:'navigate', id, text}` are a toolbar's the page
   * draws; `{t:'pictures', ids}` answers each
   * tab's picture as a data URL, and `{t:'cover'|'uncover', ids}` hides those tabs while the page draws their pictures
   * under a menu of its own, or shows them again. `postMessage` answers a promise.
   */
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
    let origin = message.frameInfo.securityOrigin
    // Any frame of the window at the tower's origin: the page, or a renderer a renderer frames (the dock's). A shelf
    // page runs at an opaque origin, and a popup in a web view of its own.
    guard message.webView === web, let home,
      origin.protocol == home.scheme, origin.host == home.host, origin.port == (home.port ?? 0)
    else { return replyHandler(nil, "towerBrowser answers only the tower's own pages") }
    guard let body = message.body as? [String: Any], let t = body["t"] as? String else { return replyHandler(nil, "send an object with `t`") }
    let id = body["id"] as? String
    switch t {
    case "ready":
      // Several pages may listen at once (a renderer framed in the dock): each is told the tabs, and none takes the
      // others' off. A page going away takes its own off (`pagehide`), and the window's page is replaced whole (didCommit).
      browser.onChange?(nil)
    case "place":
      guard let id, let r = body["rect"] as? [String: Double] else { return replyHandler(nil, "place needs id and rect") }
      browser.place(id, rect: NSRect(x: r["x"] ?? 0, y: r["y"] ?? 0, width: r["width"] ?? 0, height: r["height"] ?? 0), zoom: web.pageZoom)
    case "hide":
      if let id { browser.hide(id) }
    case "open":
      browser.open((body["url"] as? String).flatMap(BrowserTab.destination))
    case "close":
      if let id { _ = browser.close(id) }
    case "outside":
      guard let text = body["url"] as? String, let url = URL(string: text), ["http", "https"].contains(url.scheme ?? "") else {
        return replyHandler(nil, "outside needs an http(s) url")
      }
      NSWorkspace.shared.open(url)
    case "tabs":
      return replyHandler(browser.list.map(\.json), nil)
    case "go":
      guard let id, let tab = browser.tabs[id], let action = body["action"] as? String else { return replyHandler(nil, "go needs id and action") }
      tab.go(action)
    case "navigate":
      guard let id, let tab = browser.tabs[id], let text = body["text"] as? String else { return replyHandler(nil, "navigate needs id and text") }
      tab.navigate(text)
    case "pictures":
      return browser.pictures(body["ids"] as? [String] ?? []) { replyHandler($0, nil) }
    case "cover", "uncover":
      browser.cover(body["ids"] as? [String] ?? [], t == "cover")
    case "claim":
      guard let key = body["key"] as? String, let text = body["url"] as? String, let url = URL(string: text), ["http", "https"].contains(url.scheme ?? "") else {
        return replyHandler(nil, "claim needs key and an http(s) url")
      }
      return replyHandler(browser.info(browser.claim(key, url: url)).json, nil)
    default:
      return replyHandler(nil, "no request \(t)")
    }
    replyHandler(nil, nil)
  }

  /** Opens the tower's default renderer once the tower answers, saying meanwhile how to start it; asks every 2 seconds. */
  func start() {
    guard !waiting else { return }
    waiting = true
    waitForTower(said: false)
  }

  private func waitForTower(said: Bool) {
    let url: URL
    do { url = try tower.url() } catch {
      waiting = false
      return showStatus("Tower can't read its config", detail: "\(tower.config)\n\n\(error.localizedDescription)\n\n⌘R reads it again.")
    }
    ask(url) { up in
      if up {
        self.waiting = false
        return self.open(url)
      }
      if !said {
        self.showStatus("Waiting for the tower", detail: "Nothing answers at \(url.absoluteString). Start it from a terminal, and this window opens it:\n\n  \(self.tower.upCommand)")
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.waitForTower(said: true) }
    }
  }

  private func open(_ url: URL) {
    home = url
    web.load(URLRequest(url: url))
    loadRenderers()
    attention.start(home: url)
  }

  /** A page of the app's own: a title and the detail as preformatted text. */
  func showStatus(_ title: String, detail: String) {
    let escape = { (s: String) in s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
    web.loadHTMLString("""
      <!doctype html><meta charset="utf-8"><title>Tower</title>
      <style>
        :root { color-scheme: light dark; --bg: #f6f5f2; --fg: #22201c; --dim: #6b665e; --link: #2f5fb3 }
        @media (prefers-color-scheme: dark) { :root { --bg: #1b1a18; --fg: #ecebe7; --dim: #a29d94; --link: #8fb2ee } }
        body { background: var(--bg); color: var(--fg); font: 15px -apple-system, system-ui, sans-serif; margin: 0; padding: 48px 56px }
        h1 { font-size: 20px; font-weight: 600; margin: 0 0 12px }
        pre { color: var(--dim); font: 12px ui-monospace, Menlo, monospace; white-space: pre-wrap }
        a { color: var(--link) }
      </style>
      <h1>\(escape(title))</h1>
      <pre>\(escape(detail))</pre>
      """, baseURL: nil)
  }

  /** The View menu's renderers: each one the tower declares and has built (`GET /renderers`). */
  func loadRenderers() {
    guard let home else { return }
    URLSession.shared.dataTask(with: home.appendingPathComponent("renderers")) { data, _, _ in
      guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = json["renderers"] as? [[String: Any]] else { return }
      let names = list.filter { $0["available"] as? Bool == true }.compactMap { $0["name"] as? String }
      DispatchQueue.main.async {
        self.renderersMenu.removeAllItems()
        self.renderersMenu.addItem(withTitle: "Default", action: #selector(self.openDefault), keyEquivalent: "")
        self.renderersMenu.addItem(.separator())
        for name in names {
          let item = self.renderersMenu.addItem(withTitle: name, action: #selector(self.openRenderer(_:)), keyEquivalent: "")
          item.representedObject = name
        }
      }
    }.resume()
  }

  @objc func openDefault() {
    if let home { web.load(URLRequest(url: home)) }
  }

  @objc func openRenderer(_ item: NSMenuItem) {
    if let home, let name = item.representedObject as? String { web.load(URLRequest(url: home.appendingPathComponent("r/\(name)/"))) }
  }

  @objc func reloadPage() {
    if let tab = browser.current { tab.web.reload(); return }
    if home == nil { start() } else { web.reload() }
  }

  @objc func zoomIn() { currentWeb.pageZoom = min(currentWeb.pageZoom + 0.1, 3) }
  @objc func zoomOut() { currentWeb.pageZoom = max(currentWeb.pageZoom - 0.1, 0.5) }
  @objc func actualSize() { currentWeb.pageZoom = 1 }

  @objc func showInspector() {
    // The inspector has no public opener; the context menu's Inspect Element is the other way in.
    let inspector = web.perform(NSSelectorFromString("_inspector"))?.takeUnretainedValue() as? NSObject
    inspector?.perform(NSSelectorFromString("show"))
  }

  @objc func showFind() {
    findBar.isHidden = false
    window.makeFirstResponder(findBar.field)
    findBar.field.selectText(nil)
  }

  @objc func findNext() { findAgain(backwards: false) }
  @objc func findPrevious() { findAgain(backwards: true) }

  /** ⌘G and ⇧⌘G: the bar's search again, or the bar when nothing is searched yet. */
  func findAgain(backwards: Bool) {
    if findBar.isHidden || findBar.field.stringValue.isEmpty { return showFind() }
    findBar.find(backwards: backwards)
  }

  func hideFind() {
    findBar.isHidden = true
    window.makeFirstResponder(web)
  }

  @objc func showTower() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  /**
   * A worker's session in the window, in the renderer `/` opens at `#<id>`, the worker's short form (the tower page's;
   * a renderer framing others hands it on). `/` redirects to `/r/<name>/`, so the window shows the default renderer at
   * that path: there the hash changes in place, which the renderer follows with no reload; anywhere else the default
   * renderer opens at the hash.
   */
  func openSession(_ id: String) {
    showTower()
    guard let home else { return }
    defaultRenderer(home) { name in
      // The path as written: `URL.path` drops its trailing slash.
      if let name, let url = self.web.url, self.isTower(url), URLComponents(url: url, resolvingAgainstBaseURL: false)?.path == "/r/\(name)/" {
        self.web.evaluateJavaScript("location.hash = \(String(reflecting: id))")
      } else {
        self.web.load(URLRequest(url: URL(string: "#\(id)", relativeTo: home)!))
      }
    }
  }

  /** Whether the user is looking at the worker's session: the app in front, its window key, at `/#<id>`. */
  func isWatching(_ id: String) -> Bool {
    NSApp.isActive && window.isKeyWindow && web.url?.fragment == id
  }

  // MARK: Window

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    sender.orderOut(nil)
    return false
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if !hasVisibleWindows { showTower() }
    return true
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  // MARK: Navigation

  /** Whether a URL is the tower's own: the same scheme, host and port as its address. */
  func isTower(_ url: URL) -> Bool {
    guard let home else { return false }
    return url.scheme == home.scheme && url.host == home.host && url.port == home.port
  }

  /** Whether a page's origin is the tower's own. */
  func isTower(_ origin: WKSecurityOrigin) -> Bool {
    guard let home else { return false }
    return origin.protocol == home.scheme && origin.host == home.host && origin.port == home.port
  }

  /** The address of a window opened with none yet. */
  func isBlank(_ url: URL) -> Bool { url.absoluteString.isEmpty || url.absoluteString == "about:blank" }

  /** Opens a link that leaves the tower in the default browser, as a tab's `_blank` would. */
  func openOutside(_ url: URL) {
    if ["http", "https"].contains(url.scheme ?? "") { browser.open(url) } else if url.scheme == "mailto" { NSWorkspace.shared.open(url) }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let url = action.request.url else { return decisionHandler(.allow) }
    if blanks.contains(webView), !isBlank(url) {
      openOutside(url)
      blanks.remove(webView)
      return decisionHandler(.cancel)
    }
    // Frames inside the page (shelf pages, served at origins of their own) go where the page sends them.
    let mainFrame = action.targetFrame?.isMainFrame ?? true
    if mainFrame, ["http", "https"].contains(url.scheme ?? ""), !isTower(url) {
      openOutside(url)
      return decisionHandler(.cancel)
    }
    if action.shouldPerformDownload, url.scheme == "blob", webView === web, action.sourceFrame.isMainFrame,
      let source = action.sourceFrame.request.url, isTower(source)
    {
      return decisionHandler(.download)
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
    download.delegate = self
  }

  func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = suggestedFilename
    panel.beginSheetModal(for: window) { result in
      guard result == .OK, let destination = panel.url else { return completionHandler(nil) }
      guard FileManager.default.fileExists(atPath: destination.path) else { return completionHandler(destination) }
      // WebKit requires a new file. Keep a confirmed replacement intact until the download finishes.
      let staged = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).download")
      self.replacements[download] = (staged, destination)
      completionHandler(staged)
    }
  }

  func downloadDidFinish(_ download: WKDownload) {
    guard let save = replacements[download] else { return }
    do {
      _ = try FileManager.default.replaceItemAt(save.destination, withItemAt: save.staged)
      replacements.removeValue(forKey: download)
    } catch {
      failedDownload(download, error)
    }
  }

  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    failedDownload(download, error)
  }

  private func failedDownload(_ download: WKDownload, _ error: Error) {
    if let save = replacements.removeValue(forKey: download), FileManager.default.fileExists(atPath: save.staged.path) {
      do {
        try FileManager.default.removeItem(at: save.staged)
      } catch {
        NSApp.presentError(error)
      }
    }
    NSApp.presentError(error)
  }

  /**
   * A new window's address goes to the default browser. `window.open()` with none, given its address after (xterm's
   * links do this), gets a web view that never shows, until its first navigation that has one.
   */
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if let url = action.request.url, !isBlank(url) {
      // A ⌘-clicked link leaves the app for the default browser.
      if action.modifierFlags.contains(.command), ["http", "https"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) } else { openOutside(url) }
      return nil
    }
    let blank = WKWebView(frame: .zero, configuration: configuration)
    blank.navigationDelegate = self
    blanks.insert(blank)
    return blank
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    guard home != nil else { return }
    // A load replaced by a newer one (two clicks, ⌘R twice) fails as cancelled, or interrupted in WebKit's terms.
    let code = (error as NSError).code
    if ((error as NSError).domain == NSURLErrorDomain && code == NSURLErrorCancelled) || ((error as NSError).domain == "WebKitErrorDomain" && code == 102) { return }
    let failed = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL
    if let failed, !isTower(failed) { return }
    self.home = nil
    start()
  }

  /** A new page in the window has no box for a tab until it says where (`place`). */
  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    if webView === web { browser.unplace() }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    webView.reload()
  }

  // MARK: Dialogs

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    let alert = NSAlert()
    alert.messageText = message
    alert.beginSheetModal(for: window) { _ in completionHandler() }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    let alert = NSAlert()
    alert.messageText = message
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
    let alert = NSAlert()
    alert.messageText = prompt
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    field.stringValue = defaultText ?? ""
    alert.accessoryView = field
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
  }

  /** A file input's picker (Attach). Without this method WebKit shows none and the input reads as cancelled at once. */
  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    panel.canChooseDirectories = parameters.allowsDirectories
    panel.canChooseFiles = true
    panel.beginSheetModal(for: webView.window ?? window) { completionHandler($0 == .OK ? panel.urls : nil) }
  }

  /**
   * The microphone for the tower's own pages (dictation), asked by a frame at the tower's origin in the window; macOS
   * asks the user once, in the app's name, with the Info.plist's NSMicrophoneUsageDescription. The camera, and any
   * other origin (a shelf page, a link's page), are denied.
   */
  func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
    let granted = webView === web && type == .microphone && isTower(origin) && isTower(frame.securityOrigin)
    decisionHandler(granted ? .grant : .deny)
  }

  /**
   * Pointer lock (Tower 3D's mouse-look) for the window's page and its frames. WebKit denies it to a page unless the
   * UI delegate grants it through this private method, and words every denial as the window lacking focus.
   */
  @objc(_webViewDidRequestPointerLock:completionHandler:)
  func webViewDidRequestPointerLock(_ webView: WKWebView, completionHandler: @escaping (Bool) -> Void) {
    completionHandler(webView === web)
  }

  // MARK: Menus

  func mainMenu() -> NSMenu {
    let main = NSMenu()
    func submenu(_ title: String, _ items: [NSMenuItem]) {
      let menu = NSMenu(title: title)
      items.forEach(menu.addItem)
      main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    }
    func item(_ title: String, _ action: Selector?, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = mods
      return item
    }
    submenu("Tower", [
      item("About Tower", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
      .separator(),
      item("Hide Tower", #selector(NSApplication.hide(_:)), "h"),
      item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
      item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
      .separator(),
      item("Quit Tower", #selector(NSApplication.terminate(_:)), "q"),
    ])
    submenu("File", [
      item("New Tab", #selector(newTab), "t"),
      item("Open Location…", #selector(openLocation), "l"),
    ])
    submenu("Edit", [
      item("Undo", Selector(("undo:")), "z"),
      item("Redo", Selector(("redo:")), "z", [.command, .shift]),
      .separator(),
      item("Cut", #selector(NSText.cut(_:)), "x"),
      item("Copy", #selector(NSText.copy(_:)), "c"),
      item("Paste", #selector(NSText.paste(_:)), "v"),
      item("Select All", #selector(NSText.selectAll(_:)), "a"),
      .separator(),
      item("Find…", #selector(showFind), "f"),
      item("Find Next", #selector(findNext), "g"),
      item("Find Previous", #selector(findPrevious), "G"),
    ])
    let renderers = NSMenuItem(title: "Renderer", action: nil, keyEquivalent: "")
    renderers.submenu = renderersMenu
    submenu("View", [
      renderers,
      .separator(),
      item("Reload", #selector(reloadPage), "r"),
      item("Actual Size", #selector(actualSize), "0"),
      item("Zoom In", #selector(zoomIn), "+"),
      item("Zoom Out", #selector(zoomOut), "-"),
      .separator(),
      item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
      item("Web Inspector", #selector(showInspector), "i", [.command, .option]),
    ])
    submenu("Window", [
      item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
      item("Close", #selector(NSWindow.performClose(_:)), "w"),
      .separator(),
      item("Tower", #selector(showTower), "1"),
      item("Browser", #selector(showBrowser), "2"),
    ])
    return main
  }
}
