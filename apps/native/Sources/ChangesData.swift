import Foundation
import JavaScriptCore
import Observation

/** The read-only changes/<id> contract (src/shared/repo-changes.ts). */
struct ChangesRepository: Decodable, Equatable, Identifiable, Sendable {
  let dir, against, since, shows: String
  let commits: [ChangesCommit]
  var files: [ChangesFile]
  let more: Int
  var id: String { dir }
  var viewedKey: String { "viewed:" + dir + (shows == "all" ? "" : "@" + shows) }
  var current: Bool { shows == "all" || shows == "uncommitted" }
  // Keyboard navigation follows the grouped sidebar, including root-level files.
  mutating func arrange() {
    files.sort {
      let a = $0.parent, b = $1.parent
      return a == b ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    : a.localizedStandardCompare(b) == .orderedAscending
    }
  }
  func absolute(_ file: ChangesFile) -> String { (dir as NSString).appendingPathComponent(file.path) }
  // The shared scope machine needs the commits, never the hunks or file bodies.
  var comparison: [String: Any] {
    ["dir": dir, "against": against, "since": since, "shows": shows, "more": more,
     "commits": commits.map { ["sha": $0.sha, "subject": $0.subject, "at": $0.at] }, "files": []]
  }
  var name: String {
    let checkout = URL(fileURLWithPath: dir)
    let parent = checkout.deletingLastPathComponent()
    return parent.lastPathComponent == ".worktrees"
      ? parent.deletingLastPathComponent().lastPathComponent
      : checkout.lastPathComponent
  }
}

struct ChangesCommit: Decodable, Equatable, Identifiable, Sendable {
  let sha, subject, at: String
  var id: String { sha }
}

struct ChangesFile: Codable, Equatable, Identifiable, Sendable {
  let path: String
  let from: String?
  let change: Change
  let binary: Bool
  let added, removed: Int
  let hash: String
  let hunks: [ChangesHunk]?
  var id: String { path }
  var name: String { (path as NSString).lastPathComponent }
  var parent: String { (path as NSString).deletingLastPathComponent }
  enum Change: String, Codable, Sendable {
    case added, deleted, modified, renamed
    var mark: String {
      switch self { case .added: return "A"; case .deleted: return "D"; case .modified: return "M"; case .renamed: return "R" }
    }
  }
  var omission: String? {
    if binary { return "Binary file — no text diff available." }
    guard let hunks else { return "This diff exceeds Tower’s line limit. Open the file to inspect its current contents." }
    if hunks.isEmpty { return change == .renamed ? "Renamed with no content changes." : "File mode changed with no text changes." }
    return nil
  }
}

struct ChangesHunk: Codable, Equatable, Sendable {
  let old, new: Int
  let heading: String
  let lines: [String]
  let before: [String]?
}

struct ChangesLine: Decodable, Sendable {
  let old, now: Int?
  let text, kind: String
  let tokens, words: [[Int]]?
  let section: Int?
  let expanded: Bool?
}

/** Changes and Files share one live read of all changes while either needs it. */
@MainActor @Observable
final class ChangesReader {
  private(set) var repositories: [ChangesRepository] = []
  private(set) var loading = false
  private(set) var error: String?
  private(set) var updated: Date?
  private(set) var scope = "all"
  private struct Step: Decodable {
    let poll: Int?
    let read: Read?
    let draw: Bool?
    struct Read: Decodable { let n: Int; let path, scope: String }
  }
  @ObservationIgnored private var observers: [UUID] = []
  @ObservationIgnored private var dispatch: JSValue?
  @ObservationIgnored private var request: Task<Void, Never>?
  @ObservationIgnored private var poll = 0
  @ObservationIgnored private var lastSave: Int?

