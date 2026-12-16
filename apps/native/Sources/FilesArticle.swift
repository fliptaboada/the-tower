import SwiftUI
import AppKit

/** Render the live buffer with the system Markdown parser and TextKit. Relative
 * links use the same checked file open as a tree click. No page loads or scripts. */
struct FilesArticle: NSViewRepresentable {
  let document: FilesDocument
  let size: CGFloat
  let files: WorkerFiles
  @Environment(\.colorScheme) private var scheme

  func makeNSView(context: Context) -> ArticleScroll {
    let scroll = ArticleScroll(frame: .zero)
    document.article = scroll.text
    scroll.follow = { [weak files, weak document] url in
      if let document { files?.follow(url, from: document) }
    }
    return scroll
  }

  func updateNSView(_ scroll: ArticleScroll, context: Context) {
    scroll.render(document.editor.string, size: size, dark: scheme == .dark)
  }

  static func dismantleNSView(_ scroll: ArticleScroll, coordinator: ()) { scroll.task?.cancel() }
}

@MainActor final class ArticleScroll: NSScrollView, NSTextViewDelegate {
  let text = NSTextView(frame: .zero)
  var follow: ((URL) -> Void)?
  var task: Task<Void, Never>?
  private var source: String?
  private var size: CGFloat = 0
  private var dark = false
  private var headings: [String: Int] = [:]

  override init(frame: NSRect) {
    super.init(frame: frame)
    clipsToBounds = true
    hasVerticalScroller = true
    autohidesScrollers = true
    text.autoresizingMask = [.width]
    text.isEditable = false
    text.isSelectable = true
    text.isVerticallyResizable = true
    text.isHorizontallyResizable = false
    text.textContainer?.widthTracksTextView = true
    text.textContainer?.lineFragmentPadding = 0
    text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    text.usesFindBar = true
    text.isIncrementalSearchingEnabled = true
    text.delegate = self
    text.setAccessibilityLabel("Markdown preview")
    documentView = text
  }

  required init?(coder: NSCoder) { fatalError("ArticleScroll uses a text view") }

  override func layout() {
    super.layout()
    text.minSize = contentSize
    let inset = NSSize(width: max(22, (contentSize.width - 735) / 2), height: 24)
    if text.textContainerInset != inset { text.textContainerInset = inset }
  }

  func render(_ source: String, size: CGFloat, dark: Bool) {
    guard self.source != source || self.size != size || self.dark != dark else { return }
    self.source = source
    self.size = size
    self.dark = dark
    let theme = SourceTheme(dark: dark)
    text.backgroundColor = theme.canvas
    backgroundColor = theme.canvas
    text.linkTextAttributes = [.foregroundColor: theme.accent, .underlineStyle: 0]
    task?.cancel()
    task = Task { [weak self] in
      do {
        let parsed = try await Task.detached(priority: .userInitiated) { try AttributedString(markdown: source) }.value
        guard !Task.isCancelled, let self else { return }
        let article = Self.article(parsed, size: max(12, size), theme: theme)
        headings = article.headings
        text.textStorage?.setAttributedString(article.content)
      } catch {
        if !Task.isCancelled { self?.text.string = "Couldn’t preview this Markdown. Switch to source to see the full text." }
      }
    }
  }

  func textView(_ view: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
    guard let url = link as? URL else { return true }
    if url.path.isEmpty, let fragment = url.fragment?.removingPercentEncoding,
       let offset = headings[fragment.lowercased()] {
      view.scrollRangeToVisible(NSRange(location: offset, length: 0))
    } else { follow?(url) }
    return true
  }

  private static func article(_ source: AttributedString, size: CGFloat, theme: SourceTheme)
    -> (content: NSAttributedString, headings: [String: Int]) {
    let content = NSMutableAttributedString()
    var blocks: [Int: (offset: Int, name: String)] = [:]
    var previous: Int?, previousRow: Int?
    for run in source.runs {
      let intents = run.presentationIntent?.components ?? []
      let block = intents.first?.identity
      let inline = run.inlinePresentationIntent ?? []
      var title: Int?, item: Int?, row: Int?
      var quote = false, ordered = false, code = false, header = false
      for intent in intents {
        switch intent.kind {
        case .header(let level): title = level
        case .blockQuote: quote = true
        case .codeBlock: code = true
        case .listItem(let ordinal): item = ordinal
        case .orderedList: ordered = true
        case .tableHeaderRow: header = true; row = intent.identity
        case .tableRow: row = intent.identity
        default: break
        }
      }
      let style = NSMutableParagraphStyle()
      style.lineSpacing = 4
      style.paragraphSpacing = item == nil ? 9 : 4
      if title != nil { style.paragraphSpacingBefore = content.length == 0 ? 0 : 9 }
      if item != nil || quote || code { style.headIndent = 20; style.firstLineHeadIndent = code ? 20 : 4 }
      let monospace = code || inline.contains(.code)
      let strong = title != nil || header || inline.contains(.stronglyEmphasized)
      let weight: NSFont.Weight = strong ? .semibold : .regular
      let points = title.map { size + max(1, 18 - CGFloat($0) * 5) } ?? size
      let font = monospace ? SourceTheme.font(size) : NSFont.systemFont(ofSize: points, weight: weight)
      var attributes: [NSAttributedString.Key: Any] = [
        .font: inline.contains(.emphasized) ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font,
        .foregroundColor: quote ? theme.dim : theme.foreground, .paragraphStyle: style,
      ]
      if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
      if monospace {
        attributes[.foregroundColor] = code ? theme.foreground : theme.palette[6]
        attributes[.backgroundColor] = theme.current
      }
      let first = block != previous
      if first, content.length > 0 {
        let separator = row != nil && row == previousRow ? "    ·    " : "\n"
        let before = content.attributes(at: content.length - 1, effectiveRange: nil)
        content.append(NSAttributedString(string: separator, attributes: [.font: before[.font]!, .paragraphStyle: before[.paragraphStyle]!]))
      }
      if first, let item {
        content.append(NSAttributedString(string: ordered ? "\(item).  " : "•   ", attributes: attributes))
      }
      if first && quote { content.append(NSAttributedString(string: "│  ", attributes: attributes)) }
      if let link = run.link ?? run.imageURL { attributes[.link] = link }
      var value = String(source[run.range].characters)
      if code && value.hasSuffix("\n") { value.removeLast() }
      if run.imageURL != nil { value = "▧  " + (value.isEmpty ? "Image" : value) }
      if title != nil, let block {
        if blocks[block] == nil { blocks[block] = (content.length, "") }
        blocks[block]?.name += value
      }
      content.append(NSAttributedString(string: value, attributes: attributes))
      previous = block
      previousRow = row
    }
    var headings: [String: Int] = [:]
    for (offset, name) in blocks.values {
      let key = name.lowercased().filter { $0.isLetter || $0.isNumber || " -_".contains($0) }
      headings[key.replacingOccurrences(of: " ", with: "-")] = offset
    }
    return (content, headings)
  }
}
