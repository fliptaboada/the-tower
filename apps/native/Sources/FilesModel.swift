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
  let tree: FilesTree
  private(set) var opening = false
  private(set) var recent: [String] = []
  var marks = FilesMarks()
  var issue: String?
  var wrap = true
  var quickOpen = false
  var quickStep = 0
  var index: FileIndex?
  var goToLine = false
  var sidebarOverlay = false
  var refocus = 0
  @ObservationIgnored var onSave: (() -> Void)?
  @ObservationIgnored private var openTask: Task<Void, Never>?

  init(root: String) {
    let disk = FilesDisk(root: root)
    self.disk = disk
    originalRoot = root.hasSuffix("/") && root != "/" ? String(root.dropLast()) : root
    self.root = disk.root
    tree = FilesTree(disk: disk)
    super.init()
    if !root.hasPrefix("/") || root.utf8.contains(0) {
      issue = "The worker needs an absolute local checkout path."
    }
  }

  var isDirty: Bool { documents.contains(where: \.isDirty) }
  func relative(_ path: String) -> String {
    String(path.dropFirst(root.count + (root == "/" ? 0 : 1)))
  }

  func absolute(_ path: String) -> String {
    path.hasPrefix("/") ? path : (root as NSString).appendingPathComponent(path)
  }

  func revealInFinder(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
  }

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
        Result { () -> (FilesSnapshot, FilesContent) in
          let snapshot = try disk.read(path)
          return (snapshot, try FilesContent(path: path, bytes: snapshot.bytes))
        }
      }.value
      guard !Task.isCancelled, let self else { return }
      opening = false
      openTask = nil
      switch result {
      case .success(let (snapshot, content)):
        let document = FilesDocument(path: path, snapshot: snapshot, content: content)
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
    sidebarOverlay = false
    quickOpen = false
    goToLine = false
    tree.reveal(document.path)
    let path = relative(document.path)
    recent = [path] + recent.filter { $0 != path }.prefix(19)
    refocus += 1
    if let line, document.isText { document.go(to: line) }
  }

  func watch(_ document: FilesDocument) async {
    let disk = disk, path = document.path
    while !Task.isCancelled && selected === document {
      let snapshot = document.snapshot
      let result = await Task.detached(priority: .utility) {
        Result { try disk.changed(path, since: snapshot) }
      }.value
      guard !Task.isCancelled && selected === document else { return }
      if snapshot.matches(document.snapshot) {
        switch result {
        case .success(let changed): document.diskNotice = changed ? "This file changed on disk." : nil
        case .failure(let error): document.diskNotice = error.localizedDescription
        }
      }
      do { try await Task.sleep(for: .seconds(3)) } catch { break }
    }
  }

  func save() { if let selected { _ = save(selected) } }

  @discardableResult private func save(_ document: FilesDocument) -> Bool {
    guard document.isDirty, case .text(let format) = document.content else { return true }
    do {
      let bytes = try format.encode(document.editor.string)
      let snapshot = try disk.save(document.path, bytes: bytes, expected: document.snapshot)
      document.snapshot = snapshot
      document.diskNotice = nil
      document.savedText = document.editor.string
      document.changed()
      onSave?()
      issue = nil
      return true
    } catch { issue = error.localizedDescription; return false }
  }

  /// Reload is explicit, including for clean buffers. Dirty reloads require consent.
  func reload() {
    guard let document = selected else { tree.refresh(); return }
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
      let content = try FilesContent(path: document.path, bytes: snapshot.bytes)
      document.replace(snapshot: snapshot, content: content)
      issue = nil
    } catch { issue = error.localizedDescription }
  }

  func togglePreview() {
    guard let document = selected, document.isMarkdown else { return }
    document.preview.toggle()
    refocus += 1
  }

  func follow(_ url: URL, from document: FilesDocument) {
    if url.scheme == "http" || url.scheme == "https" {
      NSWorkspace.shared.open(url)
      return
    }
    guard url.scheme == nil, url.host == nil, !url.path.isEmpty else {
      issue = "Only web links and files in this checkout can be opened."
      return
    }
    let base = URL(fileURLWithPath: document.path).deletingLastPathComponent()
    let path = url.path.hasPrefix("/") ? url.path : base.appendingPathComponent(url.path).standardized.path
    open(path)
  }

  func close(_ document: FilesDocument) {
    guard approve([document]) else { return }
    guard let index = documents.firstIndex(where: { $0 === document }) else { return }
    documents.remove(at: index)
    guard selected === document else { return }
    if !documents.isEmpty { select(documents[min(index, documents.count - 1)]) }
    else { selected = nil; issue = nil; tree.cursor = nil }
  }

  func closeOthers(keeping document: FilesDocument) {
    guard approve(documents.filter { $0 !== document }) else { return }
    documents = [document]
    select(document)
  }

  func cycle(_ step: Int) {
    guard let selected, let index = documents.firstIndex(where: { $0 === selected }) else { return }
    select(documents[(index + step + documents.count) % documents.count])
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
  var content: FilesContent
  var preview = false
  var diskNotice: String?
  @ObservationIgnored weak var article: NSTextView?
  var isMarkdown: Bool { ["md", "markdown", "mdown"].contains((path as NSString).pathExtension.lowercased()) }
  var isText: Bool { if case .text = content { return true }; return false }
  var visibleEditor: NSTextView? { preview ? article : isText ? editor : nil }
  var savedText: String
  private(set) var isDirty = false
  private(set) var position = "Ln 1, Col 1"
  @ObservationIgnored private var paintJob: Task<Void, Never>?
  @ObservationIgnored private var lineStarts = [0]
  @ObservationIgnored private let history = UndoManager()
  @ObservationIgnored let editor: FilesTextView
  @ObservationIgnored let scroll: NSScrollView

  init(path: String, snapshot: FilesSnapshot, content: FilesContent) {
    self.path = path
    self.snapshot = snapshot
    self.content = content
    savedText = content.source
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
    editor.textContainerInset = NSSize(width: 10, height: 11)
    editor.textContainer?.lineFragmentPadding = 4
    editor.isAutomaticTextCompletionEnabled = false
    editor.smartInsertDeleteEnabled = false
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = true
    editor.autoresizingMask = [.width]
    editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.containerSize = editor.maxSize
    editor.textContainer?.widthTracksTextView = false
    editor.string = content.source
    editor.delegate = self
    editor.setAccessibilityLabel("Code editor: \((path as NSString).lastPathComponent)")
    scroll.clipsToBounds = true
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

  func configure(size: CGFloat, dark: Bool, wrap: Bool) {
    let font = SourceTheme.font(size)
    if editor.theme?.dark != dark || editor.font != font {
      let theme = SourceTheme(dark: dark)
      let paragraph = SourceTheme.paragraph(font)
      editor.theme = theme
      editor.font = font
      editor.textColor = theme.foreground
      editor.backgroundColor = theme.canvas
      scroll.backgroundColor = theme.canvas
      editor.insertionPointColor = theme.accent
      editor.defaultParagraphStyle = paragraph
      editor.textStorage?.addAttribute(.paragraphStyle, value: paragraph,
                                       range: NSRange(location: 0, length: editor.string.utf16.count))
      editor.typingAttributes = [.font: font, .foregroundColor: theme.foreground, .paragraphStyle: paragraph]
      highlight()
      scroll.needsLayout = true
    }
    if editor.textContainer?.widthTracksTextView != wrap { editor.wrapSource(wrap) }
  }

  // Syntax is a drawing attribute only. It never becomes part of an edit,
  // changes what gets copied, or creates entries in a document’s undo manager.
  private func highlight(afterEdit: Bool = false) {
    paintJob?.cancel()
    guard let theme = editor.theme else { return }
    let path = path
    paintJob = Task { [weak self] in
      do {
        if afterEdit { try await Task.sleep(for: .milliseconds(125)) }
        guard let text = self?.editor.string else { return }
        let tokens = try await SourcePainter.shared.paint(path, text: text)
        guard !Task.isCancelled, let editor = self?.editor, let layout = editor.layoutManager,
              text == editor.string else { return }
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: text.utf16.count))
        for span in tokens {
          layout.addTemporaryAttribute(.foregroundColor, value: theme.palette[span[2]],
            forCharacterRange: NSRange(location: span[0], length: span[1] - span[0]))
        }
      } catch is CancellationError { }
      catch { NSLog("Source highlighting failed: %@", error.localizedDescription) }
    }
  }

  func undoManager(for view: NSTextView) -> UndoManager? { history }

  @objc private func historyChanged() { changed(); indexLines(); updatePosition(); highlight(afterEdit: true) }
  func changed() { isDirty = isText && editor.string != savedText }
  func textDidChange(_ notification: Notification) { changed(); indexLines(); updatePosition(); highlight(afterEdit: true) }
  func textViewDidChangeSelection(_ notification: Notification) { updatePosition() }

  private func indexLines() {
    lineStarts = [0]
    for (offset, unit) in editor.string.utf16.enumerated() where unit == 10 {
      lineStarts.append(offset + 1)
    }
    (scroll.verticalRulerView as? FilesGutter)?.refresh()
  }

  var lineCount: Int { lineStarts.count }
  func beginsLine(_ location: Int) -> Bool { lineStarts[lineNumber(at: location) - 1] == location }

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
    editor.needsDisplay = true
  }

  func go(to line: Int) {
    preview = false
    let location = lineStarts[max(0, min(max(1, line) - 1, lineStarts.count - 1))]
    editor.setSelectedRange(NSRange(location: location, length: 0))
    editor.pendingLineReveal = editor.selectedRange()
    scroll.needsLayout = true
  }

  func replace(snapshot: FilesSnapshot, content: FilesContent) {
    self.snapshot = snapshot
    self.content = content
    savedText = content.source
    diskNotice = nil
    let selection = editor.selectedRange()
    editor.string = content.source
    editor.undoManager?.removeAllActions()
    editor.setSelectedRange(NSRange(location: min(selection.location, (content.source as NSString).length), length: 0))
    changed()
    indexLines()
    updatePosition()
    highlight()
  }
}

