import SwiftUI
import WebKit

/** A single command at a time in this window. All commands use the same small WebKit host.
 * It loads only on demand and releases the command's DOM, modules and board stream on dismissal. */
@MainActor @Observable
final class CommandHost: NSObject, WKNavigationDelegate, Identifiable {
  let web: WKWebView
  let request: ExtensionRequest
  private weak var space: Workspace?
  private let tower: Tower
  private let dialogs: WebPane.Coordinator
  private var loadingHost = true
  private(set) var presented = false

  private final class Presentation: NSObject, WKScriptMessageHandler {
    weak var host: CommandHost?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
      guard let host, message.webView === host.web, message.frameInfo.isMainFrame,
            let data = message.body as? [String: String] else { return }
      let origin = message.frameInfo.securityOrigin
      guard origin.protocol == host.tower.home.scheme, origin.host == host.tower.home.host,
            origin.port == host.tower.home.port else { return }
      host.accept(data)
    }
  }

  init(space: Workspace, tower: Tower, request: ExtensionRequest) {
    self.space = space
    self.tower = tower
    self.request = request
    dialogs = WebPane.Coordinator(tower, space: space)
    dialogs.dialogWindow = NSApp.keyWindow
    let config = WKWebViewConfiguration()
    config.preferences.inactiveSchedulingPolicy = .none
    let listener = Presentation()
    config.userContentController.add(listener, name: "presentation")
    web = WKWebView(frame: NSRect(x: 0, y: 0, width: 500, height: 205), configuration: config)
    super.init()
    listener.host = self
    web.navigationDelegate = self
    web.uiDelegate = dialogs
  }

  func start() {
    do {
      let html = try String(contentsOf: Bundle.main.url(forResource: "command", withExtension: "html")!, encoding: .utf8)
      web.loadHTMLString(html, baseURL: tower.home)
    } catch { fail(error.localizedDescription) }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard let signature = request.action.signature else { return }
    webView.callAsyncJavaScript("""
      try { await window.runExtension(key, signature) }
      catch (error) { return String(error.message ?? error) }
      """, arguments: ["key": request.key, "signature": signature], in: nil, in: .page) { [weak self] result in
        switch result {
        case .success(let value): if let message = value as? String { self?.fail(message) }
        case .failure(let error): self?.fail(error.localizedDescription)
        }
      }
  }

  private func accept(_ data: [String: String]) {
    guard let space, space.command === self else { return }
    switch data["kind"] {
    case "show": presented = true
    case "done": cancel()
    case "message": space.notice = data["text"]
    case "page": showPage(data["hash"])
    case "display":
      guard let key = data["key"], let board = space.board else { return }
      if let worker = board.workers.first(where: { $0.subject == key }) {
        if let view = data["view"], !view.isEmpty, !worker.offers(view) { return showPage(data["hash"]) }
        space.select(worker)
        if let view = data["view"], !view.isEmpty { space.tab(view) }
      } else if let parent = board.workers.first(where: { $0.showing(key) != nil }) {
        space.select(parent)
        space.tab(key)
      } else { space.issue = "This item has left the board." }
    case "shell":
      if let worker = space.board?.workers.first(where: { $0.subject == data["key"] }) {
        space.showShell(for: worker)
      }
    default: fail("Unknown request from the extension.")
    }
  }

  private func showPage(_ hash: String?) {
    guard let space else { return }
    let base = tower.renderer("page")
    guard let hash, hash.hasPrefix("#"), let address = URL(string: hash, relativeTo: base) else {
      space.notice = "No view is available for this item."
      return
    }
    space.rendererLocations[base] = address.absoluteURL
    space.openRenderer("page")
  }

  func cancel() {
    guard let space, space.command === self else { return }
    web.navigationDelegate = nil
    web.uiDelegate = nil
    web.stopLoading()
    web.loadHTMLString("", baseURL: nil)
    space.command = nil
    space.focusToken += 1
  }

  private func fail(_ message: String) {
    guard let space, space.command === self else { return }
    space.issue = "\(request.action.label) · \(message)"
    cancel()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    fail("The command stopped. Try again.")
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    fail(error.localizedDescription)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    fail(error.localizedDescription)
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard action.targetFrame?.isMainFrame == true, let url = action.request.url else { return decisionHandler(.allow) }
    // Never replace the privileged main frame with a linked page, even at the same origin.
    if loadingHost && (url == tower.home || url.absoluteString == "about:blank") {
      loadingHost = false
      return decisionHandler(.allow)
    }
    decisionHandler(.cancel)
    if ["http", "https"].contains(url.scheme) { space?.browser.open(url) }
  }
}

struct CommandSheet: View {
  let host: CommandHost

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Text(host.request.action.label).font(.headline)
        Text(host.request.title).foregroundStyle(.secondary).lineLimit(1)
        Spacer()
        SymbolButton(name: "xmark", title: "Close extension", action: host.cancel)
      }.padding(.horizontal, 14).frame(height: 42)
      Divider()
      Content(web: host.web)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { change in
          if let window = change.object as? NSWindow, window === host.web.window {
            window.makeFirstResponder(host.web)
            host.web.evaluateJavaScript("window.focusField()")
          }
        }
    }.frame(minWidth: 460, idealWidth: 510, minHeight: 240, idealHeight: 260)
  }

  private struct Content: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView {
      DispatchQueue.main.async { [weak web] in
        guard let web else { return }
        web.window?.makeFirstResponder(web)
        web.evaluateJavaScript("window.focusField()")
      }
      return web
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
  }
}
