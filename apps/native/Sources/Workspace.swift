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

/** Fold the stream and changes to the viewer's layout in order, off the UI thread. Reuse the
 * held snapshot when the viewer pins an action, even when the Tower is completely idle. */
actor BoardReader {
  private let read: JSValue
  private var previous: String?
  private let receive: @MainActor (Board) -> Void

  init(viewer: String, receive: @escaping @MainActor (Board) -> Void) throws {
    self.receive = receive
    read = try Core.make("boardReader", arguments: [viewer])
  }

  func layout(_ json: String) async throws { try await project([NSNull(), json]) }

  /** The new-worker sheet on a floor, from the snapshot this connection holds and the shared form. */
  func spawn(_ floor: String, _ form: SpawnSheet.Form?) throws -> SpawnSheet {
    let given: Any = try form.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? NSNull()
    guard let value = read.invokeMethod("spawn", withArguments: [floor, given]), read.context.exception == nil,
          let json = value.toString() else { throw Core.failure(read.context) }
    let data = Data(json.utf8)
    if let gone = try? JSONDecoder().decode(SpawnSheet.Gone.self, from: data) { throw Problem(gone.gone) }
    return try JSONDecoder().decode(SpawnSheet.self, from: data)
  }

  /**
   * The sheet's sources in the core read and write through this window's Tower: each call runs here and answers the
   * JS promise waiting on it, on this actor, which owns the context.
   */
  func serve(_ tower: Tower, titled: @escaping @MainActor () -> Void) {
    let context = read.context!
    let call: @convention(block) (String, String, JSValue, JSValue) -> Void = { [weak self] verb, body, ok, fail in
      Task {
        do { await self?.settle(ok, [String(decoding: try await tower.postJSON(verb, Data(body.utf8)), as: UTF8.self)]) }
        catch { await self?.settle(fail, Self.failure(error)) }
      }
    }
    let text: @convention(block) (String, JSValue, JSValue) -> Void = { [weak self] path, ok, fail in
      Task {
        do { await self?.settle(ok, [try await tower.text(path)]) }
        catch { await self?.settle(fail, Self.failure(error)) }
      }
    }
    let changed: @convention(block) () -> Void = { Task { @MainActor in titled() } }
    let io = JSValue(newObjectIn: context)!
    io.setObject(call, forKeyedSubscript: "call" as NSString)
    io.setObject(text, forKeyedSubscript: "text" as NSString)
    io.setObject(changed, forKeyedSubscript: "titled" as NSString)
    read.invokeMethod("serve", withArguments: [io])
  }

  private static func failure(_ error: Error) -> [Any] {
    [error.localizedDescription, (error as? Refusal)?.code ?? ""]
  }

  private func settle(_ callback: JSValue, _ arguments: [Any]) {
    callback.call(withArguments: arguments)
  }

  /** Runs a step of the sheet's sources in the core and waits for the JSON it answers. */
  private func awaiting(_ method: String, _ arguments: [Any]) async throws -> Data {
    guard let promise = read.invokeMethod(method, withArguments: arguments), read.context.exception == nil else { throw Core.failure(read.context) }
    let context = read.context!
    let json: String = try await withCheckedThrowingContinuation { continuation in
      let ok: @convention(block) (JSValue) -> Void = { continuation.resume(returning: $0.toString() ?? "null") }
      let fail: @convention(block) (JSValue) -> Void = { error in
        continuation.resume(throwing: Problem(error.forProperty("message")?.toString() ?? error.toString() ?? "A step of the new-worker sheet failed."))
      }
      promise.invokeMethod("then", withArguments: [JSValue(object: ok, in: context)!, JSValue(object: fail, in: context)!])
    }
    return Data(json.utf8)
  }

  /** The sheet opens on nothing. */
  func forgetSource() { read.invokeMethod("forgetSource", withArguments: []) }

  /** The sheet on the kept item `subject`: its text, or why not, and what became of what was typed. */
  func openSource(_ floor: String, _ subject: String, typed: String) async throws -> SpawnSheet.Opened {
    try JSONDecoder().decode(SpawnSheet.Opened.self, from: await awaiting("openSource", [floor, subject, typed]))
  }

  /** The sheet closed unsent: its words handed to `spawn/unsent`, and what became of them. */
  func keepUnsent(_ floor: String, _ text: String) async throws -> SpawnSheet.Handed {
    try JSONDecoder().decode(SpawnSheet.Handed.self, from: await awaiting("keepUnsent", [floor, text]))
  }

  /** Where the next-wait key goes from the worker `here`, by the round this window is on. */
  func next(from here: String?) throws -> Board.Step {
    guard let value = read.invokeMethod("next", withArguments: [here ?? NSNull()]), read.context.exception == nil,
          let json = value.toString() else { throw Core.failure(read.context) }
    return try JSONDecoder().decode(Board.Step.self, from: Data(json.utf8))
  }

  /** The call marking the worker `id` seen; nil when it holds no answer the user hasn't seen. */
  func seen(_ id: String) throws -> Board.Call? {
    guard let value = read.invokeMethod("seen", withArguments: [id]), read.context.exception == nil else { throw Core.failure(read.context) }
    guard !value.isNull, let json = value.toString() else { return nil }
    return try JSONDecoder().decode(Board.Call.self, from: Data(json.utf8))
  }

  func follow(_ stream: Events) async throws {
    defer { stream.close() }
    for try await line in stream.lines {
      try Task.checkCancellation()
      try await project([String(decoding: line, as: UTF8.self)])
    }
  }

  private func project(_ inputs: [Any]) async throws {
    guard let value = read.call(withArguments: inputs), read.context.exception == nil else { throw Core.failure(read.context) }
    guard !value.isNull, let json = value.toString(), json != previous else { return }
    previous = json
    let board = try JSONDecoder().decode(Board.self, from: Data(json.utf8))
    await receive(board)
  }
}

