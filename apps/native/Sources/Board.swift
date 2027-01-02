import Foundation
import JavaScriptCore

struct Worker: Decodable, Identifiable, Equatable {
  let id, callsign, project, floor, runtime, cwd, branch: String
  let title, status, rawStatus, word, attention, worktree: String
  /** The worktree it works in, by name; empty in a main checkout. */
  let worktreeName: String
  let live, onDuty, askAnswers: Bool
  let actions: [Action]
  let offDuty: String?
  let gist: Gist?
  let context: Int?
  let enteredAt: Double
  let roots: [Root]
  let panels: [Panel]
  /** Every tab the worker offers, Terminal and Files among them, in the Tower page's layout of `card.panes`:
   * its order first, the hidden ones gone. */
  let tabs: [Panel]
  let shown: [Showing]
  let agents: [String]

  struct Gist: Decodable, Equatable {
    let kind, text: String
  }

  struct Panel: Decodable, Identifiable, Hashable {
    let id, label: String
  }

  struct Root: Decodable, Identifiable, Hashable {
    let path, name: String
    var id: String { path }
  }

  struct Action: Decodable, Equatable, Identifiable {
    let id, label, hint: String
    let ask: String?
    let confirm: Confirm?
    let calls: [Call]

    struct Call: Decodable, Equatable {
      let route: String
      let body: [String: String]
    }

    /** The shared ask laid out: its question, what going ahead means, and each worker it takes off duty. */
    struct Confirm: Decodable, Equatable {
      let question, means: String
      let crew: [Member]

      struct Member: Decodable, Equatable, Identifiable {
        let id, callsign, status: String
        let working, target: Bool
      }
    }
  }

  var initialView: String { live || !panels.contains(where: { $0.id == brief }) ? terminal : brief }
  var views: [Panel] { tabs }

  func showing(_ view: String?) -> Showing? { shown.first { $0.id == view } }
  func offers(_ view: String) -> Bool {
    if view == explorer { return !roots.isEmpty }
    return view == terminal || panels.contains { $0.id == view } || showing(view) != nil
  }

  func companion(to view: String) -> String? {
    if view != terminal { return terminal }
    if offers(brief) { return brief }
    return panels.first?.id ?? (roots.isEmpty ? nil : explorer)
  }
}

let terminal = "tower/terminal"
let brief = "tower/brief"
let changes = "tower/changes"
let explorer = "tower/files"
let gallery = "tower/shown"

/** A showing is a Tower subject. Re-showing a path gives it a fresh identity. */
struct Showing: Decodable, Identifiable, Hashable {
  let id, label, target, href: String
  let session: String?
  let kind: Kind
  enum Kind: String, Decodable { case file, url, link }
}

struct Floor: Decodable, Identifiable, Equatable {
  let id, name: String
  let number: Int
  let color: String?
  let spawn: Bool
  let shell: Worker.Action.Call?
  let menu: FloorMenuData
  let cards: [Worker]
  let rows: [CrewRow]
}

struct CrewRow: Decodable, Identifiable, Equatable {
  enum Kind: String, Decodable { case worker, away, fold }
  let kind: Kind
  let worker: String
  let guides: [Bool]
  let foldedBy, label: String?
  var id: String { kind.rawValue + "/" + worker }
}

struct Board: Decodable, Equatable {
  let adds: [String: Contributions]
  let pins: [SidebarPin]
  let shells: [Shell]
  let shellHistory: Int

  struct Shell: Decodable, Identifiable, Equatable {
    let id, cwd: String
  }
  let floors: [Floor]
  /** What waits on the user, as every renderer lists it: what needs them, then the workers that finished. */
  let waiting: [Wait]
  /** How many of them need the user, the count every renderer shows. */
  let needs: Int
  /** The workers whose wait the user put out of their way or saw, on any device. */
  let quiet: Set<String>
  let keys: [String: [String]]
  let runtimes: [Runtime]
  let active, selected: String?
  /** The Tower page's themes as JSON (offered, picked, sheets), handed to the store page as it is. */
  let pageThemes: String
  let config: String
  let extensions: [InstalledExtension]
  let titles: [String: String]
  let dock: DockPreferences?
  let problem: String?

