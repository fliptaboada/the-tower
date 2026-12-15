import SwiftUI

/** Only the explicit Quick Open command walks beyond expanded folders. It reads
 * names, never file contents. Paths remain subject to FilesDisk on opening. */
struct FileIndex: Sendable {
  struct Candidate: Sendable {
    let path, key, name: String
    init(_ path: String) {
      self.path = path
      key = path.lowercased()
      name = (key as NSString).lastPathComponent
    }

    func score(_ query: String) -> Int? {
      if key == query { return 0 }
      if name == query { return 1 }
      if name.hasPrefix(query) { return 2 }
      if name.contains(query) { return 3 }
      if key.contains(query) { return 4 }
      // In-order abbreviations. A compact match inside a name wins over one
      // scattered across many folders.
      func span(in value: String) -> Int? {
        var next = query.startIndex, first = 0
        for (index, char) in value.enumerated() where query[next] == char {
          if next == query.startIndex { first = index }
          next = query.index(after: next)
          if next == query.endIndex { return index - first }
        }
        return nil
      }
      if let length = span(in: name) { return 5 + length }
      return span(in: key).map { 100 + $0 }
    }
  }

  let showHidden: Bool
  let indexed = Date()
  var paths: [Candidate] = []
  var partial = false

  static func scan(_ disk: FilesDisk, showHidden: Bool) throws -> FileIndex {
    let excluded: Set<String> = [".git", ".worktrees", ".build", ".next", ".cache", "node_modules", "DerivedData", "target"]
    var index = FileIndex(showHidden: showHidden)
    var queue = [disk.root], next = 0
    while next < queue.count {
      try Task.checkCancellation()
      let folder = queue[next]
      next += 1
      do {
        for entry in try disk.list(folder) where !entry.blocked {
          if !showHidden && entry.name.hasPrefix(".") { continue }
          if entry.directory {
            if !excluded.contains(entry.name) { queue.append(entry.path) }
          } else {
            let path = String(entry.path.dropFirst(disk.root.count + (disk.root == "/" ? 0 : 1)))
            index.paths.append(Candidate(path))
          }
          if index.paths.count >= 40_000 || queue.count >= 6_000 { index.partial = true; return index }
        }
      } catch {
        if folder == disk.root { throw error }
        index.partial = true
      }
    }
    return index
  }

  func matches(_ query: String, recent: [String]) throws -> [String] {
    if query.isEmpty {
      var seen: Set<String> = []
      return Array((recent + paths.prefix(50).map(\.path)).filter { seen.insert($0).inserted }.prefix(35))
    }
    let query = query.lowercased()
    var hits: [(Int, String)] = []
    for (i, candidate) in paths.enumerated() {
      if i % 512 == 0 { try Task.checkCancellation() }
      if let score = candidate.score(query) { hits.append((score, candidate.path)) }
    }
    hits.sort {
      if $0.0 != $1.0 { return $0.0 < $1.0 }
      if $0.1.utf8.count != $1.1.utf8.count { return $0.1.utf8.count < $1.1.utf8.count }
      return $0.1 < $1.1
    }
    return hits.prefix(50).map { $0.1 }
  }
}

struct FilesQuickOpen: View {
  let files: WorkerFiles
  let space: Workspace
  @Environment(\.colorScheme) private var scheme
  @FocusState private var focused: Bool
  @State private var query = ""
  @State private var matches: [String] = []
  @State private var selected = 0
  @State private var matchedQuery = ""
  @State private var indexing = true
  @State private var error: String?

  private var target: (path: String, line: Int?) {
    let path = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if let colon = path.lastIndex(of: ":"), let line = Int(path[path.index(after: colon)...]), line > 0 {
      return (String(path[..<colon]), line)
    }
    return (path, nil)
  }