/** A window owns navigation and selection. Sessions and their screens survive the window. */
@MainActor @Observable
final class Workspace: NSObject {
  let viewer = UUID().uuidString
  @ObservationIgnored weak var window: NSWindow?
  var tower: Tower?
  var board: Board?
  private(set) var store: ViewerStore?
  @ObservationIgnored private var reader: BoardReader?
  var confirmation: WorkerRequest?
  var settings: SettingsPage?
  var floorReview: FloorReview?
  var origins: [String: String] = [:]
  var extensionConfirmation: ExtensionRequest?
  var runningExtension = false
  var command: CommandHost?
  /** Words to read, such as a tidy's report or an extension's message: a bar that stays until dismissed. */
  var notice: String?
  /** A few words on what just happened, out of sight otherwise: the toast under the toolbar (`toast(_:)`). */
  var told: Told?
  var shellID: String?
  var shellFocused = false
  var openingShell = false
  private(set) var runningAction = false
  var newWorkerFloor: String?
  var renderers: [Renderer] = []
  private(set) var renderer: String?
  private(set) var rendererReload = 0
  var dockVisible = true
  let browser = Browser()
  let tabIcons: TabIcons
  let webExtensions = browserExtensionHost()
  private(set) var tabs: [TabInfo] = []
  private(set) var browserID: String? {
    didSet { webExtensions?.update(browser, tabs: tabs, selected: browserID) }
  }
  var addressToken = 0
  var pinByTab: [String: String] = [:]
  /** The worker each browser tab opened from a worker belongs to. A tab with no owner on the board is the dock's. */
  var browserOwner: [String: String] = [:]
  /** The worker the tab being opened right now belongs to. */
  @ObservationIgnored var adopting: String?
  @ObservationIgnored var knownTabs = Set<String>()
  var savingPins = false
  var windowPins: [TabPin] = []
  var disconnected: String?
  var issue: String?
  var reconnect = 0
  // A split has one worker. Only its view can differ on the other side.
  private(set) var left: Pane?
  private var companion: String?
  let editors = SourceEditors()
  var webChanges = false
  var right: Pane? {
    guard let left, let companion else { return nil }
    return Pane(left.workerID, companion)
  }
  private(set) var side = Side.left
  private(set) var closedShowings = Set<String>()
  /** Every showing a board has held since the app connected; `nil` until the first board primes it. */
  @ObservationIgnored private var seenShowings: Set<String>?
  private var underneath: [Side: String] = [:]
  var sidebar = true
  var sidebarWidth: CGFloat = 312
  var query = ""
  var inbox = true
  var search = false
  var creating = false
  /** Bumped as a kept item's title arrives, so an open sheet lists it. */
  var itemTitles = 0
  var focusToken = 0
  var reload: [Side: Int] = [:]
  @ObservationIgnored var keys: JSValue?
  /** Each bound command's chords in words (`keyLabels` in core.ts), for hints and tips. */
  var keyLabels: [String: String] = [:]
  @ObservationIgnored var rendererLocations: [URL: URL] = [:]

