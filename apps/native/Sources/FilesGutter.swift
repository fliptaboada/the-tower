import AppKit

/// A native ruler, separate from text storage: drawing a number never touches code,
/// selection, undo or find. Layout visits only the visible line fragments; line
/// numbers use the document's cached UTF-16 line starts and a binary search.
@MainActor final class FilesGutter: NSRulerView {
  private weak var document: FilesDocument?
  override var isFlipped: Bool { true }

  init(document: FilesDocument) {
    self.document = document
    super.init(scrollView: document.scroll, orientation: .verticalRuler)
    clientView = document.editor
    reservedThicknessForMarkers = 0
    reservedThicknessForAccessoryView = 0
    document.scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
      name: NSView.boundsDidChangeNotification, object: document.scroll.contentView)
    setAccessibilityElement(false) // The status bar already announces the current line.
    refresh()
  }

  required init(coder: NSCoder) { fatalError("FilesGutter is created with a document") }

  private var numberFont: NSFont {
    NSFont.monospacedDigitSystemFont(ofSize: max(10, (document?.editor.font?.pointSize ?? 13) - 2), weight: .regular)
  }

  func refresh() {
    guard let document else { return }
    let digits = String(document.lineCount) as NSString
    let width = max(42, ceil(digits.size(withAttributes: [.font: numberFont]).width) + 20)
    if ruleThickness != width { ruleThickness = width }
    needsDisplay = true
  }

  @objc private func scrolled() { needsDisplay = true }

  /// The same visible rows feed drawing and the disposable layout harness.
  func visibleLines() -> [(number: Int, rect: NSRect)] {
    guard let document, let layout = document.editor.layoutManager,
          let container = document.editor.textContainer else { return [] }
    let editor = document.editor
    let origin = editor.textContainerOrigin
    let visible = editor.visibleRect
    guard visible.width > 0, visible.height > 0 else { return [] }
    let area = NSRect(x: 0, y: max(0, visible.minY - origin.y),
                      width: max(editor.bounds.width, visible.width), height: visible.height)
    let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
    var rows: [(number: Int, rect: NSRect)] = []
    layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
      let character = layout.characterIndexForGlyph(at: range.location)
      guard document.beginsLine(character) else { return }
      let y = self.convert(NSPoint(x: 0, y: rect.minY + origin.y), from: editor).y
      let row = NSRect(x: 0, y: y, width: self.bounds.width, height: rect.height)
      if row.intersects(self.bounds) {
        rows.append((document.lineNumber(at: character), row))
      }
    }
    // TextKit represents the final empty line (and an empty file) separately.
    if layout.extraLineFragmentTextContainer === container {
      let extra = layout.extraLineFragmentRect
      let y = convert(NSPoint(x: 0, y: extra.minY + origin.y), from: editor).y
      let row = NSRect(x: 0, y: y, width: bounds.width, height: extra.height)
      if row.height > 0, row.intersects(bounds), rows.last?.number != document.lineCount {
        rows.append((document.lineCount, row))
      }
    }
    return rows
  }

  override func drawHashMarksAndLabels(in rect: NSRect) {
    let theme = document?.editor.theme
    (theme?.gutter ?? .textBackgroundColor).setFill()
    bounds.fill()
    guard let document else { return }
    let selected = document.lineNumber(at: document.editor.selectedRange().location)
    let font = numberFont
    for row in visibleLines() where row.rect.intersects(rect) {
      let current = row.number == selected
      if current {
        (theme?.current ?? NSColor.controlAccentColor.withAlphaComponent(0.12)).setFill()
        row.rect.fill()
        (theme?.accent ?? NSColor.controlAccentColor).setFill()
        NSRect(x: 0, y: row.rect.minY + 2, width: 2, height: max(1, row.rect.height - 4)).fill()
      }
      let attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: current ? (theme?.accent ?? NSColor.labelColor) : (theme?.dim ?? NSColor.secondaryLabelColor)
      ]
      let label = String(row.number) as NSString
      let size = label.size(withAttributes: attributes)
      label.draw(at: NSPoint(x: bounds.width - size.width - 9,
                             y: row.rect.minY + (row.rect.height - size.height) / 2), withAttributes: attributes)
    }
    NSColor.labelColor.withAlphaComponent(0.065).setFill()
    NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
  }
}
