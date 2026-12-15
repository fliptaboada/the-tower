import AppKit
import Observation

/// Retain one instance per worker checkout in the window. Pane lifetimes do not
/// own documents: text views, selections, scroll positions and undo survive them.
@MainActor @Observable final class WorkerFiles: NSObject {
  let root: String
  private let disk: FilesDisk
  private let originalRoot: String
  private(set) var documents: [FilesDocument] = []
  private(set) var selected: FilesDocument?
  private(set) var folder: String
  private(set) var entries: [FilesEntry] = []
  private(set) var listing = false
  private(set) var opening = false
  var issue: String?
  var showHidden = false
  var filter = ""
  var browserVisible = true
  @ObservationIgnored private var listTask: Task<Void, Never>?
  @ObservationIgnored private var openTask: Task<Void, Never>?

  init(root: String) {
    let disk = FilesDisk(root: root)
    self.disk = disk
    originalRoot = root.hasSuffix("/") && root != "/" ? String(root.dropLast()) : root
    self.root = disk.root
    folder = disk.root
    super.init()
    if !root.hasPrefix("/") || root.utf8.contains(0) {
      issue = "The worker needs an absolute local checkout path."
    } else { browse(self.root) }
  }

  var isDirty: Bool { documents.contains(where: \.isDirty) }
  var visibleEntries: [FilesEntry] {
    entries.filter { (showHidden || !$0.name.hasPrefix(".")) && (filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)) }
  }

  func browse(_ path: String) {
    listTask?.cancel()
    listing = true
    filter = ""
    let disk = disk
    listTask = Task { [weak self] in
      let result = await Task.detached(priority: .userInitiated) { Result { try disk.list(path) } }.value
      guard !Task.isCancelled, let self else { return }
      listing = false
      switch result {
      case .success(let next): folder = path; entries = next
      case .failure(let error): issue = error.localizedDescription
      }
    }
  }

  func up() { if folder != root { browse((folder as NSString).deletingLastPathComponent) } }

  /// Absolute paths in the lexical or canonical checkout are accepted. A line is
  /// one-based, clamped to the document. Already-open documents never reload here.
  func open(_ path: String, line: Int? = nil) {
    openTask?.cancel()
    opening = false
    let path = path == originalRoot ? root : path.hasPrefix(originalRoot + "/") ? root + path.dropFirst(originalRoot.count) : path
    if let document = documents.first(where: { $0.path == path }) {
      select(document, line: line)
      return
    }
    guard documents.count < 12 else {
      issue = "Twelve files are open. Close a tab before opening another file."
      return
    }
    opening = true
    let disk = disk
    openTask = Task { [weak self] in
      let result = await Task.detached(priority: .userInitiated) {
        Result { () -> (FilesSnapshot, FilesText) in
          let snapshot = try disk.read(path)
          return (snapshot, try FilesText(snapshot.bytes))
        }
      }.value
      guard !Task.isCancelled, let self else { return }
      opening = false
      openTask = nil
      switch result {
      case .success(let (snapshot, text)):
        let document = FilesDocument(path: path, snapshot: snapshot, format: text)
        document.editor.saveAction = { [weak self, weak document] in
          guard let self, let document else { return }
          _ = save(document)
        }
        documents.append(document)
        select(document, line: line)
      case .failure(let error): issue = error.localizedDescription
      }
    }
  }

  func select(_ document: FilesDocument, line: Int? = nil) {
    openTask?.cancel()
    opening = false
    issue = nil
    selected = document
    browserVisible = false
    let parent = (document.path as NSString).deletingLastPathComponent
    if parent != folder || listing { browse(parent) }
    if let line { document.go(to: line) }
  }

  func save() { if let selected { _ = save(selected) } }

  @discardableResult private func save(_ document: FilesDocument) -> Bool {
    guard document.isDirty else { return true }
    do {
      let bytes = try document.format.encode(document.editor.string)
      let snapshot = try disk.save(document.path, bytes: bytes, expected: document.snapshot)
      document.snapshot = snapshot
      document.savedText = document.editor.string
      document.changed()
      issue = nil
      return true
    } catch { issue = error.localizedDescription; return false }
  }

  /// Reload is explicit, including for clean buffers. Dirty reloads require consent.
  func reload() {
    guard let document = selected else { browse(folder); return }
    if document.isDirty {
      let alert = NSAlert()
      alert.messageText = "Discard edits and reload \((document.path as NSString).lastPathComponent)?"
      alert.informativeText = "This replaces this buffer and its undo history with the current file on disk."
      alert.addButton(withTitle: "Cancel")
      alert.addButton(withTitle: "Discard and Reload")
      guard alert.runModal() == .alertSecondButtonReturn else { return }
    }
    do {
      let snapshot = try disk.read(document.path)
      let format = try FilesText(snapshot.bytes)
      document.replace(snapshot: snapshot, format: format)
      issue = nil
    } catch { issue = error.localizedDescription }
  }

  func close(_ document: FilesDocument) {
    guard approve([document]) else { return }
    documents.removeAll { $0 === document }
    guard selected === document else { return }
    if let last = documents.last { select(last) }
    else { selected = nil; issue = nil; browserVisible = true }
  }

  /// Call for every retained WorkerFiles before closing the window (and quitting).
  /// Cancel or a failed/conflicted save refuses closure. Discard only applies to a
  /// successful close; a later cancellation leaves every buffer intact.
  func canClose() -> Bool { approve(documents.filter(\.isDirty)) }

  private func approve(_ documents: [FilesDocument]) -> Bool {
    let dirty = documents.filter(\.isDirty)
    guard !dirty.isEmpty else { return true }
    let alert = NSAlert()
    alert.messageText = dirty.count == 1 ? "Save changes to \((dirty[0].path as NSString).lastPathComponent)?" : "Save changes to \(dirty.count) files?"
    alert.informativeText = dirty.map(\.path).joined(separator: "\n") + "\n\nYour unsaved edits will be lost if you discard them."
    alert.addButton(withTitle: dirty.count == 1 ? "Save" : "Save All")
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Discard")
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      for document in dirty where !save(document) {
        let failure = NSAlert()
        failure.messageText = "The file could not be saved"
        failure.informativeText = issue ?? "Keep the window open and try again."
        failure.runModal()
        return false
      }
      return true
    case .alertThirdButtonReturn: return true
    default: return false
    }
  }
}

