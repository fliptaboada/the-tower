import AppKit
import JavaScriptCore
import Observation

enum Pane: Codable, Hashable {
  case worker(String, String)
  case renderer(String)

  var workerID: String? {
    if case .worker(let id, _) = self { return id }
    return nil
  }

  var view: String? {
    if case .worker(_, let view) = self { return view }
    return nil
  }
}

enum Side { case left, right }

/** Read and fold patches in order, off the UI thread. Surface only changes that affect this window. */
private func readBoard(_ tower: Tower, viewer: String, receive: @MainActor (Board) -> Void) async throws {
  let read = try Core.make("boardReader", arguments: [viewer])
  let stream = tower.moves(viewer: viewer)
  defer { stream.close() }
  var previous: String?
  for try await line in stream.lines {
    try Task.checkCancellation()
    guard let value = read.call(withArguments: [String(decoding: line, as: UTF8.self)]),
          read.context.exception == nil, let json = value.toString() else { throw Core.failure(read.context) }
    if json == previous { continue }
    previous = json
    let board = try JSONDecoder().decode(Board.self, from: Data(json.utf8))
    await receive(board)
  }
}

/** A window owns navigation and selection. Sessions and their screens survive the window. */
@MainActor @Observable
final class Workspace: NSObject {
  let viewer = UUID().uuidString
  var tower: Tower?
  var board: Board?
  var renderers: [Renderer] = []
  var disconnected: String?
  var issue: String?
  var reconnect = 0
  var left: Pane?
  var right: Pane?
  var side = Side.left
  var sidebar = true
  var query = ""
  var inbox = false
  var search = false
  var creating = false
  var fontSize: CGFloat = 14
  var focusToken = 0
  var reload: [Side: Int] = [:]
  @ObservationIgnored var keys: JSValue?

  private var opening: String?
  private var reporting = false
  private var activeRequest = false
  private var keyWindow = false
  private var catalog: Task<Void, Never>?

  var pane: Pane? { side == .right ? right : left }
  var worker: Worker? { board?.worker(pane?.workerID) }
  var online: Bool { tower != nil && board != nil && disconnected == nil }

  func connect(initial: Pane?) async {
    if left == nil, let initial {
      left = initial
      sidebar = false
    }
    defer { catalog?.cancel() }
    while !Task.isCancelled {
      do {
        let address = try Tower()
        if tower != address {
          board = nil
          tower = address
        }
        try await readBoard(address, viewer: viewer) { [weak self] next in
          guard let self, !Task.isCancelled else { return }
          let first = board == nil || disconnected != nil
          let refresh = first || board?.extensions != next.extensions
          if board?.keys != next.keys {
            do { keys = try Core.make("keyReader", arguments: [next.keys]) }
            catch { issue = error.localizedDescription }
          }
          disconnected = nil
          board = next
          if refresh { refreshRenderers() }
          if let created = next.worker(opening) {
            opening = nil
            select(created)
          } else if left == nil, let first = next.workers.first(where: \.live) ?? next.workers.first {
            select(first)
          }
          if next.active == nil && keyWindow { acted() }
          reportSelection()
        }
      } catch {
        guard !Task.isCancelled else { break }
        disconnected = error.localizedDescription
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  func refreshRenderers() {
    guard let tower else { return }
    catalog?.cancel()
    catalog = Task { [weak self] in
      do {
        let list = try await tower.renderers()
        if !Task.isCancelled { self?.renderers = list }
      } catch {
        if !Task.isCancelled { self?.issue = error.localizedDescription }
      }
    }
  }

  func activate(_ active: Bool) {
    keyWindow = active
    if active { acted() }
  }

  func acted() {
    guard keyWindow, let tower, online, board?.active != viewer, !activeRequest else { return }
    activeRequest = true
    Task {
      defer { activeRequest = false }
      do { try await tower.post("viewer/active", ["viewer": viewer]) }
      catch { if online { issue = error.localizedDescription } }
    }
  }

  private func reportSelection() {
    let selected = pane?.workerID
    guard let tower, online, !reporting, board?.selected != selected else { return }
    reporting = true
    Task {
      defer {
        reporting = false
        if selected != pane?.workerID { reportSelection() }
      }
      do { try await tower.post("viewer/selected", ["viewer": viewer, "id": selected as Any? ?? NSNull()]) }
      catch { if online { issue = error.localizedDescription } }
    }
  }

  func focus(_ next: Side) {
    guard next == .left || right != nil else { return }
    side = next
    acted()
    reportSelection()
  }

  func focusOtherPane() {
    guard right != nil else { return }
    search = false
    focus(side == .left ? .right : .left)
    focusToken += 1
  }

  func show(_ destination: Pane, in target: Side) {
    if target == .right { right = destination } else { left = destination }
    search = false
    focus(target)
    focusToken += 1
  }

  func select(_ card: Worker) { show(.worker(card.id, card.initialView), in: side) }

  func tab(_ name: String) {
    guard let id = pane?.workerID else { return }
    show(.worker(id, name), in: side)
  }

  func split() {
    guard let left else { return }
    if right != nil { return close(.right) }
    if let card = board?.worker(left.workerID) {
      let second = left.view == terminal && card.panels.contains(where: { $0.id == brief }) ? brief : terminal
      right = .worker(card.id, second)
    } else if let first = board?.workers.first {
      right = .worker(first.id, first.initialView)
    }
  }

  func close(_ closing: Side) {
    guard let right else { return }
    if closing == .left { left = right }
    self.right = nil
    focus(.left)
    focusToken += 1
  }

  func nextWait() {
    guard let board, !board.waiting.isEmpty else { return }
    let current = board.waiting.firstIndex { $0 == pane?.workerID } ?? -1
    if let next = board.worker(board.waiting[(current + 1) % board.waiting.count]) { select(next) }
  }

  func create(project: String, runtime: String, prompt: String) async throws {
    guard let tower, online else { throw Problem("Reconnect to Tower before starting a worker.") }
    var fields = ["project": project, "runtime": runtime]
    if !prompt.isEmpty { fields["prompt"] = prompt }
    struct Spawned: Decodable { let id: String }
    let data = try await tower.post("spawn", fields)
    let id = try JSONDecoder().decode(Spawned.self, from: data).id
    creating = false
    inbox = false
    query = ""
    if let card = board?.worker(id) { select(card) }
    else { opening = id }
  }
}
