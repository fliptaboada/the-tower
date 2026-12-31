import AppKit
import SwiftUI

/** A pref's value as `tower.prefs` keeps it: a word, or a number for a size. */
enum PrefValue: Decodable, Hashable {
  case word(String), number(Double)

  init(from decoder: Decoder) throws {
    let value = try decoder.singleValueContainer()
    if let number = try? value.decode(Double.self) { self = .number(number) } else { self = .word(try value.decode(String.self)) }
  }

  /** As `tower.prefs.set` takes it. */
  var json: Any {
    switch self { case .word(let word): word; case .number(let number): number }
  }
}

/**
 * The viewer's appearance, `tower.prefs` (src/shared/prefs.ts): one record for this viewer, kept by
 * tower.js in this origin's storage and read by the Tower page, every renderer in these windows and
 * native alike. An empty word follows the default: the system's scheme, motion and contrast, the shipped face.
 */
struct ViewerPrefs: Decodable, Equatable {
  var scheme: String
  var ui: String
  var display: String
  var mono: String
  var termSize: Double
  var motion: String
  var contrast: String
  var waits: String
  var scale: Double
  var hints: String

  /** Where every viewer starts, `PREFS_DEFAULT`. */
  static var standard: ViewerPrefs { PrefsModel.shared.defaults }

  init(_ record: [String: Any]) {
    self = (try? JSONSerialization.data(withJSONObject: record)).flatMap { try? JSONDecoder().decode(ViewerPrefs.self, from: $0) }
      ?? .standard
  }

  subscript(key: String) -> PrefValue {
    switch key {
    case "termSize": .number(termSize)
    case "scale": .number(scale)
    case "scheme": .word(scheme)
    case "ui": .word(ui)
    case "display": .word(display)
    case "mono": .word(mono)
    case "motion": .word(motion)
    case "contrast": .word(contrast)
    case "hints": .word(hints)
    default: .word(waits)
    }
  }

  /** The scheme the windows draw in: nil follows the system. */
  var colorScheme: ColorScheme? {
    switch scheme { case "light": .light; case "dark": .dark; default: nil }
  }

  /** Whether native moves less: as the viewer chose, or else as the system does. */
  var reducesMotion: Bool {
    motion.isEmpty ? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion : motion == "reduce"
  }

  /** The terminal's face at `size`: the viewer's code face when this Mac has it, else the system's monospaced one. */
  func terminalFont(size: CGFloat) -> NSFont {
    let named = mono.isEmpty ? nil : NSFontManager.shared.font(withFamily: mono, traits: [], weight: 5, size: size)
      ?? NSFont(name: mono, size: size)
    return named ?? .monospacedSystemFont(ofSize: size, weight: .regular)
  }
}

/** One choice of a segmented pref, `PrefChoice`. */
struct PrefChoice: Decodable, Hashable {
  let value: PrefValue
  let label: String
  let means: String?
}

/** A pref as the settings draw it, `PrefSetting`: a choice, a face by name, or a size in px. */
struct PrefSetting: Decodable, Identifiable {
  let kind: String
  let key: String
  let label: String?
  let means: String?
  let choices: [PrefChoice]?
  let shipped: String?
  let suggestions: [String]?
  let min: Double?
  let max: Double?
  var id: String { key }
}

/** A section of the prefs, `PrefSection`. */
struct PrefSection: Decodable, Identifiable {
  let title: String
  let aside: String
  let settings: [PrefSetting]
  var id: String { title }
}

/** A section of the settings dialog over `tower.prefs`, `PREF_GROUPS`: its title, its tab and its settings by key. */
struct PrefGroup: Decodable, Identifiable {
  let name: String
  let title: String
  let tab: String
  let keys: [String]
  var id: String { name }
}

/** The prefs as the Tower page's settings describe them (`PREF_SECTIONS`), group them (`PREF_GROUPS`) and where
 * each starts (`PREFS_DEFAULT`), with the brief's choices (`BRIEF_CHOICES`). */
struct PrefsModel: Decodable {
  let defaults: ViewerPrefs
  let sections: [PrefSection]
  let groups: [PrefGroup]
  let brief: [PrefChoice]
  /** The families CSS names by keyword (`GENERIC_FACES`), always there. */
  let generic: [String]

  static let shared: PrefsModel = {
    let made = try! Core.make("prefsModel")
    return try! JSONDecoder().decode(PrefsModel.self, from: Data(made.forProperty("json").toString().utf8))
  }()

  /** The setting of `key`, as the settings draw it. */
  func setting(_ key: String) -> PrefSetting? { sections.lazy.flatMap(\.settings).first { $0.key == key } }
}

extension Workspace {
  /** This viewer's appearance as it stands, or where it starts until the store has read it. */
  var prefs: ViewerPrefs { store?.prefs ?? .standard }

  /** The terminals' text size, `termSize`. */
  var fontSize: CGFloat { CGFloat(prefs.termSize) }

  /** Changes some of this viewer's appearance, for the Tower page and every renderer as for native. */
  func setPrefs(_ patch: [String: Any]) {
    guard let store else { return }
    Task {
      do { try await store.setPrefs(patch) }
      catch { issue = "Couldn’t save the appearance: \(error.localizedDescription)" }
    }
  }

  /** The terminals' text a size larger or smaller, kept in its range, or back to where it starts. */
  func stepTermSize(_ step: Int) {
    let range = PrefsModel.shared.setting("termSize")
    let next = step == 0 ? ViewerPrefs.standard.termSize : prefs.termSize + Double(step)
    setPrefs(["termSize": Swift.min(range?.max ?? next, Swift.max(range?.min ?? next, next))])
  }
}
