import AppKit
import SwiftTerm
import Observation
import SwiftUI

/** The colours of the theme the Tower page draws, as its pages compute them in each scheme (`computedColors`): what
 * native paints its chrome and terminals with, the page's Default when no theme is picked. Nil only until the store
 * page has read them, when native draws its own. */
@Observable
final class ThemePalette {
  static let shared = ThemePalette()

  struct Colors: Equatable {
    let tokens: [String: NSColor]
    let ansi: [NSColor]
  }

  /** The drawn theme's id (nil, Default) and its colours in each scheme. */
  private(set) var drawn: (id: String?, light: Colors, dark: Colors)?

  /** The order SwiftTerm takes the sixteen in. */
  static let ansiOrder = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white",
                          "brightBlack", "brightRed", "brightGreen", "brightYellow", "brightBlue",
                          "brightMagenta", "brightCyan", "brightWhite"]

  /** Takes the store page's word: `{ id, light, dark }`, each scheme's tokens with their `ansi`, a null id for Default. */
  func take(_ theme: [String: Any]) {
    func colors(_ scheme: String) -> Colors {
      let all = theme[scheme] as! [String: Any]
      let ansi = all["ansi"] as! [String: String]
      let tokens = all.compactMapValues { ($0 as? String).map(NSColor.init(css:)) }
      return Colors(tokens: tokens, ansi: Self.ansiOrder.map { NSColor(css: ansi[$0]!) })
    }
    drawn = (theme["id"] is NSNull ? nil : theme["id"] as! String, colors("light"), colors("dark"))
  }

  func colors(_ scheme: ColorScheme) -> Colors? {
    guard let drawn else { return nil }
    return scheme == .dark ? drawn.dark : drawn.light
  }

  /** A token of the drawn theme in `scheme`, nil while none is drawn. */
  func color(_ token: String, _ scheme: ColorScheme) -> SwiftUI.Color? {
    colors(scheme).map { SwiftUI.Color(nsColor: $0.tokens[token]!) }
  }

  /** `fraction` of `token` over `base`, both the theme's, as the page mixes a wash. */
  func mix(_ token: String, _ fraction: CGFloat, over base: String, _ scheme: ColorScheme) -> SwiftUI.Color? {
    colors(scheme).map { SwiftUI.Color(nsColor: $0.tokens[base]!.blended(withFraction: fraction, of: $0.tokens[token]!)!) }
  }
}

/** The Tower page's theme as this screen has it, the Theme dialog's choices: each theme an extension offers the page
 * besides Default, the screen's own choice unless it follows the tower's, the tower's (`renderers.page.theme`) and
 * the one drawn. A nil pick is Default. */
struct ThemeChoice: Equatable {
  struct Offer: Equatable, Hashable { let id: String; let title: String }
  let offered: [Offer]
  let following: Bool
  let screen: String?
  let tower: String?
  let drawn: String?

  init(_ word: [String: Any]) {
    func pick(_ key: String) -> String? { word[key] is NSNull ? nil : (word[key] as! String) }
    offered = (word["offered"] as! [[String: String]]).map { Offer(id: $0["id"]!, title: $0["title"]!) }
    following = word["following"] as! Bool
    screen = pick("screen")
    tower = pick("tower")
    drawn = pick("drawn")
  }

  func title(_ pick: String?) -> String { pick.flatMap { id in offered.first { $0.id == id }?.title ?? id } ?? "Default" }
}

extension NSColor {
  /** `#rrggbb` or `#rrggbbaa`, as `computedColors` writes them. */
  convenience init(css: String) {
    let hex = css.dropFirst()
    let value = UInt64(hex, radix: 16)!
    let alpha = hex.count == 8
    let channels = alpha ? value >> 8 : value
    self.init(srgbRed: CGFloat((channels >> 16) & 255) / 255, green: CGFloat((channels >> 8) & 255) / 255,
              blue: CGFloat(channels & 255) / 255, alpha: alpha ? CGFloat(value & 255) / 255 : 1)
  }
}

/** A terminal's colours: native's own, or the drawn theme's `enamel`, `termFg` and sixteen in a scheme, as the
 * page's terminals take them. */
struct TerminalColors: Equatable {
  let background, foreground: NSColor
  let ansi: [SwiftTerm.Color]

  static let native = TerminalColors(
    background: enamel, foreground: NSColor(srgbRed: 0.87, green: 0.89, blue: 0.94, alpha: 1),
    ansi: (try! Core.make("terminalPalette").toArray() as! [String]).map { SwiftTerm.Color.parse($0)! })

  @MainActor static func of(_ scheme: ColorScheme) -> TerminalColors {
    guard let theme = ThemePalette.shared.colors(scheme) else { return native }
    return TerminalColors(background: theme.tokens["enamel"]!, foreground: theme.tokens["termFg"]!,
                          ansi: theme.ansi.map(SwiftTerm.Color.init(ns:)))
  }
}

extension SwiftTerm.Color {
  convenience init(ns color: NSColor) {
    let c = color.usingColorSpace(.sRGB)!
    self.init(red: UInt16(c.redComponent * 65535), green: UInt16(c.greenComponent * 65535), blue: UInt16(c.blueComponent * 65535))
  }
}