  func follow(_ scope: String, tower: Tower, card: Worker) async {
    let observer = UUID()
    observers.append(observer)
    defer {
      observers.removeAll { $0 == observer }
      if observers.isEmpty { stop() }
    }
    if observers.count == 1 || self.scope != scope {
      stop()
      self.scope = scope
      self.error = nil
      do { dispatch = try Core.make("changesReader", arguments: [card.id, scope]) }
      catch { self.error = error.localizedDescription; return }
      followStatus(card, tower: tower)
    }
    while !Task.isCancelled && poll > 0 {
      do { try await Task.sleep(for: .milliseconds(poll)) } catch { break }
      if observers.first == observer { event(["type": "poll"], tower: tower, id: card.id) }
    }
  }

  func followStatus(_ card: Worker, tower: Tower) {
    event(["type": "follow", "card": ["id": card.id, "status": card.rawStatus]], tower: tower, id: card.id)
  }

  func saved(_ revision: Int, tower: Tower, id: String) {
    guard lastSave != revision else { return }
    lastSave = revision
    refresh(tower: tower, id: id)
  }

  func refresh(tower: Tower, id: String) {
    event(["type": "retry", "id": id], tower: tower, id: id)
  }

  private func stop() {
    request?.cancel()
    request = nil
    dispatch = nil
    poll = 0
    loading = false
    repositories = []
    updated = nil
  }

  @discardableResult
  private func event(_ value: [String: Any], tower: Tower, id: String) -> Bool {
    guard let dispatch else { return false }
    do {
      guard let result = dispatch.call(withArguments: [value]), dispatch.context.exception == nil,
            let json = result.toString() else { throw Core.failure(dispatch.context) }
      let step = try JSONDecoder().decode(Step.self, from: Data(json.utf8))
      if let interval = step.poll { poll = interval }
      if let read = step.read {
        // The comparison was rebased away. The view switches to the shared all-changes reader.
        if scope != read.scope { scope = read.scope }
        else { load(read, tower: tower, id: id) }
      }
      return step.draw == true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }

  private func load(_ read: Step.Read, tower: Tower, id: String) {
    request?.cancel()
    loading = true
    error = nil
    request = Task {
      do {
        let json = try await tower.text(read.path)
        let decoded = try await Task.detached(priority: .userInitiated) {
          var repos = try JSONDecoder().decode([ChangesRepository].self, from: Data(json.utf8))
          for i in repos.indices { repos[i].arrange() }
          return repos
        }.value
        guard !Task.isCancelled else { return }
        let now = Date()
        let value: [String: Any] = ["repos": decoded.map(\.comparison), "viewed": [:], "at": now.timeIntervalSince1970 * 1000]
        if event(["type": "got", "slot": id, "n": read.n, "value": value], tower: tower, id: id) {
          if repositories != decoded { repositories = decoded }
          updated = now
        }
      } catch {
        guard !Task.isCancelled else { return }
        if event(["type": "failed", "slot": id, "n": read.n, "message": error.localizedDescription], tower: tower, id: id) {
          self.error = error.localizedDescription
        }
      }
      loading = false
      request = nil
    }
  }
}

/** Tiny per-worker navigation state. The potentially large diff itself lives
 * only while the pane is visible. */
@MainActor @Observable final class ChangesSelection: NSObject {
  var repositoryID = ""
  var fileID: String?
  var scope = "all"
  var filter = ""
  var hiddenFolders: Set<String> = []
  var unviewedOnly = false
  var hideList = false
  var steps = 0
  var advance = 0
  var wrap = true
  var width: CGFloat = 242
  let navigation = DiffNavigation()
  let all = ChangesReader()

  func pick(_ file: ChangesFile) {
    fileID = file.path
    hiddenFolders.remove(file.parent)
  }

  func choose(_ dir: String) {
    repositoryID = dir
    fileID = nil
    filter = ""
    unviewedOnly = false
    hiddenFolders.removeAll()
  }

  func show(_ path: String, in dir: String) {
    choose(dir)
    scope = "all"
    fileID = path
  }
}