  /** One thing that waits on the user: a worker, or what `words` say, an extension's ask or a message. */
  struct Wait: Decodable, Equatable, Identifiable {
    let key: String
    let since: Double
    /** Whether it needs the user; a worker that finished only wants a look. */
    let needs: Bool
    /** The worker going to it selects, and the Tower page it opens instead; neither on a message from no worker. */
    let worker, hash: String?
    let words: Words?
    let act: Act
    let call: String?
    let asked: WaitPrompt?
    var id: String { key }
    var opens: Bool { worker != nil || hash != nil }

    struct Words: Decodable, Equatable { let title, detail: String }
    /** What takes it out of the user's way on every device: its button and the exact call. */
    struct Act: Decodable, Equatable { let label, tip, route, body: String }
  }

  /** Where the next-wait key goes: a worker, a page, or why nowhere. */
  struct Step: Decodable { let worker, hash, none: String? }
  /** A call the core built, posted as it is. */
  struct Call: Decodable { let route, body: String }

  struct Runtime: Decodable, Identifiable, Equatable {
    let id, label: String
  }

  /** What the worker `id` waits with, not what an ask or a message says of it. */
  func wait(of id: String) -> Wait? { waiting.first { $0.worker == id && $0.words == nil } }

  var workers: [Worker] { floors.flatMap(\.cards) }
  func worker(_ id: String?) -> Worker? {
    guard let id else { return nil }
    return floors.lazy.flatMap(\.cards).first { $0.id == id }
  }
}

/** A document keeps its pin when the worker shows the same target again. */
struct SidebarPin: Decodable, Equatable, Identifiable {
  let session, worker, callsign, floor, title: String
  let target, subject, note, page: String?
  let at: Double

  var id: String { "pin:" + session + (target.map { "|" + $0 } ?? "") }
}

/** A worker, floor or showing can receive the same command more than once with different arguments. */
struct Contributions: Decodable, Equatable {
  let key: String
  let badges: [Badge]
  let lines: [Line]
  let actions: [Action]
  let header: [String]
  let rowLines, rowBadges: Int

  struct Glyph: Decodable, Equatable {
    let name, href: String?
  }

  struct Badge: Decodable, Identifiable, Equatable {
    let id, cap, label: String
    let hint, href, tone: String?
    let glyph: Glyph?
    let exempt: Bool
  }

  struct Line: Decodable, Identifiable, Equatable {
    let id: Int
    let pin, text: String
    let pinned: Bool
  }

  struct Action: Decodable, Identifiable, Equatable {
    let id, pin, label: String
    let pinned: Bool
    let glyph: Glyph?
    let hint, verb, body, signature: String?
    let destructive: Bool?
  }
}

extension Worker {
  var subject: String { "card:" + id }
}

struct Renderer: Decodable, Identifiable, Equatable {
  let name: String
  let from: String?
  let available: Bool
  let listed: Bool?
  var id: String { name }

  func title(on board: Board?) -> String {
    if let title = board?.dock?.settings?.marks?[name]?.label { return title }
    if let from, let title = board?.titles[from] {
      return name == from ? title : "\(title) · \(name.dropFirst(from.count + 1))"
    }
    return ["page": "Tower page", "week": "The Week", "tower3d": "Tower 3D"][name] ?? name
  }
}

struct DockPreferences: Decodable, Equatable {
  let id: String
  let settings: Settings?

  struct Settings: Decodable, Equatable {
    let order, hidden: [String]?
    let marks: [String: Mark]?
    let tabs: [TabPin]?
  }

  struct Mark: Decodable, Equatable {
    let label, initials, color: String?
  }
}

struct TabPin: Codable, Hashable {
  let url, label: String
  var initials, color: String?
}

/** The app bundles just the pure Tower modules it uses. No page or network access in this context. */
enum Core {
  static let source: String = try! String(contentsOf: Bundle.main.url(forResource: "core", withExtension: "js")!, encoding: .utf8)

  static func make(_ factory: String, arguments: [Any] = []) throws -> JSValue {
    let context = JSContext()!
    context.evaluateScript(source)
    guard let function = context.objectForKeyedSubscript("Native")?.invokeMethod(factory, withArguments: arguments),
          context.exception == nil, function.isObject else { throw failure(context) }
    return function
  }

  static func failure(_ context: JSContext) -> Problem {
    Problem(context.exception?.toString() ?? "Couldn’t load Tower’s shared modules. Rebuild the app.")
  }
}

struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
