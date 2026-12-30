import Foundation

/** A local renderer, never the parent of a daemon or a runtime. */
struct Tower: Equatable {
  let home: URL
  let origin: String

  static let config: String = {
    let args = CommandLine.arguments
    if let at = args.firstIndex(of: "--config"), args.indices.contains(at + 1) { return args[at + 1] }
    return ProcessInfo.processInfo.environment["TOWER_CONFIG"] ?? NSHomeDirectory() + "/.tower/config.json"
  }()

  init() throws {
    struct Config: Decodable { let port: Int? }
    let data = try Data(contentsOf: URL(fileURLWithPath: Self.config))
    let port = try JSONDecoder().decode(Config.self, from: data).port ?? 4317
    guard (1...65535).contains(port) else { throw Problem("Check the port in \(Self.config).") }
    origin = "http://127.0.0.1:\(port)"
    home = URL(string: origin + "/")!
  }

  private static let http = URLSession(configuration: .ephemeral)

  func renderer(_ name: String) -> URL { home.appending(path: "r/\(name)/") }

  func origins() async throws -> [String: String] {
    let request = URLRequest(url: home.appending(path: "origins"), cachePolicy: .reloadIgnoringLocalCacheData)
    return try JSONDecoder().decode([String: String].self, from: await answer(request))
  }

  func renderers() async throws -> [Renderer] {
    struct Reply: Decodable { let renderers: [Renderer] }
    let data = try await answer(URLRequest(url: home.appending(path: "renderers"), cachePolicy: .reloadIgnoringLocalCacheData))
    return try JSONDecoder().decode(Reply.self, from: data).renderers.filter { $0.available && $0.listed != false }
  }

  /** An explicit pin or unpin edits just the Dock extension's array, using the
   * value as written for compare-and-set. Board settings include schema defaults. */
  func setPins(_ pins: [TabPin], replacing previous: [TabPin], dockID: String) async throws {
    let request = URLRequest(url: home.appending(path: "config"), cachePolicy: .reloadIgnoringLocalCacheData)
    let config = try JSONSerialization.jsonObject(with: await answer(request)) as? [String: Any]
    guard let extensions = config?["extensions"] as? [String: Any],
          let dock = extensions[dockID] as? [String: Any] else {
      throw Problem("Dock was removed. Check your extension settings before pinning tabs.")
    }
    let settings = dock["settings"] as? [String: Any]
    let had = settings?["tabs"]
    let actual = try JSONDecoder().decode([TabPin].self, from: JSONSerialization.data(withJSONObject: had ?? []))
    guard actual == previous else { throw Problem("The pinned tabs changed in another window. Try again.") }
    let value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(pins))
    var body: [String: Any] = ["key": ["extensions", dockID, "settings", "tabs"], "value": value]
    body["was"] = had
    try await post(had == nil ? "config/add" : "config/set", body)
  }

  @discardableResult
  func post(_ verb: String, _ body: [String: Any]) async throws -> Data {
    try await postJSON(verb, JSONSerialization.data(withJSONObject: body))
  }

  /** Extension verbs own their request shapes. Preserve even scalars and arrays verbatim. */
  @discardableResult
  func postJSON(_ verb: String, _ data: Data) async throws -> Data {
    var request = URLRequest(url: home.appending(path: verb))
    request.httpMethod = "POST"
    request.setValue(origin, forHTTPHeaderField: "Origin")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = data
    return try await answer(request)
  }

  /** Takes `wait` out of the user's way on every device. One already over is refused `not_found`, which is as asked. */
  func dismiss(_ wait: Board.Wait) async throws {
    do { try await postJSON(wait.act.route, Data(wait.act.body.utf8)) }
    catch let refusal as Refusal where refusal.code == "not_found" {}
  }

  /** Any read of the API as text, as tower.js's `text`: a kept item's file, for one. */
  func text(_ path: String) async throws -> String {
    let url = URL(string: path, relativeTo: home)!
    return String(decoding: try await answer(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)), as: UTF8.self)
  }

  private func answer(_ request: URLRequest) async throws -> Data {
    struct Failure: Decodable { let t, message: String; let code: String? }
    let (data, response) = try await Self.http.data(for: request)
    if let failure = try? JSONDecoder().decode(Failure.self, from: data), failure.t == "error" {
      throw Refusal(code: failure.code ?? "", message: failure.message)
    }
    let status = (response as! HTTPURLResponse).statusCode
    guard (200..<300).contains(status) else { throw Problem("Tower returned HTTP \(status) for \(request.url!.path).") }
    return data
  }

  func moves(viewer: String) -> Events {
    Events(home.appending(path: "board/changes").appending(queryItems: [
      URLQueryItem(name: "viewer", value: viewer), URLQueryItem(name: "renderer", value: "native"),
    ]))
  }
}

/**
 * Each board or visible terminal owns one cancellable stream. Closing its mux releases every watch on it.
 * Tower writes a JSON record on one data line. Split bytes before decoding, including across UTF-8 boundaries.
 * If a reader falls behind, start over from a snapshot instead of applying a patch after a missing event.
 */
final class Events: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let pipe = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(256))
  var lines: AsyncThrowingStream<Data, Error> { pipe.stream }
  private var session: URLSession!
  // Only touched on this session’s serial delegate queue.
  private var partial = Data()
  private let prefix = Data("data: ".utf8)

  init(_ url: URL) {
    super.init()
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3600)
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    session.dataTask(with: request).resume()
  }

  func close() {
    pipe.continuation.finish()
    session.invalidateAndCancel()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "text/event-stream" else {
      pipe.continuation.finish(throwing: Problem("Expected a Tower event stream at \(response.url!.path)."))
      return completionHandler(.cancel)
    }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    var start = data.startIndex
    for end in data.indices where data[end] == 10 {
      partial.append(data[start..<end])
      start = end + 1
      if partial.starts(with: prefix) {
        let event = Data(partial.dropFirst(prefix.count))
        if case .dropped = pipe.continuation.yield(event) {
          pipe.continuation.finish(throwing: Problem("The stream fell behind. Reconnecting…"))
          return dataTask.cancel()
        }
      }
      partial.removeAll(keepingCapacity: true)
    }
    partial.append(data[start...])
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    pipe.continuation.finish(throwing: error ?? Problem("Tower disconnected."))
  }
}

/** The API's error: its `code` is what a client branches on (`not_found`, `refused`), its message what to show. */
struct Refusal: LocalizedError {
  let code, message: String
  var errorDescription: String? { message }
}