@MainActor @Observable final class FilesDocument: NSObject, NSTextViewDelegate, Identifiable {
  nonisolated let path: String
  nonisolated var id: String { path }
  var snapshot: FilesSnapshot
  var format: FilesText
  var savedText: String
  private(set) var isDirty = false
  private(set) var position = "Ln 1, Col 1"
  @ObservationIgnored private var lineStarts = [0]
  @ObservationIgnored private let history = UndoManager()
  @ObservationIgnored let editor: FilesTextView
  @ObservationIgnored let scroll: NSScrollView

  init(path: String, snapshot: FilesSnapshot, format: FilesText) {
    self.path = path
    self.snapshot = snapshot
    self.format = format
    savedText = format.text
    editor = FilesTextView(frame: .zero)
    scroll = FilesScrollView(frame: .zero)
    super.init()
    editor.isRichText = false
    editor.importsGraphics = false
    editor.allowsUndo = true
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isContinuousSpellCheckingEnabled = false
    editor.isGrammarCheckingEnabled = false
    editor.isAutomaticLinkDetectionEnabled = false
    editor.usesFindBar = true
    editor.isIncrementalSearchingEnabled = true
    editor.textContainerInset = NSSize(width: 14, height: 12)
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = true
    editor.autoresizingMask = [.width]
    editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.containerSize = editor.maxSize
    editor.textContainer?.widthTracksTextView = false
    editor.string = format.text
    editor.delegate = self
    editor.setAccessibilityLabel("Code editor: \((path as NSString).lastPathComponent)")
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.documentView = editor
    NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: .NSUndoManagerDidUndoChange, object: history)
    NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: .NSUndoManagerDidRedoChange, object: history)
    indexLines()
    scroll.verticalRulerView = FilesGutter(document: self)
    scroll.hasVerticalRuler = true
    scroll.hasHorizontalRuler = false
    scroll.rulersVisible = true
  }

  func undoManager(for view: NSTextView) -> UndoManager? { history }

  @objc private func historyChanged() { changed(); indexLines(); updatePosition() }
  func changed() { isDirty = editor.string != savedText }
  func textDidChange(_ notification: Notification) { changed(); indexLines(); updatePosition() }
  func textViewDidChangeSelection(_ notification: Notification) { updatePosition() }

  private func indexLines() {
    lineStarts = [0]
    for (offset, unit) in editor.string.utf16.enumerated() where unit == 10 {
      lineStarts.append(offset + 1)
    }
    (scroll.verticalRulerView as? FilesGutter)?.refresh()
  }

  var lineCount: Int { lineStarts.count }

  func lineNumber(at location: Int) -> Int {
    var lower = 0
    var upper = lineStarts.count
    while lower + 1 < upper {
      let middle = (lower + upper) / 2
      if lineStarts[middle] <= location { lower = middle } else { upper = middle }
    }
    return lower + 1
  }

  private func updatePosition() {
    let location = editor.selectedRange().location
    let line = lineNumber(at: location)
    position = "Ln \(line), Col \(location - lineStarts[line - 1] + 1)"
    scroll.verticalRulerView?.needsDisplay = true
  }

  func go(to line: Int) {
    let location = lineStarts[max(0, min(max(1, line) - 1, lineStarts.count - 1))]
    editor.setSelectedRange(NSRange(location: location, length: 0))
    editor.pendingLineReveal = editor.selectedRange()
    scroll.needsLayout = true
  }

  func replace(snapshot: FilesSnapshot, format: FilesText) {
    self.snapshot = snapshot
    self.format = format
    savedText = format.text
    let selection = editor.selectedRange()
    editor.string = format.text
    editor.undoManager?.removeAllActions()
    editor.setSelectedRange(NSRange(location: min(selection.location, (format.text as NSString).length), length: 0))
    changed()
    indexLines()
    updatePosition()
  }
}

