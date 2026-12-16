// The browser (spike): web pages in tabs of Tower.app's own, inside the tower's window. A tab is a web view that the
// renderer in the window places: it draws the tab strip and each tab's toolbar in the tower's look, keeps a box for the
// page, and says where the box is (`towerBrowser` messages, App.swift); the app lays the web view over it. Each web view is on
// a profile's persistent data store, so a login lasts across launches, and says it is Safari, as WebKit is, so sites
// that refuse an unknown embed let it in. Links that leave the tower open here, and the tower drives the tabs through
// `browser.sock` (BrowserSocket.swift).

import AppKit
import CryptoKit
import WebKit

/** A tab as the socket lists it. */
struct TabInfo {
  let id: String
  let url: String
  let title: String
  let loading: Bool
  let profile: String
  let canGoBack: Bool
  let canGoForward: Bool
  /** Why its last navigation failed, until the next starts. */
  let failure: String?
  /** The key a box of the renderer's holds it by, when one claimed it. */
  var claim: String?

  var json: [String: Any] {
    var json: [String: Any] = ["id": id, "url": url, "title": title, "loading": loading, "profile": profile, "canGoBack": canGoBack, "canGoForward": canGoForward]
    if let claim { json["claim"] = claim }
    if let failure { json["failure"] = failure }
    return json
  }
}

/** The user agent's tail Safari sends, with the installed Safari's version: WKWebView sends none, and some sign-ins refuse it then. */
let safariUserAgent: String = {
  let plist = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")
  let version = plist?["CFBundleShortVersionString"] as? String ?? "18.0"
  return "Version/\(version) Safari/605.1.15"
}()

/** A profile's data store: persistent, one per name, the same across launches (its id derived from the name). */
func dataStore(profile: String) -> WKWebsiteDataStore {
  var bytes = Array(Insecure.MD5.hash(data: Data("tower.browser.\(profile)".utf8)))
  bytes[6] = (bytes[6] & 0x0F) | 0x30
  bytes[8] = (bytes[8] & 0x3F) | 0x80
  let id = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
  return WKWebsiteDataStore(forIdentifier: id)
}

/**
 * One tab: its page, the view a renderer's box holds. Its toolbar is the renderer's to draw (`/lib/browser-tab.js`),
 * in the tower's look, driven by `go` and `navigate`.
 */
final class BrowserTab: NSObject {
  let id: String
  let profile: String
  let web: WKWebView
  var view: NSView { web }
  /** Called when its title, address, loading or history changes. */
  var onChange: (() -> Void)?
  /** The tab whose page opened this one as a new window, so a host can keep the two together. */
  private(set) var opener: String?
  private var watches: [NSKeyValueObservation] = []

