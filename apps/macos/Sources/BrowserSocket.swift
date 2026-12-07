// The browser's socket (spike): `browser.sock` in the system root, beside the daemons' sockets, through which the
// tower's `browser` extension drives the tabs. One request per connection: a JSON object on one line, `t` naming what
// it asks; one JSON line back, `{"ok":true,…}` or `{"ok":false,"code":…,"message":…}`. Same-user processes are
// trusted, as with every socket in the root; the file is the user's alone.
//
//   {"t":"tabs"}                                          → {"tabs":[{id,url,title,loading,profile}],"inView"?:id}
//   {"t":"open","url":…,"profile"?:…,"background"?:bool}  → {"tab":{…}}
//   {"t":"focus","id":…} / {"t":"close","id":…}           → {}
//   {"t":"text","id":…}                                   → {"url","title","text"}: the page's visible text
//   {"t":"shot","id":…,"file":…}                          → {"file"}: a PNG of what the tab shows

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
      if let placed = browser.placed { answer["inView"] = placed }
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
    default:
      reply(refuse("invalid", "no request \(t): tabs, open, focus, close, text, shot"))
    }
  }
}
