// The browser's socket (spike): `browser.sock` in the system root, beside the daemons' sockets, through which the
// tower's `browser` extension drives the tabs. One request per connection: a JSON object on one line, `t` naming what
// it asks; one JSON line back, `{"ok":true,…}` or `{"ok":false,"code":…,"message":…}`. Same-user processes are
// trusted, as with every socket in the root; the file is the user's alone.
//
//   {"t":"tabs"}                                          → {"tabs":[{id,url,title,loading,profile,claim?}],"inView":[id]}
//   {"t":"open","url":…,"profile"?:…,"background"?:bool}  → {"tab":{…}}
//   {"t":"focus","id":…} / {"t":"close","id":…}           → {}
//   {"t":"text","id":…}                                   → {"url","title","text"}: the page's visible text
//   {"t":"shot","id":…,"file":…}                          → {"file"}: a PNG of what the tab shows
//   {"t":"claim","key":…,"url":…}                         → {"tab"}: the tab held for `key`, opened on `url` the first time
//   {"t":"navigate","id":…,"url":…}                       → {"tab"}: the tab sent to a URL, a bare host or words to search
//   {"t":"go","id":…,"action":…}                          → {"tab"}: back, forward, reload or stop
//   {"t":"console","id":…}                                → {"entries":[{level,text,frame,at}]}: what its pages said to
//                                                            the console and threw uncaught, the latest 500
//   {"t":"eval","id":…,"js":…,"args"?:{…}}                → {"value"}: `js` as an async function's body, run in the page
//                                                            in a world of its own (the page's scripts can't see it), its
//                                                            arguments `args`; `value` is what it returns, when a string

import AppKit
import Foundation
import WebKit

final class BrowserSocket {
  let path: String
  let browser: Browser
  private var listener: Int32 = -1
  private var source: DispatchSourceRead?
  private let queue = DispatchQueue(label: "tower.browser.socket")

  init(path: String, browser: Browser) {
    self.path = path
    self.browser = browser
    browser.onConfigure = Self.prepare
  }

