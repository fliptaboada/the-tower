import AppKit
import SwiftUI

/** A pair of columns shares the projected rows, vertical position and navigation.
 * The source stays selectable independently of the ruler in each column. */
struct ChangesDiffText: View {
  let file: ChangesFile
  let identity: String
  let fontSize: CGFloat
  let canOpenLines: Bool
  let split: Bool
  let wrap: Bool
  let navigation: DiffNavigation
  let openLine: (Int) -> Void

  private struct Key: Equatable {
    let identity, hash: String
    let split: Bool
    let expanded: Set<Int>
  }
  @State private var expanded: Set<Int> = []
  @State private var loaded: Key?
  @State private var columns: [[ChangesLine]] = []
  @State private var error: String?
  private var key: Key { Key(identity: identity, hash: file.hash, split: split, expanded: expanded) }

  var body: some View {
    Group {
      if let error {
        SourceEmpty(symbol: "exclamationmark.triangle", title: "Couldn’t display changes", detail: error)
      } else if loaded?.identity == identity, loaded?.split == split, let loaded {
        DiffColumns(columns: columns, identity: identity, hash: loaded.hash, expanded: loaded.expanded, size: fontSize, wrap: wrap,
                    navigation: navigation, openLine: canOpenLines && loaded == key ? openLine : nil) { index in
          if expanded.contains(index) { expanded.remove(index) } else { expanded.insert(index) }
        }
      } else {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: key) {
      if loaded == nil, expanded.isEmpty, let place = navigation.place(identity, file.hash), !place.expanded.isEmpty {
        expanded = place.expanded
        return
      }
      error = nil
      do {
        let request = key
        let projection = try await SourcePainter.shared.diff(file, split: split, expanded: request.expanded)
        guard !Task.isCancelled else { return }
        columns = projection
        loaded = request
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
}

@MainActor final class DiffNavigation: NSObject {
  // Keep only the last review location. No source or view survives a switch
  // to the editor. The line numbers also work across different wrap widths.
  fileprivate struct Place {
    let identity, hash: String
    let expanded: Set<Int>
    let old, now: Int?
    let distance, y: CGFloat
  }
  fileprivate var last: Place?
  fileprivate func place(_ identity: String, _ hash: String) -> Place? {
    last?.identity == identity && last?.hash == hash ? last : nil
  }
  fileprivate weak var host: DiffHost?
  func find() { host?.find() }
  func move(_ direction: Int) { host?.move(direction) }
}

private struct DiffColumns: NSViewRepresentable {
  let columns: [[ChangesLine]]
  let identity, hash: String
  let expanded: Set<Int>
  let size: CGFloat
  let wrap: Bool
  let navigation: DiffNavigation
  let openLine: ((Int) -> Void)?
  let toggle: (Int) -> Void
  @Environment(\.colorScheme) private var scheme

  func makeNSView(context: Context) -> DiffHost {
    DiffHost(columns.count, navigation: navigation, identity: identity)
  }

  func updateNSView(_ view: DiffHost, context: Context) {
    navigation.host = view
    let key = DiffHost.Key(hash: hash, expanded: expanded, size: size, dark: scheme == .dark)
    view.update(key, columns: columns, wrap: wrap, openLine: openLine, toggle: toggle)
  }
}

private enum DiffSide { case unified, before, after }

@MainActor private final class DiffHost: NSView {
  struct Key: Equatable {
    let hash: String
    let expanded: Set<Int>
    let size: CGFloat
    let dark: Bool
  }
  private var key: Key?
  private var syncing = false
  private var wrapping = false
  private var alignedWidth: CGFloat = -1
  private var alignmentPending = false
  private let columns: [DiffScrollView]
  private let identity: String
  private let navigation: DiffNavigation
  private var firstLayout = true

  init(_ count: Int, navigation: DiffNavigation, identity: String) {
    self.navigation = navigation
    self.identity = identity
    columns = count == 2 ? [DiffScrollView(.before), DiffScrollView(.after)] : [DiffScrollView(.unified)]
    super.init(frame: .zero)
    clipsToBounds = true
    for column in columns {
      addSubview(column)
      column.contentView.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)),
        name: NSView.boundsDidChangeNotification, object: column.contentView)
    }
  }

  required init?(coder: NSCoder) { fatalError("DiffHost needs its columns") }

  override func layout() {
    super.layout()
    let half = floor(bounds.width / 2)
    for (index, column) in columns.enumerated() {
      let x: CGFloat = index == 0 ? 0 : half + 1
      let end = columns.count == 2 && index == 0 ? half : bounds.width
      column.frame = NSRect(x: x, y: 0, width: max(0, end - x), height: bounds.height)
    }
    if wrapping && columns.count == 2 && alignedWidth != bounds.width { requestAlignment() }
    if firstLayout, let key, window != nil, bounds.width > 0, bounds.height > 0 {
      firstLayout = false
      if let place = navigation.place(identity, key.hash), place.y > 0 {
        DispatchQueue.main.async { [weak self] in self?.restore(place) }
      }
    }
  }

  override func viewWillMove(toWindow next: NSWindow?) {
    if next == nil, window != nil, !firstLayout, let key, let column = columns.last {
      let y = column.contentView.bounds.minY
      let row = column.code.visibleRows().first { row in
        let line = column.code.lines[row.index]
        return row.first && (line.now != nil || line.old != nil)
      }
      let line = row.map { column.code.lines[$0.index] }
      navigation.last = .init(identity: identity, hash: key.hash, expanded: key.expanded,
                              old: line?.old, now: line?.now, distance: (row?.rect.minY ?? y) - y, y: y)
    }
    super.viewWillMove(toWindow: next)
  }

  private func restore(_ place: DiffNavigation.Place) {
    guard window != nil, key?.hash == place.hash, let column = columns.last else { return }
    columns.forEach { $0.layoutSubtreeIfNeeded() }
    let code = column.code
    var y = place.y
    if let layout = code.layoutManager, let index = code.lines.firstIndex(where: {
      place.now != nil ? $0.now == place.now : place.old != nil && $0.old == place.old
    }) {
      let glyph = layout.glyphIndexForCharacter(at: code.starts[index])
      y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY - place.distance
    }
    let clip = column.contentView
    clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: max(0, y)))
    column.reflectScrolledClipView(clip)
  }

  // Match TextKit's actual line fragments after both columns have their new
  // widths. Pad shorter paragraphs without inserting characters into the diff.
  private func requestAlignment() {
    guard !alignmentPending else { return }
    alignmentPending = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.alignmentPending = false
      guard self.window != nil, self.columns.count == 2, self.wrapping,
            self.bounds.width > 0 else { return }
      self.alignedWidth = self.bounds.width
      self.columns.forEach { $0.layoutSubtreeIfNeeded() }
      let left = self.columns[0].code, right = self.columns[1].code
      let first = left.lineHeights(), second = right.lineHeights()
      guard first.count == second.count else { return }
      let differences = zip(first, second).map { $1 - $0 }
      left.pad(differences)
      right.pad(differences.map { -$0 })
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.separatorColor.setFill()
    dirtyRect.intersection(bounds).fill()
  }

  func update(_ next: Key, columns rows: [[ChangesLine]], wrap: Bool, openLine: ((Int) -> Void)?, toggle: @escaping (Int) -> Void) {
    let changed = wrapping != wrap || key != next
    wrapping = wrap
    for (column, lines) in zip(columns, rows) {
      column.gutter.openLine = column.side == .before ? nil : openLine
      column.code.toggle = toggle
      if key != next { column.set(lines, font: SourceTheme.font(next.size), theme: SourceTheme(dark: next.dark)) }
      if column.code.textContainer?.widthTracksTextView != wrap {
        if !wrap { column.code.pad([]) }
        column.code.wrapSource(wrap)
      }
    }
    key = next
    if changed && wrap && columns.count == 2 { alignedWidth = -1; requestAlignment() }
  }

  @objc private func scrolled(_ event: Notification) {
    guard let clip = event.object as? NSClipView, !syncing else { return }
    syncing = true
    defer { syncing = false }
    for column in columns {
      column.gutter.needsDisplay = true
      let other = column.contentView
      guard other !== clip, other.bounds.minY != clip.bounds.minY else { continue }
      other.scroll(to: NSPoint(x: other.bounds.minX, y: clip.bounds.minY))
      column.reflectScrolledClipView(other)
    }
  }

  func find() {
    (columns.first { $0.code === window?.firstResponder } ?? columns.last)?.code.showCodeFindBar()
  }

  func move(_ direction: Int) {
    guard let column = columns.first else { return }
    let code = column.code
    let hunks = code.lines.indices.filter { code.lines[$0].kind == "@" }
    let top = code.visibleRows().first?.index ?? 0
    let next = direction > 0 ? (hunks.first { $0 > top } ?? hunks.first) : (hunks.last { $0 < top } ?? hunks.last)
    guard let next, let layout = code.layoutManager else { return }
    let glyph = layout.glyphIndexForCharacter(at: code.starts[next])
    let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    let clip = column.contentView
    clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: line.minY))
    column.reflectScrolledClipView(clip)
  }
}

