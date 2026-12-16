import SwiftUI
import WebKit

/** A lazy host per pane, or a renderer. Web content has the normal Tower origin and no native bridge. */
struct WebPane: NSViewRepresentable {
  enum Page: Equatable {
    case worker(Pane, excluding: Set<String>)
    case renderer(String)
  }

  let space: Workspace
  let tower: Tower
  let page: Page
  let focused: Bool
  let token: Int

  func makeCoordinator() -> Coordinator { Coordinator(tower, space: space) }

  func makeNSView(context: Context) -> WKWebView {
    let web = WKWebView()
    web.navigationDelegate = context.coordinator
    web.uiDelegate = context.coordinator
    web.allowsBackForwardNavigationGestures = true
    web.underPageBackgroundColor = .windowBackgroundColor
    context.coordinator.load(page, in: web)
    return web
  }

  func updateNSView(_ web: WKWebView, context: Context) {
    let coordinator = context.coordinator
    coordinator.display(page, in: web)
    let requested = focused && coordinator.token != token
    coordinator.token = token
    // A renderer or Brief can stay mounted behind a browser tab. It must release
    // the keyboard even though its WebKit view is still in the window.
    if coordinator.focused, !focused, let window = web.window,
       let responder = window.firstResponder as? NSView, responder.isDescendant(of: web) {
      window.makeFirstResponder(nil)
    }
    coordinator.focused = focused
    // An explicit pane switch should enter WebKit. A board update should leave a composer alone.
    if requested {
      DispatchQueue.main.async { [weak web] in
        guard coordinator.focused, let web, let window = web.window, window.attachedSheet == nil else { return }
        if let view = window.firstResponder as? NSView, view.isDescendant(of: web) { return }
        window.makeFirstResponder(web)
      }
    }
  }

  static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
    coordinator.saveLocation(web.url)
    web.stopLoading()
    web.navigationDelegate = nil
    web.uiDelegate = nil
    web.loadHTMLString("", baseURL: nil)
  }

  @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    let tower: Tower
    weak var space: Workspace?
    weak var dialogWindow: NSWindow?
    var page: Page?
    private var ready = false
    var token: Int?
    var focused = false

    init(_ tower: Tower, space: Workspace) {
      self.tower = tower
      self.space = space
    }

    private func local(_ url: URL) -> Bool {
      url.scheme == tower.home.scheme && url.host == tower.home.host && url.port == tower.home.port
    }

    // Remember only locations inside the named renderer. Close its streams when
    // switching to another renderer, as the web dock does.
    func saveLocation(_ url: URL?) {
      guard case .renderer(let name) = page, let url, local(url), url.path == tower.renderer(name).path else { return }
      space?.rendererLocations[tower.renderer(name)] = url
    }

    func load(_ destination: Page, in web: WKWebView) {
      ready = false
      page = destination
      switch destination {
      case .renderer(let name):
        let base = tower.renderer(name)
        web.load(URLRequest(url: space?.rendererLocations[base] ?? base))
      case .worker(let pane, _):
        do {
          let html = try String(contentsOf: Bundle.main.url(forResource: "panel", withExtension: "html")!, encoding: .utf8)
          let address = try JSONEncoder().encode([pane.workerID, pane.view]).base64EncodedString()
          web.loadHTMLString(html.replacingOccurrences(of: "PANEL_ADDRESS", with: address), baseURL: tower.home)
        } catch { space?.issue = error.localizedDescription }
      }
    }

    // Only a native selection crosses into the local panel host. Apply the latest
    // one after navigation, even when several switches happened during the load.
    func display(_ destination: Page, in web: WKWebView) {
      guard destination != page else { return }
      page = destination
      if ready { selectPanel(in: web) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      ready = true
      selectPanel(in: webView)
    }

    private func selectPanel(in web: WKWebView) {
      guard case .worker(let pane, let excluded) = page else { return }
      web.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('tower-panel', {detail: {view, excluded}}))",
                              arguments: ["view": pane.view, "excluded": Array(excluded)], in: nil, in: .page)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      if let page { load(page, in: webView) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
      if (error as NSError).code != NSURLErrorCancelled { space?.issue = error.localizedDescription }
    }

    private func open(_ url: URL) {
      guard let space, ["https", "http"].contains(url.scheme) else { return }
      if local(url) {
        if url == tower.home { space.backToWorkers(); return }
        if let renderer = space.renderers.first(where: { tower.renderer($0.name).path == url.path }) {
          let base = tower.renderer(renderer.name)
          space.rendererLocations[base] = url
          let reload = space.renderer == renderer.name
          space.openRenderer(renderer.name)
          if reload { space.reloadCurrent() }
          return
        }
      }
      // A link in a worker's Brief, shown page or extension view stays with that worker.
      if case .worker(let pane, _) = page { space.openWorkerTab(url, for: pane.workerID) }
      else { space.browser.open(url) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
      if space?.browser.handleCommandLink(action) == true { return decisionHandler(.cancel) }
      guard action.targetFrame?.isMainFrame == true, let url = action.request.url else { return decisionHandler(.allow) }
      if case .worker(let pane, _) = page, action.sourceFrame.isMainFrame, local(url),
         url.path == tower.renderer("page").path, let location = url.fragment(percentEncoded: false),
         let space, let card = space.worker, card.id == pane.workerID {
        let panel = "v/tower/card/card:" + card.id + ";"
        let view = location.hasPrefix(panel) ? String(location.dropFirst(panel.count))
          : card.shown.first(where: { location == card.id + "/shown:" + $0.target })?.id
        if let view, card.offers(view) {
          decisionHandler(.cancel)
          space.tab(view)
          return
        }
      }
      if action.navigationType == .linkActivated {
        if case .renderer(let name) = page, local(url), url.path == tower.renderer(name).path { return decisionHandler(.allow) }
        decisionHandler(.cancel)
        return open(url)
      }
      decisionHandler(local(url) || url.absoluteString == "about:blank" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
      if space?.browser.handleCommandLink(action) == true { return nil }
      if let url = action.request.url, action.targetFrame == nil { open(url) }
      return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
      guard let window = webView.window ?? dialogWindow else { return completionHandler() }
      let alert = NSAlert()
      alert.messageText = message
      alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
      guard let window = webView.window ?? dialogWindow else { return completionHandler(false) }
      let alert = NSAlert()
      alert.messageText = message
      alert.addButton(withTitle: "OK")
      alert.addButton(withTitle: "Cancel")
      alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
      guard let window = webView.window ?? dialogWindow else { return completionHandler(nil) }
      let alert = NSAlert()
      alert.messageText = prompt
      let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
      field.stringValue = defaultText ?? ""
      alert.accessoryView = field
      alert.addButton(withTitle: "OK")
      alert.addButton(withTitle: "Cancel")
      alert.window.initialFirstResponder = field
      alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
      guard let window = webView.window ?? dialogWindow else { return completionHandler(nil) }
      let panel = NSOpenPanel()
      panel.allowsMultipleSelection = parameters.allowsMultipleSelection
      panel.canChooseDirectories = parameters.allowsDirectories
      panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }
  }
}