  private var opening: String?
  private var reporting = false
  private var activeRequest = false
  private var keyWindow = false
  private var catalog: Task<Void, Never>?

  var showingWorkers: Bool { renderer == nil && browserID == nil }
  var pane: Pane? { showingWorkers ? (side == .right ? right : left) : nil }
  var worker: Worker? { board?.worker(pane?.workerID) }
  var currentShowing: Showing? { worker?.showing(pane?.view) }
  var canSplit: Bool { right != nil || worker?.companion(to: terminal) != nil }
  var online: Bool { tower != nil && board != nil && disconnected == nil }

  override init() {
    tabIcons = TabIcons(browser)
    super.init()
    browser.onCommandClick = { [weak self] url in self?.openExternal(url) }
    browser.onUserDownload = { [weak self] web, response, file in
      guard #available(macOS 15.4, *), let self, let host = webExtensions as? WebExtensions,
            let id = browserID, browser.tabs[id]?.web === web, settings == nil, window?.attachedSheet == nil,
            file.pathExtension.lowercased() == "crx" || response.mimeType == "application/x-chrome-extension",
            let source = response.url, let domain = source.host, source.scheme == "https" ||
              (source.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(domain)) else { return }
      host.pending = .download(file, from: domain)
      settings = .browser
    }
    browser.onConfigure = { [weak self] _, configuration in
      self?.tabIcons.configure(configuration)
      self?.webExtensions?.configure(configuration)
    }
    browser.onChange = { [weak self] show in
      guard let self else { return }
      let previous = tabs.count
      tabs = browser.list
      if tabs.count < previous { tabIcons.changed(tabs) }
      adoptNewTabs()
      leaveClosedWorkerTabs()
      if let show {
        showBrowserTab(show)
      } else if let id = browserID, browser.tabs[id] == nil {
        returnFromBrowser()
      } else {
        webExtensions?.update(browser, tabs: tabs, selected: browserID)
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
          store = nil
          confirmation = nil
          extensionConfirmation = nil
          command?.cancel()
          tower = address
        }
        let feed = try BoardReader(viewer: viewer) { [weak self] next in
          guard let self, !Task.isCancelled else { return }
          let first = board == nil || disconnected != nil
          let refresh = first || board?.extensions != next.extensions
          if board?.keys != next.keys {
            do {
              keys = try Core.make("keyReader", arguments: [next.keys])
              let labels = try Core.make("keyLabels", arguments: [next.keys]).forProperty("json").toString() ?? "{}"
              keyLabels = try JSONDecoder().decode([String: String].self, from: Data(labels.utf8))
            }
            catch { issue = error.localizedDescription }
          }
          let previous = board?.worker(left?.workerID)
          if let id = shellID, board?.shells.contains(where: { $0.id == id }) == true,
             !next.shells.contains(where: { $0.id == id }) { hideShell() }
          disconnected = nil
          let fresh = newShowings(in: next)
          board = next
          if store == nil { store = ViewerStore.at(address.home) }
          if refresh { refreshRenderers() }
          if let created = next.worker(opening) {
            opening = nil
            select(created)
          } else if left == nil, let first = next.workers.first(where: \.live) ?? next.workers.first {
            select(first)
          } else if let left, let card = next.worker(left.workerID) {
            if previous?.shown != card.shown { updateShowings(from: previous, to: card) }
            if let primary = self.left, !offers(card, primary.view) || companion.map({ !self.offers(card, $0) }) == true {
              follow(card)
            }
            if showingWorkers, let latest = card.shown.first(where: { fresh.contains($0.id) }) {
              bringForward(latest, of: card)
            }
          }
          if next.active == nil && keyWindow { acted() }
          reportSelection()
          markSeen()
        }
        await feed.serve(address, titled: { [weak self] in self?.itemTitles += 1 })
        reader = feed
        defer { reader = nil }
        if let layout = store?.layout { try await feed.layout(layout) }
        try await feed.follow(address.moves(viewer: viewer))
      } catch {
        guard !Task.isCancelled else { break }
        disconnected = error.localizedDescription
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  func applyLayout(_ value: String) async {
    do { try await reader?.layout(value) }
    catch { issue = error.localizedDescription }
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

  /** Native controls hand a page-specific destination to the existing full-window renderer. */
  func openPage(_ hash: String) {
    guard let tower else { return }
    let base = tower.renderer("page")
    guard hash.hasPrefix("#"), let url = URL(string: hash, relativeTo: base) else {
      toast("No view is available for this item.")
      return
    }
    rendererLocations[base] = url.absoluteURL
    if renderer == "page" { rendererReload += 1 }
    openRenderer("page")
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
    else if let page = paneTab { page.go("reload") }
    else if let currentFiles { currentFiles.reload() }
    else { reload[side, default: 0] += 1 }
  }

  func showBrowserTab(_ id: String) {
    guard let tab = browser.tabs[id] else { return }
    if let owner = owner(of: id) { return showWorkerTab(id, of: owner) }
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
    if active { acted(); markSeen() }
  }

  /** Marks the worker in view seen on every device while the board holds an answer of it the user hasn't seen, as the
   * Tower page does: opening it, or having it open in the window being used as its answer comes. */
  private func markSeen() {
    guard showingWorkers, keyWindow, online, let tower, let reader, let id = pane?.workerID else { return }
    Task {
      do {
        if let call = try await reader.seen(id) { try await tower.postJSON(call.route, Data(call.body.utf8)) }
      } catch { if online { toast(error.localizedDescription) } }
    }
  }

  func nextWait() {
    guard let reader, online else { return }
    Task {
      do {
        let step = try await reader.next(from: pane?.workerID)
        if let none = step.none { toast(none) } else { go(worker: step.worker, hash: step.hash) }
      } catch { issue = error.localizedDescription }
    }
  }

  /** Goes to what waits: its worker, or the page an ask opens. */
  func go(worker id: String?, hash: String?) {
    if let hash { return openPage(hash) }
    guard let id else { return }
    guard let card = board?.worker(id) else { return toast("This worker has left the board.") }
    if !showingWorkers { backToWorkers() }
    select(card)
  }

  func dismiss(_ wait: Board.Wait) {
    guard let tower, online else { return }
    Task {
      do { try await tower.dismiss(wait) }
      catch { issue = error.localizedDescription }
    }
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
    shellFocused = false
    side = next
    acted()
    reportSelection()
    markSeen()
  }

  func focusOtherPane() {
    guard showingWorkers, right != nil else { return }
    search = false
    focus(opposite)
    focusToken += 1
  }

  // Carry the split to a new worker if possible. A view supplied by an extension can
  // be available on just one floor or only while a worker has something to show.
  private func follow(_ card: Worker) {
    if card.id != left?.workerID { shellID = nil }
    underneath.removeAll()
    var primary = card.initialView
    if let old = left, let other = companion {
      primary = offers(card, old.view) ? old.view : card.companion(to: other) ?? terminal
      companion = other != primary && offers(card, other) ? other : card.companion(to: primary)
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

  var opposite: Side { side == .left ? .right : .left }

  // File tabs and shortcuts share a destination. A pane's own controls always address that pane.
  var tabSide: Side { right != nil && pane?.view == terminal ? opposite : side }
  func tab(_ name: String) { show(name, in: tabSide) }

  func show(_ view: String, in target: Side) {
    guard let worker, offers(worker, view) else { return }
    search = false
    closedShowings.remove(view)
    // A shortcut for a view that's already open moves focus, preserving its state.
    if left?.view == view { focus(.left) }
    else if companion == view { focus(.right) }
    else {
      place(view, in: target, of: worker)
      focus(target)
    }
    focusToken += 1
  }

  private func place(_ view: String, in target: Side, of worker: Worker) {
    let previous = target == .left ? left?.view : companion
    if !transient(view, of: worker) { underneath[target] = nil }
    else if let previous, !transient(previous, of: worker) { underneath[target] = previous }
    if target == .right { companion = view }
    else { left = Pane(worker.id, view) }
  }

  /** The showings in `board` no earlier board held. The first board only primes, so connecting opens nothing. */
  private func newShowings(in board: Board) -> Set<String> {
    let ids = Set(board.workers.flatMap { $0.shown.map(\.id) })
    defer { seenShowings = (seenShowings ?? []).union(ids) }
    guard let seenShowings else { return [] }
    return ids.subtracting(seenShowings)
  }

  // The web page displays a showing in its main pane as it arrives, while its worker is
  // the one open, a file shown again included. Here it takes the pane file tabs open in.
  // A split keeps the keyboard in the pane it was in: the other pane stays in view.
  private func bringForward(_ item: Showing, of worker: Worker) {
    closedShowings.remove(item.id)
    guard left?.view != item.id, companion != item.id else { return }
    let target = tabSide
    place(item.id, in: target, of: worker)
    if target == side { focusToken += 1 }
  }

  /** A worker's browser tab opens in its worker, where its file tabs do, with the same focus rule as a new showing. */
  func showWorkerTab(_ id: String, of owner: String) {
    guard let card = board?.worker(owner) else { return }
    if left?.workerID != owner { select(card) }
    if !showingWorkers { backToWorkers() }
    guard let worker else { return }
    let view = browserView + id
    search = false
    if left?.view == view { return focus(.left) }
    if companion == view { return focus(.right) }
    let target = tabSide
    place(view, in: target, of: worker)
    if target == side { focusToken += 1 }
  }

  func split() {
    if right != nil { return close(.right) }
    guard let worker, let left else { return }
    companion = worker.companion(to: left.view)
  }

  func close(_ closing: Side) {
    guard let right else { return }
    if closing == .left {
      left = right
      underneath[.left] = underneath[.right]
    }
    underneath[.right] = nil
    companion = nil
    focus(.left)
    focusToken += 1
  }

  // The bridge replaces an older showing of the same path. Follow an open file
  // to its new subject, including when that pane is behind another renderer.
  private func updateShowings(from previous: Worker?, to card: Worker) {
    guard let previous else { return }
    for old in previous.shown where card.showing(old.id) == nil {
      closedShowings.remove(old.id)
      guard let next = card.shown.first(where: { $0.target == old.target }) else { continue }
      if left?.view == old.id { left = Pane(card.id, next.id) }
      if companion == old.id { companion = next.id }
    }
  }

  func openLatest(_ card: Worker) {
    guard let latest = card.shown.first else { return }
    if card.id != worker?.id { select(card) }
    tab(latest.id)
  }

  func closeShowing(_ item: Showing) {
    closedShowings.insert(item.id)
    leave(item.id)
  }

  /** Puts the view under `view` back in whichever pane shows it: a file or browser tab closing or moving away. */
  func leave(_ view: String) {
    guard let worker, left?.view == view || companion == view else { return }
    let target: Side = left?.view == view ? .left : .right
    let focused = side
    let other = target == .left ? companion : left?.view
    if let last = underneath[target], offers(worker, last), last != other {
      show(last, in: target)
      if focused != target { focus(focused) }
    } else if companion != nil {
      close(target)
    } else {
      tab(worker.initialView)
    }
  }

  func openInBrowser(_ item: Showing) {
    guard let tower, let url = URL(string: item.href, relativeTo: tower.home)?.absoluteURL else { return }
    if let id = worker?.id { openLink(url, modifiers: NSApp.currentEvent?.modifierFlags ?? [], from: id) }
    else { openLink(url) }
  }

  /** SwiftUI controls activate during the mouse event. SwiftTerm supplies its own event. */
  var commandClick: Bool { NSApp.currentEvent?.modifierFlags.contains(.command) == true }

  func openLink(_ url: URL) {
    openLink(url, modifiers: NSApp.currentEvent?.modifierFlags ?? [])
  }

  func openLink(_ url: URL, modifiers: NSEvent.ModifierFlags) {
    if modifiers.contains(.command) { openExternal(url) }
    else { browser.open(url) }
  }

  /** A link from inside a worker's views opens as that worker's tab. ⌘ still sends it to the default browser. */
  func openLink(_ url: URL, modifiers: NSEvent.ModifierFlags, from workerID: String) {
    if modifiers.contains(.command) { openExternal(url) }
    else { openWorkerTab(url, for: workerID) }
  }

  func openExternal(_ url: URL) {
    guard ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else { return }
    if !NSWorkspace.shared.open(url) { issue = "Couldn’t open this link in the default browser." }
  }

  func fileAction(_ action: String, on item: Showing) {
    if item.kind == .file { openPath(action, path: item.target) }
  }

  func openPath(_ action: String, path: String) {
    guard let tower else { return }
    Task {
      do { try await tower.post(action, ["path": path]) }
      catch { issue = error.localizedDescription }
    }
  }

  var canManageWorkers: Bool { online && board?.problem == nil && !runningAction }

  func request(_ action: Worker.Action, on card: Worker) {
    let request = WorkerRequest(workerID: card.id, action: action)
    if action.ask == nil { run(request) }
    else { confirmation = request }
  }

  func run(_ request: WorkerRequest) {
    guard canManageWorkers, let tower else { return }
    // Check the full offer again. A confirmation for one crew cannot authorize a different one.
    guard board?.worker(request.workerID)?.actions.contains(request.action) == true else {
      issue = "This worker’s status or crew changed. Open its menu again to review the new action."
      return
    }
    runningAction = true
    Task {
      defer { runningAction = false }
      do {
        for call in request.action.calls {
          let data = try await tower.post(call.route, call.body)
          if call.route == "resume" { try selectArriving(data) }
        }
      } catch { issue = error.localizedDescription }
    }
  }

  /** The sheet as the shared form draws it on `floor`, `form` fitted to it; nil `form` opens it fresh. */
  func spawnSheet(floor: String, form: SpawnSheet.Form?) async throws -> SpawnSheet {
    guard let reader, online else { throw Problem("Reconnect to Tower before starting a worker.") }
    return try await reader.spawn(floor, form)
  }

  /** Toasts `text`, in place of any toast showing; told again, it shows anew. */
  func toast(_ text: String) { told = Told(text: text) }

  /** Sends the exact call the shared form built, then follows the worker in: its arrival is the confirmation, and its
   * terminal's footer says where it works. */
  func start(_ request: SpawnSheet.Request) async throws {
    guard let tower, let reader, online else { throw Problem("Reconnect to Tower before starting a worker.") }
    let reply = try await tower.postJSON(request.route, Data(request.body.utf8))
    try selectArriving(reply)
    creating = false
    // The spawn named what the sheet was open on: what becomes of it is its keeper's, as drafts deletes a draft taken.
    await reader.forgetSource()
  }

  /** The sheet opens on nothing. */
  func forgetSource() async { await reader?.forgetSource() }

  /** The sheet on a kept item, what was typed handed over first as closing the sheet would hand it. */
  func openSource(floor: String, subject: String, typed: String) async throws -> SpawnSheet.Opened {
    guard let reader, online else { throw Problem("Reconnect to Tower before opening a kept item.") }
    let opened = try await reader.openSource(floor, subject, typed: typed)
    if let said = opened.said, !said.isEmpty { toast(said.joined(separator: " · ")) }
    return opened
  }

  /**
   * The words the sheet closed on without starting a worker, handed to whatever extensions keep them (`spawn/unsent`),
   * as the page's form hands them: what each did is toasted. Answers why they were kept nowhere when every keeper failed
   * or the tower can't be reached, for the sheet to stay open on them once.
   */
  func keepUnsent(floor: String, text: String) async -> String? {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    guard let reader, online else { return "Your prompt was not kept: reconnect to Tower first." }
    do {
      let handed = try await reader.keepUnsent(floor, text)
      if let said = handed.said, !said.isEmpty { toast(said.joined(separator: " · ")) }
      return handed.unkept
    } catch { return "Your prompt was not kept: \(error.localizedDescription)" }
  }

  func selectArriving(_ data: Data) throws {
    struct Spawned: Decodable { let id: String }
    let id = try JSONDecoder().decode(Spawned.self, from: data).id
    query = ""
    if let card = board?.worker(id) { select(card) }
    else { opening = id }
  }
}

struct WorkerRequest {
  let workerID: String
  let action: Worker.Action

  var title: String { action.ask?.components(separatedBy: "\n\n").first ?? action.label }
  var detail: String { action.ask?.components(separatedBy: "\n\n").dropFirst().joined(separator: "\n\n") ?? action.hint }
}