  init(id: String, profile: String, configuration: WKWebViewConfiguration, browser: Browser, opener: String? = nil) {
    self.id = id
    self.profile = profile
    self.opener = opener
    // A tab no box holds (a worker's, read and driven through the socket) lays its page out at a window's size.
    web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: configuration)
    web.isInspectable = true
    web.allowsBackForwardNavigationGestures = true
    web.allowsMagnification = true
    super.init()
    web.navigationDelegate = browser
    web.uiDelegate = browser
    watches = [
      web.observe(\.title) { [weak self] _, _ in self?.onChange?() },
      web.observe(\.isLoading) { [weak self] _, _ in self?.onChange?() },
      web.observe(\.url) { [weak self] _, _ in self?.onChange?() },
      web.observe(\.canGoBack) { [weak self] _, _ in self?.onChange?() },
      web.observe(\.canGoForward) { [weak self] _, _ in self?.onChange?() },
    ]
  }

  /** Why its last navigation failed, until the next starts. */
  var failure: String?
  /** The address that last navigation failed on: a first load that fails leaves the page with none. */
  var failedURL: URL?
  /** What its pages said to the console and threw uncaught, oldest first, the latest `CONSOLE_KEPT`. */
  var console: [[String: Any]] = []
  static let CONSOLE_KEPT = 500

  /** Keeps a console entry, the latest `CONSOLE_KEPT` of them. */
  func tell(_ level: String, _ text: String, frame: String) {
    console.append(["level": level, "text": String(text.prefix(4000)), "frame": frame, "at": Int(Date().timeIntervalSince1970 * 1000)])
    if console.count > BrowserTab.CONSOLE_KEPT { console.removeFirst(console.count - BrowserTab.CONSOLE_KEPT) }
  }

  var info: TabInfo {
    TabInfo(id: id, url: web.url?.absoluteString ?? "", title: web.title ?? "", loading: web.isLoading, profile: profile, canGoBack: web.canGoBack, canGoForward: web.canGoForward, failure: failure)
  }

  /** Loads `url`: a file with read access to its folder, which WebKit asks for, anything else as a request. */
  func load(_ url: URL) {
    failure = nil
    failedURL = nil
    if url.isFileURL { web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) } else { web.load(URLRequest(url: url)) }
  }

  /** The toolbar's buttons: back, forward, reload, stop. */
  func go(_ action: String) {
    switch action {
    case "back": web.goBack()
    case "forward": web.goForward()
    case "reload": web.reload()
    case "stop": web.stopLoading()
    default: return
    }
  }

  /** The address field, sent: what `destination` makes of it. */
  func navigate(_ typed: String) {
    guard let url = BrowserTab.destination(typed) else { return }
    load(url)
    web.window?.makeFirstResponder(web)
  }

  /** What the address field holds, as a URL: a URL as typed, a bare host with https, anything else a search. */
  static func destination(_ typed: String) -> URL? {
    let text = typed.trimmingCharacters(in: .whitespaces)
    if text.isEmpty { return nil }
    if let url = URL(string: text), let scheme = url.scheme, ["http", "https", "file", "about"].contains(scheme) { return url }
    if !text.contains(" "), text.contains(".") || text.hasPrefix("localhost"), let url = URL(string: "https://\(text)") {
      return text.hasPrefix("localhost") ? URL(string: "http://\(text)") : url
    }
    var search = URLComponents(string: "https://duckduckgo.com/")!
    search.queryItems = [URLQueryItem(name: "q", value: text)]
    return search.url
  }

  /** Whether the user's focus is in it. */
  var hasFocus: Bool {
    guard let window = view.window, let responder = window.firstResponder as? NSView else { return false }
    return responder.isDescendant(of: view)
  }

  func shut() {
    watches = []
    web.stopLoading()
    view.removeFromSuperview()
  }
}

