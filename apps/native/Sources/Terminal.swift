import AppKit
import JavaScriptCore
import SwiftTerm
import SwiftUI

private struct MuxLine: Decodable {
  let id, key: String?
  let data: Message?

  struct Message: Decodable {
    enum Kind: String, Decodable { case snapshot, o, r, x, error }
    let t: Kind
    let data, size, message: String?
    let cols, rows, terminals: Int?
    let exited: Bool?
  }
}

final class RuntimeView: TerminalView {
  var press: (() -> Void)?
  private(set) var linkModifiers: NSEvent.ModifierFlags = []
  private var capturingPress = false
  private var pressBytes: [UInt8] = []

  override func mouseDown(with event: NSEvent) {
    pressBytes.removeAll()
    // A Command-click in a watching window must leave the other window's grid alone.
    if !event.modifierFlags.contains(.command) { press?() }
    capturingPress = currentMouseMode != .off
    defer { capturingPress = false }
    super.mouseDown(with: event)
  }

  // SwiftTerm recognizes a link on mouse-up, after producing the mouse-down report.
  // Catch the report before SwiftTerm dispatches it to the delegate asynchronously.
  // Other threads can be answering the PTY at the same time and always pass through.
  nonisolated override func send(source: SwiftTerm.Terminal, data: ArraySlice<UInt8>) {
    if Thread.isMainThread, MainActor.assumeIsolated({
      guard capturingPress else { return false }
      pressBytes.append(contentsOf: data)
      return true
    }) { return }
    super.send(source: source, data: data)
  }

  func discardPress() { pressBytes.removeAll() }

  func flushPress() {
    guard !pressBytes.isEmpty else { return }
    let bytes = pressBytes
    pressBytes = []
    terminalDelegate?.send(source: self, data: bytes[...])
  }

  override func mouseDragged(with event: NSEvent) {
    flushPress()
    super.mouseDragged(with: event)
  }

  override func mouseUp(with event: NSEvent) {
    linkModifiers = event.modifierFlags
    capturingPress = !pressBytes.isEmpty
    super.mouseUp(with: event)
    capturingPress = false
    linkModifiers = []
    flushPress()
  }

  override func paste(_ sender: Any) {
    press?()
    super.paste(sender)
  }
}

let enamel = NSColor(srgbRed: 0.098, green: 0.11, blue: 0.14, alpha: 1)

struct TerminalStatus {
  let text: String
  var takeControl: (() -> Void)?
}

enum TerminalTopic {
  case worker(String)
  case shell(String, history: Int)

  var id: String {
    switch self { case .worker(let id), .shell(let id, _): id }
  }
  var path: String {
    switch self { case .worker: "terminal/" + id; case .shell: "shell/" + id }
  }
  var prefix: String {
    switch self { case .worker: ""; case .shell: "shell/" }
  }
  var history: Int {
    switch self { case .worker: 0; case .shell(_, let lines): lines }
  }

  private static let shellWord = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_@%+=:,./-"))

  /** A runtime can recognize an image when the entire paste is its literal path.
   * In a shell or plain terminal, keep each path a single shell word. */
  fileprivate func droppedPath(_ path: String, bracketed: Bool) -> String {
    if case .worker = self, bracketed { return path }
    if path.unicodeScalars.allSatisfy(Self.shellWord.contains) { return path }
    return "'" + path.replacingOccurrences(of: "'", with: "'\\''", options: .literal) + "'"
  }
}

/** A dropped file, copied through `upload` as the web terminal copies one, so the PTY
 * gets a path its runtime can read. A drop grants its files to this app alone: a
 * screenshot thumbnail lives in the temp folder's `TemporaryItems`, and a file on the
 * Desktop sits behind the user's privacy settings, both "Operation not permitted" to
 * the runtime. The bytes are read while the drop is handled. */
