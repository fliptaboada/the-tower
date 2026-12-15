import SwiftUI
import WebKit

/** WebKit exists only for a selected view module or a renderer. It gets the normal Tower origin and no native bridge. */
struct WebPane: NSViewRepresentable {
  enum Page {
    case worker(Pane)
    case renderer(String)
  }

  let tower: Tower
  let page: Page
  let focused: Bool
  let token: Int
  let report: (String) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(tower, report: report) }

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
    let requested = focused && coordinator.token != token
    coordinator.token = token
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
    web.stopLoading()
    web.navigationDelegate = nil
    web.uiDelegate = nil
    web.loadHTMLString("", baseURL: nil)
  }

  @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    let tower: Tower
    let report: (String) -> Void
    var page: Page?
    var token: Int?
    var focused = false

    init(_ tower: Tower, report: @escaping (String) -> Void) {
      self.tower = tower
      self.report = report
    }

    func load(_ destination: Page, in web: WKWebView) {
      page = destination
      switch destination {
      case .renderer(let name):
        web.load(URLRequest(url: tower.renderer(name)))
      case .worker(let pane):
        do {
          let html = try String(contentsOf: Bundle.main.url(forResource: "panel", withExtension: "html")!, encoding: .utf8)
          let address = try JSONEncoder().encode([pane.workerID, pane.view]).base64EncodedString()
          web.loadHTMLString(html.replacingOccurrences(of: "PANEL_ADDRESS", with: address), baseURL: tower.home)
        } catch { report(error.localizedDescription) }
      }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      if let page { load(page, in: webView) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
      if (error as NSError).code != NSURLErrorCancelled { report(error.localizedDescription) }
    }

    private func open(_ url: URL) {
      if ["https", "http"].contains(url.scheme) { NSWorkspace.shared.open(url) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
      guard action.targetFrame?.isMainFrame == true, let url = action.request.url else { return decisionHandler(.allow) }
      if url.absoluteString == "about:blank" ||
          (url.scheme == tower.home.scheme && url.host == tower.home.host && url.port == tower.home.port) {
        return decisionHandler(.allow)
      }
      if action.navigationType == .linkActivated { open(url) }
      decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
      if let url = action.request.url, action.targetFrame == nil { open(url) }
      return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
      guard let window = webView.window else { return completionHandler() }
      let alert = NSAlert()
      alert.messageText = message
      alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
      guard let window = webView.window else { return completionHandler(false) }
      let alert = NSAlert()
      alert.messageText = message
      alert.addButton(withTitle: "OK")
      alert.addButton(withTitle: "Cancel")
      alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
      guard let window = webView.window else { return completionHandler(nil) }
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
      guard let window = webView.window else { return completionHandler(nil) }
      let panel = NSOpenPanel()
      panel.allowsMultipleSelection = parameters.allowsMultipleSelection
      panel.canChooseDirectories = parameters.allowsDirectories
      panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }
  }
}