/// A requested line can arrive before SwiftUI mounts the retained editor. Wait for
/// a real viewport before revealing it, and keep the first column and inset visible.
@MainActor final class FilesScrollView: NSScrollView {
  // Detaching a scroll view for a new tab or split can reset the clip view's
  // origin to zero. With an overlaid ruler that would hide the first columns.
  private var restoreOrigin: NSPoint? = .zero

  override func viewWillMove(toWindow next: NSWindow?) {
    if window != nil, next == nil {
      restoreOrigin = NSPoint(x: contentView.bounds.minX + contentView.contentInsets.left,
                              y: contentView.bounds.minY)
    }
    super.viewWillMove(toWindow: next)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    needsLayout = true
  }

  override func layout() {
    (verticalRulerView as? FilesGutter)?.refresh()
    super.layout()
    guard let editor = documentView as? FilesTextView,
          contentSize.width > 0, contentSize.height > 0 else { return }
    editor.minSize = contentSize
    guard window != nil else { return }
    if let range = editor.pendingLineReveal {
      editor.pendingLineReveal = nil
      if let container = editor.textContainer { editor.layoutManager?.ensureLayout(for: container) }
      editor.scrollRangeToVisible(range)
      restoreOrigin = NSPoint(x: 0, y: contentView.bounds.minY)
    }
    guard let origin = restoreOrigin else { return }
    restoreOrigin = nil
    contentView.scroll(to: NSPoint(x: origin.x - contentView.contentInsets.left, y: origin.y))
    reflectScrolledClipView(contentView)
  }
}

@MainActor final class FilesTextView: NSTextView {
  var pendingLineReveal: NSRange?
  var saveAction: (() -> Void)?
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad])
    if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "s" {
      saveAction?()
      return true
    }
    if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
      let item = NSMenuItem()
      item.tag = NSTextFinder.Action.showFindInterface.rawValue
      performTextFinderAction(item)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}