@MainActor private final class DiffScrollView: NSScrollView {
  let side: DiffSide
  let code = DiffCode(frame: .zero)
  lazy var gutter = DiffGutter(column: self)
  private var restore: NSPoint? = .zero

  init(_ side: DiffSide) {
    self.side = side
    super.init(frame: .zero)
    clipsToBounds = true
    findBarPosition = .belowContent
    hasVerticalScroller = true
    hasHorizontalScroller = true
    autohidesScrollers = true
    borderType = .noBorder
    code.isEditable = false
    code.isSelectable = true
    code.isRichText = true
    code.isAutomaticLinkDetectionEnabled = false
    code.isAutomaticDataDetectionEnabled = false
    code.isHorizontallyResizable = true
    code.isVerticallyResizable = true
    code.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    code.textContainer?.containerSize = code.maxSize
    code.textContainer?.widthTracksTextView = false
    code.textContainerInset = NSSize(width: 6, height: 0)
    code.autoresizingMask = [.width]
    code.usesFindBar = true
    code.isIncrementalSearchingEnabled = true
    code.setAccessibilityLabel(side == .unified ? "Unified diff" : side == .before ? "Before changes" : "After changes")
    documentView = code
    verticalRulerView = gutter
    hasVerticalRuler = true
    hasHorizontalRuler = false
    rulersVisible = true
  }

