// The browser (spike): web pages in tabs of Tower.app's own, inside the tower's window. A tab is a view (its toolbar
// and its web view) that the renderer in the window places: it draws the tab strip and keeps a box for the page, and
// says where the box is (`towerBrowser` messages, App.swift); the app lays the tab's view over it. Each web view is on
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
  /** The key a box of the renderer's holds it by, when one claimed it. */
  var claim: String?

  var json: [String: Any] {
    var json: [String: Any] = ["id": id, "url": url, "title": title, "loading": loading, "profile": profile]
    if let claim { json["claim"] = claim }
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

/** One tab: its toolbar and its page, in a view the renderer's box holds. */
final class BrowserTab: NSObject, NSTextFieldDelegate {
  let id: String
  let profile: String
  let web: WKWebView
  let view: NSStackView
  let address = NSTextField()
  /** Called when its title, address or loading changes. */
  var onChange: (() -> Void)?
  private var watches: [NSKeyValueObservation] = []

  init(id: String, profile: String, configuration: WKWebViewConfiguration, browser: Browser) {
    self.id = id
    self.profile = profile
    web = WKWebView(frame: .zero, configuration: configuration)
    web.isInspectable = true
    web.allowsBackForwardNavigationGestures = true
    web.allowsMagnification = true
    view = NSStackView()
    super.init()
    web.navigationDelegate = browser
    web.uiDelegate = browser

    let back = BrowserTab.button("chevron.left", "Back", #selector(WKWebView.goBack(_:)), web)
    let forward = BrowserTab.button("chevron.right", "Forward", #selector(WKWebView.goForward(_:)), web)
    let reload = BrowserTab.button("arrow.clockwise", "Reload", #selector(WKWebView.reload(_:)), web)
    address.placeholderString = "Address"
    address.delegate = self
    address.lineBreakMode = .byTruncatingTail
    address.cell?.isScrollable = true
    let bar = NSStackView(views: [back, forward, reload, address])
    bar.orientation = .horizontal
    bar.spacing = 6
    bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
    view.setViews([bar, web], in: .top)
    view.orientation = .vertical
    view.alignment = .width
    view.spacing = 0
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

    watches = [
      web.observe(\.title) { [weak self] _, _ in self?.onChange?() },
      web.observe(\.isLoading) { [weak self] _, _ in self?.onChange?() },
      web.observe(\.url) { [weak self] web, _ in
        guard let self else { return }
        if self.address.currentEditor() == nil { self.address.stringValue = web.url?.absoluteString ?? "" }
        self.onChange?()
      },
    ]
  }

  static func button(_ symbol: String, _ label: String, _ action: Selector, _ target: AnyObject) -> NSButton {
    let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: target, action: action)
    button.bezelStyle = .texturedRounded
    button.toolTip = label
    return button
  }

  var info: TabInfo {
    TabInfo(id: id, url: web.url?.absoluteString ?? "", title: web.title ?? "", loading: web.isLoading, profile: profile)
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

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
    if let url = BrowserTab.destination(address.stringValue) {
      web.load(URLRequest(url: url))
      view.window?.makeFirstResponder(web)
    }
    return true
  }

  func focusAddress() {
    view.window?.makeFirstResponder(address)
    address.selectText(nil)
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
final class Browser: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
  private(set) var tabs: [String: BrowserTab] = [:]
  private var next = 1
  /** The order tabs were opened in, for listing. */
  private var order: [String] = []
  /** Where each download in flight is being written. */
  private var downloads: [ObjectIdentifier: URL] = [:]

  func configuration(profile: String) -> WKWebViewConfiguration {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = dataStore(profile: profile)
    config.applicationNameForUserAgent = safariUserAgent
    config.preferences.isElementFullscreenEnabled = true
    config.preferences.javaScriptCanOpenWindowsAutomatically = true
    return config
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
  func open(_ url: URL?, profile: String = "default", background: Bool = false, configuration: WKWebViewConfiguration? = nil) -> BrowserTab {
    let id = "t\(next)"
    next += 1
    let tab = BrowserTab(id: id, profile: profile, configuration: configuration ?? self.configuration(profile: profile), browser: self)
    tab.onChange = { [weak self] in self?.onChange?(nil) }
    tabs[id] = tab
    order.append(id)
    if let url { tab.web.load(URLRequest(url: url)) }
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
   * Lays tab `id` over a box of the renderer's, `rect` in the page's CSS pixels, at the page's zoom. A tab placed with
   * no page yet takes the address field.
   */
  func place(_ id: String, rect: NSRect, zoom: CGFloat) {
    guard let host, let tab = tabs[id] else { return }
    if !placed.contains(id) {
      host.addSubview(tab.view)
      placed.insert(id)
      if tab.web.url == nil { DispatchQueue.main.async { tab.focusAddress() } }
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
   * dialog) is open over them, since a page draws nothing over a view laid on it. The toolbar is drawn as AppKit draws
   * it, the page as WebKit pictures it.
   */
  func pictures(_ ids: [String], _ done: @escaping ([String: String]) -> Void) {
    var out: [String: String] = [:]
    let group = DispatchGroup()
    for id in ids {
      guard let tab = tabs[id], tab.view.superview != nil, tab.view.bounds.width > 0 else { continue }
      group.enter()
      tab.web.takeSnapshot(with: nil) { image, _ in
        defer { group.leave() }
        let bounds = tab.view.bounds
        guard let image, let rep = tab.view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        tab.view.cacheDisplay(in: bounds, to: rep)
        let whole = NSImage(size: bounds.size)
        whole.lockFocusFlipped(tab.view.isFlipped)
        rep.draw(in: bounds)
        image.draw(in: tab.web.frame)
        whole.unlockFocus()
        guard let tiff = whole.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return }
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

  /** A page's new window is a new tab on the same configuration, which an OAuth popup needs to talk to its opener. */
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    let profile = tab(of: webView)?.profile ?? "default"
    return open(nil, profile: profile, configuration: configuration).web
  }

  func webViewDidClose(_ webView: WKWebView) {
    if let id = tab(of: webView)?.id { _ = close(id) }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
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
    downloads[ObjectIdentifier(download)] = url
    completionHandler(url)
  }

  /** A finished download is quarantined, as Safari's are, so Gatekeeper checks it before it first runs. */
  func downloadDidFinish(_ download: WKDownload) {
    guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
    let mark = String(format: "0081;%08x;Tower;", Int(Date().timeIntervalSince1970))
    _ = setxattr(url.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0)
  }

  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    downloads[ObjectIdentifier(download)] = nil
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