  /** Workers drive even offscreen tabs and read console messages from the page and the socket's own world. */
  private static func prepare(_ browser: Browser, _ config: WKWebViewConfiguration) {
    config.preferences.inactiveSchedulingPolicy = .none
    for world in [WKContentWorld.page, BrowserSocket.world] {
      config.userContentController.addUserScript(WKUserScript(source: Browser.consoleHook, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
      config.userContentController.add(browser, contentWorld: world, name: "towerConsole")
    }
  }

  func start() throws {
    unlink(path)
    listener = socket(AF_UNIX, SOCK_STREAM, 0)
    guard listener >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
      raw.copyBytes(from: bytes)
      raw[bytes.count] = 0
    }
    let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard bound == 0, listen(listener, 16) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    chmod(path, 0o600)
    let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
    source.setEventHandler { [weak self] in self?.accept() }
    source.resume()
    self.source = source
  }

  func stop() {
    source?.cancel()
    if listener >= 0 { close(listener) }
    unlink(path)
  }

  private func accept() {
    let client = Darwin.accept(listener, nil, nil)
    guard client >= 0 else { return }
    queue.async {
      var line = Data()
      var buffer = [UInt8](repeating: 0, count: 4096)
      while !line.contains(0x0A) {
        let n = read(client, &buffer, buffer.count)
        if n <= 0 { break }
        line.append(contentsOf: buffer[0..<n])
        if line.count > 1 << 20 { break }
      }
      let request = (try? JSONSerialization.jsonObject(with: line.prefix { $0 != 0x0A })) as? [String: Any]
      DispatchQueue.main.async {
        self.answer(request) { reply in
          self.queue.async {
            var data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{\"ok\":false}".utf8)
            data.append(0x0A)
            data.withUnsafeBytes { _ = write(client, $0.baseAddress, data.count) }
            close(client)
          }
        }
      }
    }
  }

  /** Where `eval` runs: the page's document, apart from its scripts, its globals kept while the document lives. */
  static let world = WKContentWorld.world(name: "tower")

  private func refuse(_ code: String, _ message: String) -> [String: Any] { ["ok": false, "code": code, "message": message] }

  /** Answers one request on the main queue. */
  private func answer(_ request: [String: Any]?, _ reply: @escaping ([String: Any]) -> Void) {
    guard let request, let t = request["t"] as? String else {
      return reply(refuse("invalid", "send one JSON object on a line, with `t` one of tabs, open, focus, close, text, shot"))
    }
    let tab = (request["id"] as? String).flatMap { browser.tabs[$0] }
    let missing = refuse("not_found", "no tab \(request["id"] as? String ?? "(no id)"): `tabs` lists them")
    switch t {
    case "tabs":
      var answer: [String: Any] = ["ok": true, "tabs": browser.list.map(\.json)]
      answer["inView"] = browser.placed.sorted()
      reply(answer)
    case "open":
      guard let text = request["url"] as? String, let url = BrowserTab.destination(text) else { return reply(refuse("invalid", "open needs a url")) }
      let opened = browser.open(url, profile: request["profile"] as? String ?? "default", background: request["background"] as? Bool ?? false)
      reply(["ok": true, "tab": opened.info.json])
    case "focus":
      guard let id = tab?.id else { return reply(missing) }
      _ = browser.focus(id)
      reply(["ok": true])
    case "close":
      guard let id = tab?.id else { return reply(missing) }
      _ = browser.close(id)
      reply(["ok": true])
    case "text":
      guard let tab else { return reply(missing) }
      tab.web.evaluateJavaScript("document.body ? document.body.innerText : ''") { value, error in
        if let error { return reply(self.refuse("failed", error.localizedDescription)) }
        reply(["ok": true, "url": tab.info.url, "title": tab.info.title, "text": value as? String ?? ""])
      }
    case "shot":
      guard let tab else { return reply(missing) }
      guard let file = request["file"] as? String, file.hasPrefix("/") else { return reply(refuse("invalid", "shot needs `file`, an absolute path to write the PNG to")) }
      tab.web.takeSnapshot(with: nil) { image, error in
        guard let image, let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
          return reply(self.refuse("failed", error?.localizedDescription ?? "the tab gave no picture"))
        }
        do {
          try png.write(to: URL(fileURLWithPath: file))
          reply(["ok": true, "file": file])
        } catch { reply(self.refuse("failed", error.localizedDescription)) }
      }
    case "claim":
      guard let key = request["key"] as? String, let text = request["url"] as? String, let url = BrowserTab.destination(text) else {
        return reply(refuse("invalid", "claim needs `key` and `url`"))
      }
      reply(["ok": true, "tab": browser.info(browser.claim(key, url: url)).json])
    case "navigate":
      guard let tab else { return reply(missing) }
      guard let text = request["url"] as? String, let url = BrowserTab.destination(text) else { return reply(refuse("invalid", "navigate needs `url`")) }
      tab.load(url)
      reply(["ok": true, "tab": browser.info(tab).json])
    case "go":
      guard let tab else { return reply(missing) }
      guard let action = request["action"] as? String, ["back", "forward", "reload", "stop"].contains(action) else {
        return reply(refuse("invalid", "go needs `action`: back, forward, reload or stop"))
      }
      tab.go(action)
      reply(["ok": true, "tab": browser.info(tab).json])
    case "console":
      guard let tab else { return reply(missing) }
      reply(["ok": true, "entries": tab.console])
    case "eval":
      guard let tab else { return reply(missing) }
      guard let js = request["js"] as? String else { return reply(refuse("invalid", "eval needs `js`, an async function's body")) }
      tab.web.callAsyncJavaScript(js, arguments: request["args"] as? [String: Any] ?? [:], in: nil, in: BrowserSocket.world) { result in
        switch result {
        case .success(let value): reply(["ok": true, "value": value as? String ?? NSNull()])
        case .failure(let error):
          let said = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
          reply(self.refuse("failed", said))
        }
      }
    default:
      reply(refuse("invalid", "no request \(t): tabs, open, claim, focus, close, navigate, go, text, shot, eval, console"))
    }
  }
}