private struct DroppedFile {
  /** `UPLOAD_LIMIT` in src/shared/uploads.ts: checked before a file is read. */
  private static let limit = 20_000_000

  let name: String
  let bytes: Data

  init(_ file: URL) throws {
    let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true, let size = values.fileSize else {
      throw Problem("\(file.lastPathComponent) is a folder or not a regular file. Drop files only.")
    }
    guard size <= Self.limit else {
      throw Problem("\(file.lastPathComponent) is \(size / 1_000_000) MB: the tower takes files up to 20 MB")
    }
    name = file.lastPathComponent
    bytes = try Data(contentsOf: file)
  }

  /** Where the tower copied it. */
  func upload(_ tower: Tower) async throws -> String {
    struct Uploaded: Decodable { let path: String }
    let reply = try await tower.post("upload", ["name": name, "data": bytes.base64EncodedString()])
    return try JSONDecoder().decode(Uploaded.self, from: reply).path
  }
}

/** The host and terms daemons own the PTYs. The surface watches one mux topic at a time. */
final class TerminalSurface: NSView, TerminalViewDelegate {
  private let tower: Tower
  private let topic: TerminalTopic
  private let canvas = NSView()
  private var emulator: RuntimeView?
  private var dispatch: JSValue?
  private var reader: Task<Void, Never>?
  private var writer: Task<Void, Never>?
  private var pendingKeys = ""
  private var monitor: Any?
  private var connected = false
  private let key: (NSEvent) -> KeyAction
  private let openLink: (URL, NSEvent.ModifierFlags) -> Void
  private var font: NSFont = .monospacedSystemFont(ofSize: 13, weight: .regular)
  private var colors = TerminalColors.native
  private var lastSize = CGSize.zero
  private var focused = false
  private var token: Int?
  private let status: (TerminalStatus) -> Void
  private let select: () -> Void
  private let report: (String) -> Void

  override var isFlipped: Bool { true }