  required init?(coder: NSCoder) { fatalError("DiffScrollView needs a side") }

  func set(_ lines: [ChangesLine], font: NSFont, theme: SourceTheme) {
    if restore == nil {
      restore = NSPoint(x: contentView.bounds.minX + contentView.contentInsets.left, y: contentView.bounds.minY)
    }
    code.set(lines, font: font, theme: theme)
    backgroundColor = theme.canvas
    gutter.measure(font)
    needsLayout = true
  }

  override func layout() {
    super.layout()
    guard contentSize.width > 0, contentSize.height > 0 else { return }
    code.minSize = contentSize
    guard let origin = restore, window != nil else { return }
    restore = nil
    contentView.scroll(to: NSPoint(x: origin.x - contentView.contentInsets.left, y: origin.y))
    reflectScrolledClipView(contentView)
  }
}

@MainActor private final class DiffCode: NSTextView {
  var theme = SourceTheme(dark: true)
  var lines: [ChangesLine] = []
  var toggle: ((Int) -> Void)?
  var starts: [Int] = []
  private var spacing: [CGFloat] = []
  private var paragraph: NSParagraphStyle = .default

  func set(_ rows: [ChangesLine], font: NSFont, theme: SourceTheme) {
    self.theme = theme
    paragraph = SourceTheme.paragraph(font)
    spacing = []
    let content = NSMutableAttributedString(string: rows.map(\.text).joined(separator: "\n") + "\n",
      attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: theme.foreground])
    content.beginEditing()
    var start = 0
    var offsets: [Int] = []
    for line in rows {
      offsets.append(start)
      let length = line.text.utf16.count
      let range = NSRange(location: start, length: length)
      if line.section != nil {
        content.addAttribute(.font, value: NSFont.systemFont(ofSize: max(11, font.pointSize - 1), weight: .medium), range: range)
      }
      if line.kind == "@" || line.kind == "!" || line.kind == "\\" {
        content.addAttribute(.foregroundColor, value: line.kind == "@" ? theme.accent : theme.dim, range: range)
      }
      for span in line.tokens ?? [] {
        content.addAttribute(.foregroundColor, value: theme.palette[span[2]],
                             range: NSRange(location: start + span[0], length: span[1] - span[0]))
      }
      for word in line.words ?? [] {
        content.addAttribute(.backgroundColor, value: theme.word(line.kind),
                             range: NSRange(location: start + word[0], length: word[1] - word[0]))
      }
      start += length + 1
    }
    content.endEditing()
    let selection = selectedRange()
    lines = rows
    starts = offsets
    textStorage?.setAttributedString(content)
    if NSMaxRange(selection) <= content.length { setSelectedRange(selection) }
    backgroundColor = theme.canvas
    needsDisplay = true
  }

  func lineHeights() -> [CGFloat] {
    guard let layout = layoutManager, let container = textContainer, !starts.isEmpty else { return [] }
    layout.ensureLayout(for: container)
    var heights = Array(repeating: CGFloat.zero, count: starts.count)
    var index = 0
    layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, _, _, range, _ in
      let offset = layout.characterIndexForGlyph(at: range.location)
      while index + 1 < self.starts.count, self.starts[index + 1] <= offset { index += 1 }
      // The last fragment of a paragraph includes any alignment padding
      // from the previous width. Measure only the text on every resize.
      heights[index] += min(rect.height, self.paragraph.maximumLineHeight)
    }
    return heights
  }

  func pad(_ differences: [CGFloat]) {
    guard let storage = textStorage, !differences.isEmpty || !spacing.isEmpty else { return }
    let next = differences.map { max(0, $0) }
    guard next != spacing else { return }
    let origin = enclosingScrollView?.contentView.bounds.origin
    storage.beginEditing()
    for index in starts.indices {
      let distance = next.isEmpty ? 0 : next[index]
      guard distance != (spacing.isEmpty ? 0 : spacing[index]) else { continue }
      let style = paragraph.mutableCopy() as! NSMutableParagraphStyle
      style.paragraphSpacing = distance
      let end = index + 1 < starts.count ? starts[index + 1] : storage.length
      storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: starts[index], length: end - starts[index]))
    }
    storage.endEditing()
    spacing = next
    if let origin, let scroll = enclosingScrollView {
      scroll.contentView.scroll(to: origin)
      scroll.verticalRulerView?.needsDisplay = true
    }
    needsDisplay = true
  }

  struct Row {
    let index: Int
    let rect: NSRect
    let first: Bool
  }

  func visibleRows() -> [Row] {
    guard !starts.isEmpty, let layout = layoutManager, let container = textContainer,
          visibleRect.width > 0, visibleRect.height > 0 else { return [] }
    let origin = textContainerOrigin
    let area = NSRect(x: 0, y: max(0, visibleRect.minY - origin.y),
                      width: max(bounds.width, visibleRect.width), height: visibleRect.height)
    let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
    guard glyphs.length > 0 else { return [] }
    var rows: [Row] = []
    let first = layout.characterIndexForGlyph(at: glyphs.location)
    var index = 0, upper = starts.count
    while index + 1 < upper {
      let mid = (index + upper) / 2
      if starts[mid] <= first { index = mid } else { upper = mid }
    }
    layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
      let offset = layout.characterIndexForGlyph(at: range.location)
      while index + 1 < self.starts.count, self.starts[index + 1] <= offset { index += 1 }
      let box = NSRect(x: self.visibleRect.minX, y: rect.minY + origin.y,
                       width: self.visibleRect.width, height: min(rect.height, self.paragraph.maximumLineHeight))
      rows.append(Row(index: index, rect: box, first: offset == self.starts[index]))
    }
    return rows
  }

  func row(at event: NSEvent) -> ChangesLine? {
    let point = convert(event.locationInWindow, from: nil)
    guard let row = visibleRows().first(where: { $0.rect.minY <= point.y && point.y < $0.rect.maxY }) else { return nil }
    return lines[row.index]
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    for row in visibleRows() where lines[row.index].section != nil { addCursorRect(row.rect, cursor: .pointingHand) }
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    if let event, row(at: event)?.section != nil { return true }
    return super.acceptsFirstMouse(for: event)
  }

  override func mouseDown(with event: NSEvent) {
    if let index = row(at: event)?.section { toggle?(index) }
    else { super.mouseDown(with: event) }
  }

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    for row in visibleRows() where row.rect.intersects(rect) {
      guard let color = theme.band(lines[row.index].kind) else { continue }
      color.setFill()
      row.rect.intersection(rect).fill()
    }
  }
}