/// A requested line can arrive before SwiftUI mounts the retained editor. Wait for
/// a real viewport before revealing it, and keep the first column and inset visible.
@MainActor final class FilesScrollView: NSScrollView {
  // Detaching a scroll view for a new tab or split can reset the clip view's
  // origin to zero. With an overlaid ruler that would hide the first columns.
  private var restoreOrigin: NSPoint? = .zero
  var attached: (() -> Void)?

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
    if window != nil { attached?() }
  }

  override func layout() {
    (verticalRulerView as? FilesGutter)?.refresh()
    super.layout()
    guard let editor = documentView as? FilesTextView,
          contentSize.width > 0, contentSize.height > 0 else { return }
    editor.minSize = contentSize
    if editor.frame.origin.x != 0 { editor.setFrameOrigin(NSPoint(x: 0, y: editor.frame.minY)) }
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
  var theme: SourceTheme?
  var pendingLineReveal: NSRange?

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    guard let theme, selectedRange().length == 0, let layout = layoutManager, let storage = textStorage else { return }
    let offset = selectedRange().location
    let line: NSRect
    if offset >= storage.length && layout.extraLineFragmentTextContainer != nil {
      line = layout.extraLineFragmentRect
    } else if storage.length > 0 {
      let glyph = layout.glyphIndexForCharacter(at: min(offset, storage.length - 1))
      line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    } else { return }
    theme.current.setFill()
    NSRect(x: rect.minX, y: textContainerOrigin.y + line.minY, width: rect.width, height: line.height).intersection(rect).fill()
  }

  // Continue the current line's whitespace without guessing at language rules.
  override func insertNewline(_ sender: Any?) {
    let selection = selectedRange()
    let source = string as NSString
    let start = source.lineRange(for: NSRange(location: selection.location, length: 0)).location
    let prefix = source.substring(with: NSRange(location: start, length: selection.location - start))
    let spaces = prefix.prefix { $0 == " " || $0 == "\t" }
    insertText("\n" + spaces, replacementRange: selection)
  }

  var saveAction: (() -> Void)?
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad])
    if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "s" {
      saveAction?()
      return true
    }
    if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
      showCodeFindBar()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}
