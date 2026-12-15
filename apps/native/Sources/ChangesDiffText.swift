import AppKit
import SwiftUI

/** TextKit provides continuous selection, copy, accessibility and viewport-driven layout.
 * Line links open only the current side; historical scopes never claim current-file line numbers. */
struct ChangesDiffText: NSViewRepresentable {
  let file: ChangesFile
  let identity: String
  let fontSize: CGFloat
  let canOpenLines: Bool
  let openLine: (Int) -> Void
  @Environment(\.colorScheme) private var scheme

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    let text = NSTextView(frame: .zero)
    text.isEditable = false
    text.isSelectable = true
    text.isRichText = true
    text.isAutomaticLinkDetectionEnabled = false
    text.isAutomaticDataDetectionEnabled = false
    text.isHorizontallyResizable = true
    text.isVerticallyResizable = true
    text.minSize = .zero
    text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    text.textContainer?.widthTracksTextView = false
    text.textContainerInset = NSSize(width: 12, height: 12)
    text.autoresizingMask = [.width]
    text.usesFindBar = true
    text.delegate = context.coordinator
    text.setAccessibilityLabel("Unified diff. Old and new line numbers followed by change marker and source text.")
    scroll.documentView = text
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let text = scroll.documentView as? NSTextView else { return }
    let coordinator = context.coordinator
    coordinator.openLine = openLine
    let key = Key(identity: identity, hash: file.hash, fontSize: fontSize, dark: scheme == .dark, links: canOpenLines)
    guard coordinator.key != key else { return }
    let sameFile = coordinator.key?.identity == identity
    let position = scroll.contentView.bounds.origin
    let selection = text.selectedRanges
    coordinator.key = key
    let content = Self.attributed(file, size: fontSize, canOpenLines: canOpenLines, dark: scheme == .dark)
    text.textStorage?.setAttributedString(content)
    text.backgroundColor = .textBackgroundColor
    text.linkTextAttributes = [.foregroundColor: NSColor.secondaryLabelColor, .underlineStyle: 0]
    if sameFile {
      text.selectedRanges = selection.filter { NSMaxRange($0.rangeValue) <= content.length }
      scroll.contentView.scroll(to: position)
    } else {
      text.setSelectedRange(NSRange(location: 0, length: 0))
      scroll.contentView.scroll(to: .zero)
    }
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  struct Key: Equatable {
    let identity, hash: String
    let fontSize: CGFloat
    let dark, links: Bool
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var key: Key?
    var openLine: ((Int) -> Void)?
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
      guard let url = link as? URL, url.scheme == "tower-change-line",
            let line = Int(url.host ?? ""), line > 0 else { return false }
      openLine?(line)
      return true
    }
  }

  static func attributed(_ file: ChangesFile, size: CGFloat, canOpenLines: Bool, dark: Bool) -> NSAttributedString {
    let result = NSMutableAttributedString(string: "")
    let font = NSFont.monospacedSystemFont(ofSize: max(9, size), weight: .regular)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 3
    paragraph.defaultTabInterval = font.maximumAdvancement.width * 4
    let rows = ChangesLine.rows(file)
    let digits = max(3, String(rows.compactMap { max($0.old ?? 0, $0.new ?? 0) }.max() ?? 0).count)
    func number(_ n: Int?) -> String {
      let value = n.map(String.init) ?? ""
      return String(repeating: " ", count: max(0, digits - value.count)) + value
    }
    for row in rows {
      let prefix = number(row.old) + "  " + number(row.new) + "  "
      let string = prefix + row.text + "\n"
      var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
      switch row.kind {
      case "+":
        attributes[.backgroundColor] = NSColor.systemGreen.withAlphaComponent(dark ? 0.17 : 0.10)
      case "-":
        attributes[.backgroundColor] = NSColor.systemRed.withAlphaComponent(dark ? 0.17 : 0.09)
      case "@":
        attributes[.foregroundColor] = NSColor.secondaryLabelColor
        attributes[.backgroundColor] = NSColor.quaternaryLabelColor.withAlphaComponent(0.10)
      case "!", "\\": attributes[.foregroundColor] = NSColor.secondaryLabelColor
      default: break
      }
      let line = NSMutableAttributedString(string: string, attributes: attributes)
      line.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: 0, length: prefix.utf16.count))
      if canOpenLines, let new = row.new {
        line.addAttribute(.link, value: URL(string: "tower-change-line://\(new)")!, range: NSRange(location: digits + 2, length: digits))
        line.addAttribute(.toolTip, value: "Open current file at line \(new)", range: NSRange(location: digits + 2, length: digits))
      }
      result.append(line)
    }
    return result
  }
}