  init(tower: Tower, topic: TerminalTopic, key: @escaping (NSEvent) -> KeyAction, status: @escaping (TerminalStatus) -> Void, select: @escaping () -> Void,
       openLink: @escaping (URL, NSEvent.ModifierFlags) -> Void, report: @escaping (String) -> Void) {
    self.tower = tower
    self.topic = topic
    self.key = key
    self.status = status
    self.select = select
    self.openLink = openLink
    self.report = report
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = enamel.cgColor
    layer?.masksToBounds = true
    addSubview(canvas)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

  func update(font: NSFont, colors: TerminalColors, focused: Bool, token: Int) {
    if self.colors != colors {
      self.colors = colors
      layer?.backgroundColor = colors.background.cgColor
      if let emulator { paint(emulator) }
    }
    let focus = focused && (!self.focused || self.token != token)
    if !focused, self.focused, let emulator, window?.firstResponder === emulator {
      window?.makeFirstResponder(nil)
    }
    self.focused = focused
    self.token = token
    if self.font != font {
      self.font = font
      emulator?.font = font
      event(["type": "font"])
    }
    if focus {
      DispatchQueue.main.async { [weak self] in self?.takeFocus() }
    }
  }

  private func takeFocus() {
    if focused, let emulator, let window, window.attachedSheet == nil {
      window.makeFirstResponder(emulator)
    }
  }

  /** Register the full pane, including the unused space beside a scaled watching
   * terminal. A drag hovering over it must never resize the shared PTY. */
  private var dropTarget: RuntimeView? {
    guard connected, registeredDraggedTypes.contains(.fileURL), let window, window.attachedSheet == nil else { return nil }
    return emulator
  }

  private func stopAcceptingFiles() {
    unregisterDraggedTypes()
    layer?.borderWidth = 0
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let accept = dropTarget != nil && sender.draggingSourceOperationMask.contains(.copy)
      && sender.draggingPasteboard.availableType(from: [.fileURL]) != nil
    layer?.borderColor = NSColor.controlAccentColor.cgColor
    layer?.borderWidth = accept ? 2 : 0
    return accept ? .copy : []
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    layer?.borderWidth = 0
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    layer?.borderWidth = 0
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    layer?.borderWidth = 0
    return sender.draggingSourceOperationMask.contains(.copy) && pasteDroppedFiles(sender.draggingPasteboard)
  }

  /** Copy each dropped file and paste the copies' paths separately, just like the
   * web terminal, leaving the clipboard and the user's Return key alone. */
  func pasteDroppedFiles(_ board: NSPasteboard) -> Bool {
    guard let view = dropTarget, let input = view.terminalInputStateSnapshot(),
          let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
          !files.isEmpty else { return false }
    // Read every file here, while handling the drop: its grant is this app's alone.
    let dropped: [DroppedFile]
    do { dropped = try files.map(DroppedFile.init) }
    catch { report(error.localizedDescription); return false }
    view.press?()
    window?.makeFirstResponder(view)
    Task { @MainActor [weak self, tower, topic] in
      do {
        var paths: [String] = []
        for file in dropped { paths.append(try await file.upload(tower)) }
        guard let self, let view = self.dropTarget else { return }
        for (i, path) in paths.enumerated() {
          if i > 0 { view.pasteText(" ") }
          view.pasteText(topic.droppedPath(path, bracketed: input.bracketedPasteMode))
        }
      } catch { self?.report(error.localizedDescription) }
    }
    return true
  }

  override func layout() {
    super.layout()
    guard bounds.width > 24, bounds.height > 24, bounds.size != lastSize else { return }
    lastSize = bounds.size
    if reader == nil { start() }
    // AppKit lays out the pane as it moves. SwiftTerm coalesces live changes once per frame.
    else { event(["type": "settled"]) }
  }

  override func viewDidEndLiveResize() {
    super.viewDidEndLiveResize()
    event(["type": "settled"])
  }

  private func start() {
    // Keyboard input claims the PTY. A focus change or modifier-only shortcut never does.
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] key in
      if let self, let emulator, key.window?.firstResponder === emulator {
        emulator.flushPress()
        select()
        switch self.key(key) {
        case .handled: return nil
        case .send(let bytes):
          event(["type": "pressed"])
          event(["type": "typed", "data": bytes])
          return nil
        case .pass:
          if !key.modifierFlags.contains(.command) { event(["type": "pressed"]) }
        }
      }
      return key
    }
    do { dispatch = try Core.make("terminalReader") }
    catch { return report(error.localizedDescription) }
    reader = Task { [weak self, tower, topic] in
      while !Task.isCancelled {
        do {
          let mux = Events(tower.home.appending(path: "mux"))
          defer { mux.close() }
          for try await bytes in mux.lines {
            try Task.checkCancellation()
            let packet = try JSONDecoder().decode(MuxLine.self, from: bytes)
            if let name = packet.id {
              try await tower.post("mux/watch", ["mux": name, "key": topic.id, "path": topic.path])
            } else if packet.key == topic.id, let message = packet.data {
              try self?.receive(message)
            } else {
              throw Problem("Unexpected message on the terminal stream.")
            }
          }
        } catch {
          guard !Task.isCancelled else { return }
          self?.connected = false
          self?.stopAcceptingFiles()
          self?.status(TerminalStatus(text: "Reconnecting · \(error.localizedDescription)"))
          try? await Task.sleep(for: .seconds(2))
        }
      }
    }
  }

  func close() {
    stopAcceptingFiles()
    flushKeys()
    reader?.cancel()
    emulator?.terminalDelegate = nil
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }

  private func receive(_ message: MuxLine.Message) throws {
    switch message.t {
    case .snapshot:
      guard let cols = message.cols, let rows = message.rows, let data = message.data else { throw Problem("Incomplete terminal snapshot.") }
      let exited: Bool, others: Bool
      switch topic {
      case .worker:
        guard let ended = message.exited, let terminals = message.terminals else { throw Problem("Missing terminal ownership.") }
        exited = ended
        others = terminals > 0
      case .shell:
        exited = false
        others = false
      }
      connected = true
      if exited { stopAcceptingFiles() } else { registerForDraggedTypes([.fileURL]) }
      event(["type": "snapshot", "cols": cols, "rows": rows, "data": data, "exited": exited, "others": others])
    case .o:
      guard let data = message.data, let emulator else { throw Problem("Missing terminal output or snapshot.") }
      emulator.feed(text: data)
    case .r:
      if case .shell = topic, let cols = message.cols, let rows = message.rows {
        event(["type": "resized", "cols": cols, "rows": rows])
        return
      }
      let size = message.size?.split(separator: "x").compactMap { Int($0) }
      guard let size, size.count == 2 else { throw Problem("Invalid terminal dimensions.") }
      event(["type": "resized", "cols": size[0], "rows": size[1]])
    case .x:
      stopAcceptingFiles()
      event(["type": "ended"])
    case .error:
      stopAcceptingFiles()
      report(message.message ?? "Couldn’t attach this terminal.")
      reader?.cancel()
    }
  }

  /** Interpret only the effects returned by the shared term-view machine. */
  private func event(_ input: [String: Any]) {
    guard connected, let dispatch else { return }
    guard let effects = dispatch.call(withArguments: [input]), dispatch.context.exception == nil else {
      return report(Core.failure(dispatch.context).message)
    }
    for index in 0..<Int(effects.forProperty("length").toInt32()) {
      let effect = effects.atIndex(index)!
      func text(_ key: String) -> String { effect.forProperty(key).toString() }
      func number(_ key: String) -> Int { Int(effect.forProperty(key).toInt32()) }
      switch text("type") {
      case "open": open(cols: number("cols"), rows: number("rows"), data: text("data"))
      case "fit":
        guard let emulator else { break }
        fit()
        let grid = emulator.terminalDimensions
        event(["type": "fitted", "cols": grid.cols, "rows": grid.rows, "then": text("then")])
      case "follow": follow(cols: number("cols"), rows: number("rows"))
      case "resize":
        flushKeys()
        write(topic.prefix + "resize", ["id": topic.id, "cols": number("cols"), "rows": number("rows")])
      case "send":
        // A flick can emit many mouse reports on one turn of the main queue.
        // The term-view machine has already decided which bytes may reach the PTY.
        if pendingKeys.isEmpty { DispatchQueue.main.async { [weak self] in self?.flushKeys() } }
        pendingKeys += text("data")
      case "mode":
        let mode = effect.forProperty("mode")!
        switch mode.forProperty("t").toString() {
        case "owning": status(TerminalStatus(text: "\(mode.forProperty("cols").toInt32()) × \(mode.forProperty("rows").toInt32())"))
        case "watching":
          status(TerminalStatus(text: "Watching") { [weak self] in
            self?.select()
            self?.event(["type": "pressed"])
            self?.takeFocus()
          })
        case "exited": status(TerminalStatus(text: "Session ended · Read only"))
        default: report("Unknown terminal mode.")
        }
      default: report("Unknown terminal event \(text("type")).")
      }
    }
  }

  private func flushKeys() {
    guard !pendingKeys.isEmpty else { return }
    write(topic.prefix + "keys", ["id": topic.id, "data": pendingKeys])
    pendingKeys = ""
  }

  /** Preserve the order of keys and resizes, even when the user closes this pane immediately. */
  private func write(_ verb: String, _ body: [String: Any]) {
    writer = Task { [weak self, previous = writer, tower] in
      await previous?.value
      do { try await tower.post(verb, body) }
      catch { self?.report(error.localizedDescription) }
    }
  }


  /** Paints the terminal in this surface's colours: native's own or the drawn theme's. */
  private func paint(_ view: RuntimeView) {
    view.installColors(colors.ansi)
    view.nativeBackgroundColor = colors.background
    view.nativeForegroundColor = colors.foreground
    layer?.backgroundColor = colors.background.cgColor
  }

  private func open(cols: Int, rows: Int, data: String) {
    emulator?.terminalDelegate = nil
    emulator?.removeFromSuperview()
    let view = RuntimeView(frame: bounds, font: font, options: TerminalOptions(cols: cols, rows: rows, scrollback: topic.history))
    paint(view)
    view.caretColor = .systemTeal
    view.selectedTextBackgroundColor = NSColor.systemBlue.withAlphaComponent(0.45)
    view.caretViewTracksFocus = true
    view.linkHighlightMode = .hover
    view.terminalDelegate = self
    view.press = { [weak self] in
      self?.select()
      self?.event(["type": "pressed"])
    }
    emulator = view
    canvas.addSubview(view)
    follow(cols: cols, rows: rows)
    view.feed(text: data)
    takeFocus()
  }

  private func fit() {
    canvas.frame = bounds
    canvas.bounds = bounds
    emulator?.frame = bounds
  }

  /** A spectator sees the host's exact grid. Scale the canvas, never the remote PTY. */
  private func follow(cols: Int, rows: Int) {
    guard let emulator else { return }
    let grid = emulator.terminalDimensions
    let current = emulator.getOptimalFrameSize().size
    let size = CGSize(width: current.width / CGFloat(grid.cols) * CGFloat(cols),
                      height: current.height / CGFloat(grid.rows) * CGFloat(rows))
    let scale = min(1, bounds.width / size.width, bounds.height / size.height)
    canvas.frame = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
    // Reading bounds back through AppKit's scale can lose a fraction of a point.
    // SwiftTerm counts only whole cells. Give it the exact, unscaled rectangle.
    let gridFrame = NSRect(origin: .zero, size: size)
    canvas.bounds = gridFrame
    emulator.frame = gridFrame
  }

  func send(source: TerminalView, data: ArraySlice<UInt8>) {
    guard source === emulator else { return }
    let type = NSApp.currentEvent?.type == .scrollWheel ? "wheeled" : "typed"
    event(["type": type, "data": String(decoding: data, as: UTF8.self)])
  }

  func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
    guard source === emulator, newCols > 0, newRows > 0 else { return }
    event(["type": "grid", "cols": newCols, "rows": newRows])
  }

  func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
    guard let emulator, source === emulator else { return }
    emulator.discardPress()
    guard let url = URL(string: request.link), let scheme = url.scheme?.lowercased(),
          ["http", "https"].contains(scheme) else {
      // Keep SwiftTerm’s modifier requirement and checks for local paths and app URLs.
      if emulator.linkModifiers.contains(.command) { request.openDefault() }
      return
    }
    if request.isAllowedByDefaultPolicy() { openLink(url, emulator.linkModifiers) }
  }
  func setTerminalTitle(source: TerminalView, title: String) {}
  func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  func scrolled(source: TerminalView, position: Double) {}
  func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

struct TerminalPane: NSViewRepresentable {
  let tower: Tower
  let topic: TerminalTopic
  let font: NSFont
  var colors: TerminalColors
  let focused: Bool
  let token: Int
  let key: (NSEvent) -> KeyAction
  let status: (TerminalStatus) -> Void
  let select: () -> Void
  let openLink: (URL, NSEvent.ModifierFlags) -> Void
  let report: (String) -> Void

  func makeNSView(context: Context) -> TerminalSurface {
    TerminalSurface(tower: tower, topic: topic, key: key, status: status, select: select, openLink: openLink, report: report)
  }

  func updateNSView(_ surface: TerminalSurface, context: Context) {
    surface.update(font: font, colors: colors, focused: focused, token: token)
  }

  static func dismantleNSView(_ surface: TerminalSurface, coordinator: ()) { surface.close() }
}