  var body: some View {
    GeometryReader { area in
      ZStack(alignment: .top) {
        Color.black.opacity(0.27).onTapGesture(perform: space.closeFilePicker)
        VStack(spacing: 0) {
          HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(scheme.link)
            TextField("File name or path, optionally :line", text: $query)
              .textFieldStyle(.plain).font(.system(size: 14)).focused($focused).onSubmit(open)
              .accessibilityLabel("Quick Open")
            if indexing { ProgressView().controlSize(.small) }
            SourceButton(symbol: "xmark", title: "Close  Esc", action: space.closeFilePicker)
          }.padding(.horizontal, 13).frame(height: 44)
          SourceRule()
          if matches.isEmpty {
            Text(indexing ? "Looking for files…" : target.path.isEmpty ? "No files found" : "No matches. Press Return to open the exact path.")
              .font(.callout).foregroundStyle(.secondary).padding(16)
          } else {
            ScrollViewReader { proxy in
              ScrollView {
                VStack(spacing: 1) {
                  ForEach(Array(matches.enumerated()), id: \.element) { index, path in
                    Button { choose(path) } label: {
                      HStack(spacing: 8) {
                        SourceIcon(path: path)
                        Text((path as NSString).lastPathComponent).fontWeight(.medium).truncationMode(.middle).layoutPriority(1)
                        Text((path as NSString).deletingLastPathComponent).foregroundStyle(scheme.muted).truncationMode(.head)
                        Spacer(minLength: 2)
                        if let mark = files.marks.files[path] {
                          Text(mark).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(scheme.markInk(mark))
                        }
                        if index == selected { Image(systemName: "return").foregroundStyle(scheme.link) }
                      }.font(.system(size: 12)).lineLimit(1).padding(.horizontal, 9).frame(height: 31)
                        .modifier(SourceSelection(selected: index == selected))
                    }.buttonStyle(.plain).id(index).help(path)
                  }
                }.padding(6).id(matchedQuery)
              }.frame(height: min(max(60, area.size.height - 135), CGFloat(min(10, matches.count) * 32 + 12)))
              .onChange(of: selected) { _, next in proxy.scrollTo(next) }
            }
          }
          SourceRule()
          HStack(spacing: 10) {
            if let error { Text(error) }
            else if files.index?.partial == true { Text("Partial results · Paste a path to open it") }
            else { Text("\(files.index?.paths.count ?? 0) files").help("Search skips dependencies, build caches and Git metadata. An exact path still works.") }
            Spacer(minLength: 0)
            Text("↑ ↓  Select").fixedSize()
            Text("↩  Open").fixedSize()
          }.font(.system(size: 11)).foregroundStyle(scheme.muted).lineLimit(1)
            .padding(.horizontal, 13).frame(height: 29).background(scheme.codeTree)
        }.background(scheme.codeBar)
          .clipShape(RoundedRectangle(cornerRadius: 11))
          .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.primary.opacity(0.13)) }
          .shadow(color: .black.opacity(0.27), radius: 20, y: 7)
          .frame(maxWidth: 530).padding(.horizontal, 15).padding(.top, 20)
      }
    }
    .task { focused = true; await scan() }
    .task(id: query + "#\(indexing)") { await search() }
    .onChange(of: files.quickStep) { old, new in
      if !matches.isEmpty { selected = (selected + new - old + matches.count) % matches.count }
    }
  }

  private func scan() async {
    let disk = files.tree.disk, hidden = files.tree.showHidden
    if let index = files.index, index.showHidden == hidden, Date().timeIntervalSince(index.indexed) < 45 {
      indexing = false
      return
    }
    let scan = Task.detached(priority: .userInitiated) { try FileIndex.scan(disk, showHidden: hidden) }
    do {
      let index = try await withTaskCancellationHandler { try await scan.value } onCancel: { scan.cancel() }
      guard !Task.isCancelled else { return }
      files.index = index
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
    indexing = false
  }

  private func search() async {
    let query = target.path
    let recent = files.recent + files.marks.changed.prefix(20)
    selected = 0
    if query.hasPrefix("/") { matchedQuery = query; matches = [query]; return }
    guard let index = files.index else {
      matchedQuery = query
      var unique: Set<String> = []
      matches = recent.filter { unique.insert($0).inserted && (query.isEmpty || $0.localizedCaseInsensitiveContains(query)) }
      return
    }
    let work = Task.detached(priority: .userInitiated) { try index.matches(query, recent: Array(recent)) }
    do {
      let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
      if !Task.isCancelled { matchedQuery = query; matches = result }
    } catch is CancellationError { }
    catch { self.error = error.localizedDescription }
  }

  private func open() {
    Task {
      if matchedQuery != target.path { await search() }
      guard files.quickOpen, matchedQuery == target.path else { return }
      if matches.indices.contains(selected) { choose(matches[selected]) }
      else if !target.path.isEmpty { choose(target.path) }
    }
  }

  private func choose(_ path: String) {
    guard space.filePicker === files else { return }
    files.quickOpen = false
    space.tab(explorer)
    files.open(files.absolute(path), line: target.line)
  }
}
