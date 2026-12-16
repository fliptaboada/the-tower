import Foundation
import Observation

struct FilesRow: Identifiable {
  let entry: FilesEntry
  let depth: Int
  var id: String { entry.path }
}

/** Read folders lazily. A flat list gives SwiftUI one lazy stack even in a deep
 * checkout. Expanding a file's ancestors never collapses a different branch. */
@MainActor @Observable final class FilesTree: NSObject {
  let disk: FilesDisk
  private(set) var rows: [FilesRow] = []
  private(set) var expanded: Set<String> = []
  private(set) var loading: Set<String> = []
  var showHidden = false { didSet { rebuild() } }
  var error: String?
  var cursor: String?
  var width: CGFloat = 242
  var hidden = false
  @ObservationIgnored private var contents: [String: [FilesEntry]] = [:]
  @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

  init(disk: FilesDisk) {
    self.disk = disk
    super.init()
    if disk.root.hasPrefix("/") { read(disk.root) }
  }

  func toggle(_ path: String) {
    if expanded.contains(path) { expanded.remove(path) }
    else {
      expanded.insert(path)
      read(path)
    }
    rebuild()
  }

  func collapse() {
    expanded.removeAll()
    cursor = nil
    rebuild()
  }

  func refresh() {
    error = nil
    for path in expanded.union([disk.root]) { read(path) }
  }

  func reveal(_ path: String) {
    guard let parts = try? disk.relative(path) else { return }
    if parts.contains(where: { $0.hasPrefix(".") }) { showHidden = true }
    var parent = disk.root
    for component in parts.dropLast() {
      parent = (parent as NSString).appendingPathComponent(component)
      expanded.insert(parent)
      if contents[parent] == nil { read(parent) }
    }
    if let entries = contents[parent], !entries.contains(where: { $0.path == path }) { read(parent) }
    cursor = path
    rebuild()
  }

  private func read(_ path: String) {
    guard loading.insert(path).inserted else { return }
    let disk = disk
    tasks[path] = Task { [weak self] in
      let result = await Task.detached(priority: .userInitiated) { Result { try disk.list(path) } }.value
      guard let self, !Task.isCancelled else { return }
      tasks[path] = nil
      loading.remove(path)
      switch result {
      case .success(let entries): contents[path] = entries
      case .failure(let problem):
        error = problem.localizedDescription
        expanded.remove(path)
        contents[path] = nil
      }
      rebuild()
    }
  }

  private func rebuild() {
    var list: [FilesRow] = []
    func add(_ folder: String, depth: Int) {
      for item in contents[folder] ?? [] where showHidden || !item.name.hasPrefix(".") {
        list.append(FilesRow(entry: item, depth: depth))
        if item.directory && expanded.contains(item.path) { add(item.path, depth: depth + 1) }
      }
    }
    add(disk.root, depth: 0)
    rows = list
  }

  func move(_ step: Int) {
    guard !rows.isEmpty else { return }
    let index = rows.firstIndex { $0.id == cursor } ?? (step < 0 ? rows.count : -1)
    cursor = rows[min(rows.count - 1, max(0, index + step))].id
  }

  func descend() {
    guard let row = rows.first(where: { $0.id == cursor }), row.entry.directory else { return }
    if !expanded.contains(row.id) { toggle(row.id) }
    else if let child = rows.first(where: { ($0.id as NSString).deletingLastPathComponent == row.id }) { cursor = child.id }
  }

  func ascend() {
    guard let cursor else { return }
    if expanded.contains(cursor) { toggle(cursor); return }
    let parent = (cursor as NSString).deletingLastPathComponent
    if parent != disk.root { self.cursor = parent }
  }
}

/** Paths in this projection are checkout-relative, including on a Mac where
 * /tmp and /private/tmp name the same directory. */
struct FilesMarks: Equatable {
  var files: [String: String] = [:]
  var folders: Set<String> = []
  var changed: [String] = []
  init(_ repo: ChangesRepository? = nil) {
    for item in repo?.files ?? [] {
      files[item.path] = item.change.mark
      if item.change != .deleted { changed.append(item.path) }
      var folder = item.parent
      while !folder.isEmpty && folder != "/" {
        folders.insert(folder)
        folder = (folder as NSString).deletingLastPathComponent
      }
    }
  }
}