/** Every tab, by id, and what the pages in them ask of a browser: new windows, dialogs, files, downloads. */
final class Browser: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
  private(set) var tabs: [String: BrowserTab] = [:]
  private var next = 1
  /** The order tabs were opened in, for listing. */
  private var order: [String] = []
  /** Where each download in flight is being written. */
  private var downloads: [ObjectIdentifier: (file: URL, response: URLResponse)] = [:]
  /** The socket installs its hooks only in an app that runs it. */
  var onConfigure: ((Browser, WKWebViewConfiguration) -> Void)?
  /** A host can direct a ⌘-clicked web link to the system browser instead of a background tab. */
  var onCommandClick: ((URL) -> Void)?
  /** A host may offer an action on a completed download initiated by the user. */
  var onUserDownload: ((WKWebView, URLResponse, URL) -> Void)?

  func configuration(profile: String) -> WKWebViewConfiguration {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = dataStore(profile: profile)
    config.applicationNameForUserAgent = safariUserAgent
    config.preferences.isElementFullscreenEnabled = true
    config.preferences.javaScriptCanOpenWindowsAutomatically = true
    onConfigure?(self, config)
    return config
  }

  /** The levels the hook tells. */
  static let consoleLevels: Set<String> = ["log", "info", "warn", "error", "debug", "uncaught", "unhandled rejection"]

  /** Tells `towerConsole` of each console call and each error the page doesn't catch, as text. */
  static let consoleHook = """
  (() => {
    const told = window.webkit?.messageHandlers?.towerConsole
    if (!told) return
    // An error of any realm (a frame's, another world's): one `instanceof Error` passes over.
    const isError = (a) => a instanceof Error || (!!a && typeof a === 'object' && typeof a.message === 'string' && typeof a.stack === 'string')
    const text = (a) => {
      if (isError(a)) {
        // A frame with no script's URL is one eval ran; one with no place at all says nothing.
        const stack = (a.stack || '').split('\\n').map((l) => l.replace(/@:(\\d+)/, '@(eval):$1')).filter((l) => l && !/@$/.test(l))
        return [`${a.name || 'Error'}: ${a.message}`, ...stack].join('\\n')
      }
      if (typeof a === 'string') return a
      if (typeof Node !== 'undefined' && a instanceof Node) return `<${a.nodeName.toLowerCase()}>`
      // A value JSON can't write (a cycle, a BigInt) is said as String says it.
      try { return JSON.stringify(a) ?? String(a) } catch { return String(a) }
    }
    // A format string's directives filled as the console fills them (%c's style dropped), what is left after it.
    const said = (args) => {
      if (typeof args[0] !== 'string' || !args[0].includes('%')) return args.map(text).join(' ')
      const rest = args.slice(1)
      const head = args[0].replace(/%([sdifoOc%])/g, (whole, k) => {
        if (k === '%') return '%'
        if (!rest.length) return whole
        const a = rest.shift()
        if (k === 'c') return ''
        if (k === 'd' || k === 'i') return String(parseInt(a))
        if (k === 'f') return String(parseFloat(a))
        return text(a)
      })
      return [head, ...rest.map(text)].join(' ')
    }
    const tell = (level, args) => told.postMessage({ level, text: said(args).slice(0, 4000) })
    for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
      const own = console[level]
      console[level] = function (...args) { tell(level, args); return own.apply(this, args) }
    }
    // An error this world may not read (a script of another origin's, or another world's) WebKit tells as "Script error."
    // An Error carries its own stack; a bare message is placed by the event, when it says where.
    addEventListener('error', (e) => tell('uncaught', isError(e.error) ? [e.error]
      : e.message === 'Script error.' ? ['Script error. (its details are hidden: a script of another origin threw it, or one eval ran)']
      : [e.message, ...(e.filename ? [`at ${e.filename}:${e.lineno}`] : [])]))
    addEventListener('unhandledrejection', (e) => tell('unhandled rejection', [e.reason]))
  })()
  """

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    // The page posts here as freely as the hook does: an entry is made of a known level and the text alone, as strings,
    // so nothing a page sends can stop the socket writing it as JSON.
    guard let web = message.webView, let tab = tab(of: web), let body = message.body as? [String: Any],
      let level = body["level"] as? String, Browser.consoleLevels.contains(level), let text = body["text"] as? String
    else { return }
    // Every world hears every uncaught error and rejection, whoever's: the page's world tells them, once.
    if message.world != .page, level == "unhandled rejection" || level == "uncaught" { return }
    let frame = message.world != .page ? "eval" : message.frameInfo.isMainFrame ? "main" : message.frameInfo.request.url?.absoluteString ?? "a frame"
    tab.tell(level, text, frame: frame)
  }

  /** A page the tab's main frame moved to, between the entries of the page before and its own. */
  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    tab(of: webView)?.tell("navigated", webView.url?.absoluteString ?? "", frame: "main")
  }

  /**
   * Told when the tabs change, with a tab to bring into view when one asks to be (opened in front, focused): the app
   * hands both to the renderer in its window, which places it.
   */
  var onChange: ((_ show: String?) -> Void)?
  /** The view placed tabs are laid over: the tower's page. */
  weak var host: NSView?
  /** The tabs laid over a box of the renderer's: the dock's, a worker's tab. */
  private(set) var placed: Set<String> = []
  /** The tab a box of the renderer's holds for good, by the key it claimed it with (a showing's subject). */
  private var claimed: [String: String] = [:]

  /** A new tab, brought into view unless `background`. */
  @discardableResult
  func open(_ url: URL?, profile: String = "default", background: Bool = false, configuration: WKWebViewConfiguration? = nil, opener: String? = nil) -> BrowserTab {
    let id = "t\(next)"
    next += 1
    let tab = BrowserTab(id: id, profile: profile, configuration: configuration ?? self.configuration(profile: profile), browser: self, opener: opener)
    tab.onChange = { [weak self] in self?.onChange?(nil) }
    tabs[id] = tab
    order.append(id)
    if let url { tab.load(url) }
    onChange?(background ? nil : id)
    return tab
  }

  var list: [TabInfo] { order.compactMap { id in tabs[id].map { info($0) } } }

  /** A tab as listed: a claimed one says by what. */
  func info(_ tab: BrowserTab) -> TabInfo {
    var info = tab.info
    info.claim = claimed.first { $0.value == tab.id }?.key
    return info
  }

  func tab(of web: WKWebView) -> BrowserTab? { tabs.values.first { $0.web === web } }

  /** The tab the user's focus is in, if one is. */
  var current: BrowserTab? { placed.compactMap { tabs[$0] }.first { $0.hasFocus } }

  /** The tab held for `key`, opened on `url` the first time it is claimed (in no one's view until placed). */
  func claim(_ key: String, url: URL) -> BrowserTab {
    if let id = claimed[key], let tab = tabs[id] { return tab }
    let tab = open(url, background: true)
    claimed[key] = tab.id
    onChange?(nil)
    return tab
  }

  /**
   * Lays tab `id` over a box of the renderer's, `rect` in the page's CSS pixels, at the page's zoom.
   */
  func place(_ id: String, rect: NSRect, zoom: CGFloat) {
    guard let host, let tab = tabs[id] else { return }
    if !placed.contains(id) {
      host.addSubview(tab.view)
      placed.insert(id)
    }
    let frame = NSRect(x: rect.minX * zoom, y: rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
    tab.view.frame = host.isFlipped ? frame : NSRect(x: frame.minX, y: host.bounds.height - frame.maxY, width: frame.width, height: frame.height)
  }

  /** Takes tab `id` off the page: its box is gone or hidden. */
  func hide(_ id: String) {
    tabs[id]?.view.removeFromSuperview()
    tabs[id]?.view.isHidden = false
    placed.remove(id)
  }

  /** Takes every placed tab off the page: the page is gone. */
  func unplace() {
    placed.forEach { hide($0) }
  }

  /**
   * Pictures of tabs, as JPEG data URLs by id: what the page draws in their boxes while something of its own (a menu, a
   * dialog) is open over them, since a page draws nothing over a view laid on it.
   */
  func pictures(_ ids: [String], _ done: @escaping ([String: String]) -> Void) {
    var out: [String: String] = [:]
    let group = DispatchGroup()
    for id in ids {
      guard let tab = tabs[id], tab.view.superview != nil, tab.view.bounds.width > 0 else { continue }
      group.enter()
      tab.web.takeSnapshot(with: nil) { image, _ in
        defer { group.leave() }
        guard let tiff = image?.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return }
        out[id] = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
      }
    }
    group.notify(queue: .main) { done(out) }
  }

  /** Hides placed tabs while the page draws their pictures in their place, or shows them again. */
  func cover(_ ids: [String], _ on: Bool) {
    ids.forEach { id in if placed.contains(id) { tabs[id]?.view.isHidden = on } }
  }

  /** Asks the renderer to bring tab `id` into view. */
  func focus(_ id: String) -> Bool {
    guard tabs[id] != nil else { return false }
    onChange?(id)
    return true
  }

  func close(_ id: String) -> Bool {
    guard let tab = tabs.removeValue(forKey: id) else { return false }
    order.removeAll { $0 == id }
    placed.remove(id)
    claimed = claimed.filter { $0.value != id }
    tab.shut()
    onChange?(nil)
    return true
  }

  // MARK: Pages

  /** A link can target the current frame, an iframe, or a new window. Use WebKit’s
   * modifiers from the click, which may have ended before the delegate callback. */
  func handleCommandLink(_ action: WKNavigationAction) -> Bool {
    guard let onCommandClick, action.modifierFlags.contains(.command),
          action.navigationType == .linkActivated || action.targetFrame == nil,
          let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased()),
          url.host != nil else { return false }
    onCommandClick(url)
    return true
  }

  /** A page's new window is a new tab on the same configuration, which an OAuth popup needs to talk to its opener. */
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if handleCommandLink(action) { return nil }
    let opener = tab(of: webView)
    return open(nil, profile: opener?.profile ?? "default", configuration: configuration, opener: opener?.id).web
  }

  func webViewDidClose(_ webView: WKWebView) {
    if let id = tab(of: webView)?.id { _ = close(id) }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if handleCommandLink(action) { return decisionHandler(.cancel) }
    if let url = action.request.url, !["http", "https", "about", "blob", "data", "file"].contains(url.scheme ?? "") {
      decisionHandler(.cancel)
      return handOff(url, from: webView, clicked: action.navigationType == .linkActivated && action.targetFrame?.isMainFrame != false)
    }
    if action.shouldPerformDownload { return decisionHandler(.download) }
    // ⌘-click opens the link in a tab behind this one.
    if action.navigationType == .linkActivated, action.modifierFlags.contains(.command), let url = action.request.url {
      open(url, profile: tab(of: webView)?.profile ?? "default", background: true)
      return decisionHandler(.cancel)
    }
    decisionHandler(.allow)
  }

  /**
   * A URL another app handles. A page never opens one unasked: a clicked mailto: or tel: link goes straight to its app;
   * any other scheme, or one a page sends on its own, is asked of the user, naming the app, and dropped when none takes it.
   */
  func handOff(_ url: URL, from webView: WKWebView, clicked: Bool) {
    guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }
    if clicked, ["mailto", "tel"].contains(url.scheme ?? "") {
      NSWorkspace.shared.open(url)
      return
    }
    let alert = NSAlert()
    let name = FileManager.default.displayName(atPath: app.path)
    alert.messageText = "Open \(name)?"
    alert.informativeText = "\(webView.url?.host ?? "This page") wants to open \(url.scheme ?? "a"): link in \(name)."
    alert.addButton(withTitle: "Open \(name)")
    alert.addButton(withTitle: "Cancel")
    sheet(webView, alert) { if $0 == .alertFirstButtonReturn { NSWorkspace.shared.open(url) } }
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    decisionHandler(response.canShowMIMEType ? .allow : .download)
  }

  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

  /** A download goes to ~/Downloads under its suggested name, numbered when that is taken. */
  func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
    let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    let name = suggestedFilename as NSString
    var url = folder.appendingPathComponent(suggestedFilename)
    var n = 2
    while FileManager.default.fileExists(atPath: url.path) {
      url = folder.appendingPathComponent("\(name.deletingPathExtension) \(n)").appendingPathExtension(name.pathExtension)
      n += 1
    }
    downloads[ObjectIdentifier(download)] = (url, response)
    completionHandler(url)
  }

  /** A finished download is quarantined, as Safari's are, so Gatekeeper checks it before it first runs. */
  func downloadDidFinish(_ download: WKDownload) {
    guard let (url, response) = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
    let mark = String(format: "0081;%08x;Tower;", Int(Date().timeIntervalSince1970))
    _ = setxattr(url.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0)
    if #available(macOS 15.2, *), download.isUserInitiated, let web = download.webView {
      onUserDownload?(web, response, url)
    }
  }

  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    downloads[ObjectIdentifier(download)] = nil
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    tab(of: webView)?.failure = nil
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView, error) }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView, error) }

  /**
   * A navigation that failed, kept on its tab for whoever drove it: not one cancelled for the next (`NSURLErrorCancelled`)
   * or turned into a download (WebKit's 102, frame load interrupted).
   */
  private func failed(_ webView: WKWebView, _ error: Error) {
    let e = error as NSError
    if (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
    let failing = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL
    let url = failing?.absoluteString
    tab(of: webView)?.failure = url.map { "\($0): \(e.localizedDescription)" } ?? e.localizedDescription
    tab(of: webView)?.failedURL = failing
    tab(of: webView)?.onChange?()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

  // MARK: Dialogs

  private func sheet(_ webView: WKWebView, _ alert: NSAlert, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
    if let window = webView.window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    let alert = NSAlert()
    alert.messageText = message
    sheet(webView, alert) { _ in completionHandler() }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    let alert = NSAlert()
    alert.messageText = message
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    sheet(webView, alert) { completionHandler($0 == .alertFirstButtonReturn) }
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
    let alert = NSAlert()
    alert.messageText = prompt
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    field.stringValue = defaultText ?? ""
    alert.accessoryView = field
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    sheet(webView, alert) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
  }

  /** `<input type=file>`: the open panel. */
  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    panel.canChooseDirectories = parameters.allowsDirectories
    if let window = webView.window {
      panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    } else {
      completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }
  }

  /** Camera and microphone: asked of the user per origin, as Safari asks. */
  func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
    decisionHandler(.prompt)
  }
}
