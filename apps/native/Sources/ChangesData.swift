import Foundation
import Observation

/** The read-only changes/<id> contract (src/shared/repo-changes.ts). */
struct ChangesRepository: Decodable, Equatable, Identifiable, Sendable {
  let dir, against, since, shows: String
  let commits: [ChangesCommit]
  let files: [ChangesFile]
  let more: Int
  var id: String { dir }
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

struct ChangesFile: Decodable, Equatable, Identifiable, Sendable {
  let path: String
  let from: String?
  let change: Change
  let binary: Bool
  let added, removed: Int
  let hash: String
  let hunks: [ChangesHunk]?
  var id: String { path }
  enum Change: String, Decodable, Sendable {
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

struct ChangesHunk: Decodable, Equatable, Sendable {
  let old, new: Int
  let heading: String
  let lines: [String]
}

/** A bounded display projection. Very long/minified diffs never allocate unbounded attributed text. */
struct ChangesLine: Sendable {
  let old, new: Int?
  let text: String
  let kind: Character

  static func rows(_ file: ChangesFile) -> [ChangesLine] {
    var rows: [ChangesLine] = []
    var characters = 0
    for hunk in file.hunks ?? [] {
      rows.append(.init(old: nil, new: nil, text: "@@ −\(hunk.old) +\(hunk.new) @@ \(hunk.heading)", kind: "@"))
      var old = hunk.old, new = hunk.new
      for line in hunk.lines {
        if rows.count >= 12_000 || characters + line.utf16.count > 1_000_000 {
          rows.append(.init(old: nil, new: nil, text: "Preview limit reached. Open the file to inspect its current contents.", kind: "!"))
          return rows
        }
        characters += line.utf16.count
        let kind = line.first ?? " "
        let hasOld = kind == " " || kind == "-"
        let hasNew = kind == " " || kind == "+"
        rows.append(.init(old: hasOld && old > 0 ? old : nil, new: hasNew && new > 0 ? new : nil,
                          text: line, kind: kind))
        if hasOld { old += 1 }
        if hasNew { new += 1 }
      }
    }
    return rows
  }
}

/** One visible pane owns its reads. Refreshes queue behind a read; a changed scope cancels it. */
@MainActor @Observable
final class ChangesReader {
  private(set) var repositories: [ChangesRepository] = []
  private(set) var loading = false
  private(set) var error: String?
  private(set) var updated: Date?
  private(set) var scope = "all"
  private var generation = 0
  private var pending = false
  private var request: Task<Void, Never>?

  func stop() {
    generation += 1
    request?.cancel()
    request = nil
    pending = false
    loading = false
  }

  func compare(_ scope: String, tower: Tower, id: String) {
    stop()
    self.scope = scope
    repositories = []
    updated = nil
    refresh(tower: tower, id: id)
  }

  func refresh(tower: Tower, id: String) {
    if loading { pending = true; return }
    loading = true
    error = nil
    generation += 1
    let token = generation, scope = scope
    request = Task {
      do {
        let path = "changes/\(id)?scope=\(scope)"
        let json = try await tower.text(path)
        let decoded = try await Task.detached(priority: .userInitiated) {
          try JSONDecoder().decode([ChangesRepository].self, from: Data(json.utf8))
        }.value
        guard !Task.isCancelled, token == generation else { return }
        // A rebase/amend can remove the chosen commit while the pane is open.
        if scope != "all" && scope != "uncommitted" && !decoded.contains(where: { $0.commits.contains { $0.sha == scope } }) {
          compare("all", tower: tower, id: id)
          return
        }
        if repositories != decoded { repositories = decoded }
        updated = Date()
      } catch {
        guard !Task.isCancelled, token == generation else { return }
        self.error = error.localizedDescription
      }
      guard token == generation else { return }
      loading = false
      request = nil
      if pending { pending = false; refresh(tower: tower, id: id) }
    }
  }
}
