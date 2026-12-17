import AppKit
import JavaScriptCore

/** Only ranges and code cross this boundary. Syntax work for every window runs
 * off the UI thread in a single context with no browser, filesystem or network. */
actor SourcePainter {
  static let shared = SourcePainter()
  private var module: JSValue?

  private func call<T: Decodable>(_ name: String, arguments: [Any]) throws -> T {
    try Task.checkCancellation()
    if module == nil {
      guard let url = Bundle.main.url(forResource: "source", withExtension: "js"),
            let context = JSContext() else { throw Problem("Rebuild the app to restore the code highlighter.") }
      context.evaluateScript(try String(contentsOf: url, encoding: .utf8))
      guard let value = context.objectForKeyedSubscript("Source"), value.isObject else { throw Core.failure(context) }
      module = value
    }
    guard let module, let context = module.context else { throw Problem("Couldn’t load the code highlighter.") }
    let result = module.invokeMethod(name, withArguments: arguments)
    guard let result, result.isString, let json = result.toString() else { throw Core.failure(context) }
    try Task.checkCancellation()
    return try JSONDecoder().decode(T.self, from: Data(json.utf8))
  }

  func paint(_ path: String, text: String) throws -> [[Int]] {
    if text.utf16.count > 300_000 { return [] }
    return try call("paint", arguments: [path, text])
  }

  func diff(_ file: ChangesFile, split: Bool, expanded: Set<Int>) throws -> [[ChangesLine]] {
    let json = String(decoding: try JSONEncoder().encode(file), as: UTF8.self)
    return try call("diff", arguments: [json, split, Array(expanded)])
  }
}

private func ink(_ rgb: UInt32) -> NSColor {
  NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

/** Token indices are shared with source.ts. Fixed line heights keep the two
 * columns level even when one side contains a fallback font, e.g. an emoji. */
struct SourceTheme {
  let dark: Bool
  let canvas, gutter, dim, current, accent: NSColor
  let palette: [NSColor]
  var foreground: NSColor { palette[0] }

  init(dark: Bool) {
    self.dark = dark
    canvas = ink(dark ? 0x17191e : 0xffffff)
    gutter = ink(dark ? 0x191c22 : 0xf8f9fb)
    dim = ink(dark ? 0x919aaa : 0x636f80)
    current = ink(dark ? 0x222a36 : 0xeaf3ff)
    accent = ink(dark ? 0x8abdff : 0x1459a8)
    palette = (dark
      ? [0xdfe4ed, 0xd9a3ff, 0xa5d99c, 0xffb37b, 0xa2b2c8, 0xffda90, 0x74d6da, 0x87c3ff]
      : [0x242c38, 0x8432ab, 0x156531, 0x974000, 0x505d6e, 0x864411, 0x00656d, 0x104e9b]).map(ink)
  }

  func band(_ kind: String) -> NSColor? {
    switch kind {
    case "+": ink(dark ? 0x19332b : 0xe5f8eb)
    case "-": ink(dark ? 0x3c232b : 0xffecec)
    case "@": ink(dark ? 0x202b3b : 0xeaf2ff)
    case "gap": ink(dark ? 0x1c1f24 : 0xf5f6f8)
    default: nil
    }
  }

  func word(_ kind: String) -> NSColor {
    kind == "+" ? ink(dark ? 0x204c37 : 0xb0eac7) : ink(dark ? 0x5e2937 : 0xffc7c7)
  }

  func number(_ kind: String) -> NSColor {
    switch kind {
    case "+": ink(dark ? 0x7ddba6 : 0x0d693e)
    case "-": ink(dark ? 0xff9898 : 0xa3212c)
    default: dim
    }
  }

  static func font(_ size: CGFloat) -> NSFont {
    .monospacedSystemFont(ofSize: max(10, size - 1), weight: .regular)
  }

  static func paragraph(_ font: NSFont) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = ceil(font.pointSize * 1.55)
    style.maximumLineHeight = style.minimumLineHeight
    style.tabStops = []
    style.defaultTabInterval = (" " as NSString).size(withAttributes: [.font: font]).width * 4
    style.lineBreakMode = .byWordWrapping
    return style
  }
}

extension NSTextView {
  func showCodeFindBar() {
    window?.makeFirstResponder(self)
    let item = NSMenuItem()
    item.tag = NSTextFinder.Action.showFindInterface.rawValue
    performTextFinderAction(item)
  }

  func wrapSource(_ wrap: Bool) {
    guard let container = textContainer, let scroll = enclosingScrollView else { return }
    isHorizontallyResizable = !wrap
    scroll.hasHorizontalScroller = !wrap
    container.widthTracksTextView = wrap
    if wrap {
      let width = max(1, scroll.contentSize.width)
      setFrameSize(NSSize(width: width, height: frame.height))
      container.containerSize = NSSize(width: max(1, width - textContainerInset.width * 2), height: maxSize.height)
      let clip = scroll.contentView
      clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: clip.bounds.minY))
    } else { container.containerSize = maxSize }
    scroll.needsLayout = true
    needsDisplay = true
  }
}