/** Fixed numbers and +/- signs stay in view when scrolling horizontally. */
@MainActor private final class DiffGutter: NSRulerView {
  private weak var column: DiffScrollView?
  private var numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
  private var width: CGFloat = 34
  private var hover: Int? { didSet { if hover != oldValue { needsDisplay = true } } }
  private var tracking: NSTrackingArea?
  var openLine: ((Int) -> Void)? {
    didSet { toolTip = openLine == nil ? nil : "Click a current line number to open it in Files" }
  }
  override var isFlipped: Bool { true }

  init(column: DiffScrollView) {
    self.column = column
    super.init(scrollView: column, orientation: .verticalRuler)
    clipsToBounds = true
    clientView = column.code
    reservedThicknessForMarkers = 0
    reservedThicknessForAccessoryView = 0
  }

  required init(coder: NSCoder) { fatalError("DiffGutter needs a column") }

  func measure(_ font: NSFont) {
    guard let column else { return }
    numberFont = .monospacedDigitSystemFont(ofSize: max(10, font.pointSize - 2), weight: .regular)
    let digits = String(column.code.lines.map { max($0.old ?? 0, $0.now ?? 0) }.max() ?? 0) as NSString
    width = max(32, ceil(digits.size(withAttributes: [.font: numberFont]).width) + 13)
    ruleThickness = (column.side == .unified ? 2 : 1) * width + 21
    needsDisplay = true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    tracking = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved],
                              owner: self, userInfo: nil)
    addTrackingArea(tracking!)
  }

  private func target(_ event: NSEvent) -> Int? {
    guard let column, openLine != nil else { return nil }
    return column.code.row(at: event)?.now
  }

  // NSRulerView has an internal content view which would otherwise eat
  // clicks on the numbers that this ruler draws itself.
  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    if let code = column?.code, let section = code.row(at: event)?.section { code.toggle?(section) }
    else if let line = target(event) { openLine?(line) }
  }

  override func mouseMoved(with event: NSEvent) {
    hover = target(event)
    (hover != nil || column?.code.row(at: event)?.section != nil ? NSCursor.pointingHand : .arrow).set()
  }

  override func mouseExited(with event: NSEvent) { hover = nil; NSCursor.arrow.set() }

  override func drawHashMarksAndLabels(in rect: NSRect) {
    guard let column else { return }
    let code = column.code
    let theme = code.theme
    theme.gutter.setFill()
    bounds.fill()
    let unified = column.side == .unified
    for row in code.visibleRows() {
      let line = code.lines[row.index]
      let y = convert(row.rect.origin, from: code).y
      let box = NSRect(x: 0, y: y, width: bounds.width, height: row.rect.height)
      guard box.intersects(rect) else { continue }
      let changed = line.kind == "-" || line.kind == "+"
      if let band = theme.band(line.kind) {
        (changed ? theme.word(line.kind) : band).setFill()
        box.fill()
      }
      guard row.first else { continue }
      func draw(_ text: String, trailing: CGFloat, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: color]
        let label = text as NSString
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: trailing - size.width, y: box.midY - size.height / 2), withAttributes: attributes)
      }
      if let expanded = line.expanded {
        draw(expanded ? "⌃" : "↕", trailing: box.maxX - 8, color: theme.accent)
      }
      let color = theme.number(line.kind)
      if let old = line.old, column.side != .after { draw(String(old), trailing: width - 5, color: color) }
      if let now = line.now, column.side != .before {
        let x = (unified ? width * 2 : width) - 5
        if hover == now {
          theme.accent.withAlphaComponent(0.2).setFill()
          NSBezierPath(roundedRect: NSRect(x: x - width + 8, y: y + 1, width: width - 3, height: box.height - 2),
                       xRadius: 3, yRadius: 3).fill()
        }
        draw(String(now), trailing: x, color: hover == now ? theme.accent : color)
      }
      if changed { draw(line.kind == "+" ? "+" : "−", trailing: box.maxX - 7, color: color) }
    }
    NSColor.labelColor.withAlphaComponent(0.06).setFill()
    NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
  }
}
