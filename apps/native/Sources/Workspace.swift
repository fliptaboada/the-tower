import AppKit
import JavaScriptCore
import Observation

/** Only views of a worker can participate in a split. A renderer takes the entire window. */
struct Pane: Codable, Hashable {
  let workerID, view: String

  init(_ workerID: String, _ view: String) {
    self.workerID = workerID
    self.view = view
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
  private(set) var renderer: String?
  private(set) var rendererReload = 0
  var dockVisible = true
  let browser = Browser()
  private(set) var tabs: [TabInfo] = []
  private(set) var browserID: String?
  var addressToken = 0
  var pinByTab: [String: String] = [:]
  var savingPins = false
  var windowPins: [TabPin] = []
  var disconnected: String?
  var issue: String?
  var reconnect = 0
  // A split has one worker. Only its view can differ on the other side.
  private(set) var left: Pane?
  private var companion: String?
  var right: Pane? {
    guard let left, let companion else { return nil }
    return Pane(left.workerID, companion)
  }
  private(set) var side = Side.left
  var sidebar = true
  var sidebarWidth: CGFloat = 312
  var query = ""
  var inbox = true
  var search = false
  var creating = false
  var fontSize: CGFloat = 14
  var focusToken = 0
  var reload: [Side: Int] = [:]
  @ObservationIgnored var keys: JSValue?
  @ObservationIgnored var rendererLocations: [URL: URL] = [:]

  private var opening: String?
  private var reporting = false
  private var activeRequest = false
  private var keyWindow = false
  private var catalog: Task<Void, Never>?

  var showingWorkers: Bool { renderer == nil && browserID == nil }
  var pane: Pane? { showingWorkers ? (side == .right ? right : left) : nil }
  var worker: Worker? { board?.worker(pane?.workerID) }
  var canSplit: Bool { right != nil || worker?.panels.isEmpty == false }
  var online: Bool { tower != nil && board != nil && disconnected == nil }

  override init() {
    super.init()
    browser.onChange = { [weak self] show in
      guard let self else { return }
      tabs = browser.list
      if let show {
        showBrowserTab(show)
      } else if let id = browserID, browser.tabs[id] == nil {
        returnFromBrowser()
      }
      if pinByTab.keys.contains(where: { self.browser.tabs[$0] == nil }) {
        pinByTab = pinByTab.filter { self.browser.tabs[$0.key] != nil }
      }
    }
  }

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
          } else if let left, let card = next.worker(left.workerID),
                    !card.offers(left.view) || companion.map({ !card.offers($0) }) == true {
            follow(card)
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

  func openRenderer(_ name: String) {
    search = false
    browserID = nil
    renderer = name
    reportSelection()
    focusToken += 1
  }

  func backToWorkers() {
    browserID = nil
    renderer = nil
    focus(side)
    focusToken += 1
  }

  func reloadCurrent() {
    if let id = browserID { browser.tabs[id]?.go("reload") }
    else if renderer != nil { rendererReload += 1 }
    else { reload[side, default: 0] += 1 }
  }

  func showBrowserTab(_ id: String) {
    guard let tab = browser.tabs[id] else { return }
    search = false
    browserID = id
    reportSelection()
    focusToken += 1
    if tab.web.url == nil { addressToken += 1 }
  }

  func returnFromBrowser() {
    if let renderer { openRenderer(renderer) }
    else { backToWorkers() }
  }

  func activate(_ active: Bool) {
    keyWindow = active
    if active { acted() }
  }

  func acted() {
    guard showingWorkers, keyWindow, let tower, online, board?.active != viewer, !activeRequest else { return }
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
    guard showingWorkers, next == .left || right != nil else { return }
    side = next
    acted()
    reportSelection()
  }

  func focusOtherPane() {
    guard showingWorkers, right != nil else { return }
    search = false
    focus(side == .left ? .right : .left)
    focusToken += 1
  }

  // Carry the split to a new worker if possible. A view supplied by an extension can
  // be available on just one floor or only while a worker has something to show.
  private func follow(_ card: Worker) {
    var primary = card.initialView
    if let old = left, let other = companion {
      primary = card.offers(old.view) ? old.view : card.companion(to: other) ?? terminal
      companion = other != primary && card.offers(other) ? other : card.companion(to: primary)
      if companion == nil { side = .left }
    }
    left = Pane(card.id, primary)
  }

  func select(_ card: Worker) {
    if left?.workerID != card.id { follow(card) }
    search = false
    focus(side)
    focusToken += 1
  }

  func tab(_ name: String) { show(name, in: side) }

  func show(_ view: String, in target: Side) {
    guard let worker, worker.offers(view) else { return }
    search = false
    // A shortcut for a view that's already open moves focus, preserving its state.
    if left?.view == view { focus(.left) }
    else if companion == view { focus(.right) }
    else {
      if target == .right { companion = view }
      else { left = Pane(worker.id, view) }
      focus(target)
    }
    focusToken += 1
  }

  func split() {
    if right != nil { return close(.right) }
    guard let worker, let left else { return }
    companion = worker.companion(to: left.view)
  }

  func close(_ closing: Side) {
    guard let right else { return }
    if closing == .left { left = right }
    companion = nil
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
    query = ""
    if let card = board?.worker(id) { select(card) }
    else { opening = id }
  }
}
