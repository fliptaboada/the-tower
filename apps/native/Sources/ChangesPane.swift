import SwiftUI

/** The selection survives trips to the editor. Git reads belong to the visible
 * pane, and one viewer store holds marks for native and embedded Changes. */
struct ChangesPane: View {
  let tower: Tower
  let card: Worker
  let space: Workspace
  @Bindable var position: ChangesSelection
  let reload: Int
  @Environment(\.colorScheme) private var scheme
  @State private var scoped = ChangesReader()
  private var reader: ChangesReader { position.scope == "all" ? position.all : scoped }
  @State private var marks: [String: String] = [:]
  @State private var marksKey = ""
  @State private var presentingTree = false
  @State private var presentingFiles = false
  @State private var pendingMark = false
  @State private var markError: String?

  private var repo: ChangesRepository? { reader.repositories.first { $0.dir == position.repositoryID } ?? reader.repositories.first }
  private var files: [ChangesFile] {
    guard let repo else { return [] }
    if !position.unviewedOnly && position.filter.isEmpty { return repo.files }
    return repo.files.filter {
      (!position.unviewedOnly || !viewed($0)) &&
        (position.filter.isEmpty || $0.path.localizedCaseInsensitiveContains(position.filter))
    }
  }
  private var file: ChangesFile? { files.first { $0.path == position.fileID } ?? files.first }
  private var split: Bool { space.store?.splitDiff == true }
  private var treeThreshold: CGFloat { split ? 960 : 650 }
  private var reviewKey: String { repo?.viewedKey ?? "" }
  private func viewed(_ file: ChangesFile) -> Bool { marksKey == reviewKey && marks[file.path] == file.hash }

  var body: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      let wide = width >= treeThreshold
      let tree = wide && !position.hideList
      VStack(spacing: 0) {
        toolbar(width, tree: tree, wide: wide)
        SourceRule()
        if let error = reader.error {
          SourceMessage(message: error, actionName: "Retry", action: refresh)
        }
        if let markError {
          SourceMessage(message: markError, actionName: "Retry") { Task { await readMarks() } }
        }
        if reader.updated == nil && reader.loading {
          ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if reader.repositories.isEmpty {
          SourceEmpty(symbol: "tray", title: "No repository changes available",
                      detail: "Choose a worker with a Git checkout to review its changes.")
        } else {
          SourcePanel(width: $position.width, visible: tree, available: width) {
            fileList
          } detail: {
            detail(width: width - (tree ? min(position.width, width * 0.48) : 0))
          }
        }
        SourceRule()
        footer(width)
      }.background(scheme.codeCanvas, ignoresSafeAreaEdges: [])
    }
    .task(id: position.scope) {
      await reader.follow(position.scope, tower: tower, card: card)
    }
    .task(id: reviewKey + "#\(space.store?.reviewRevision ?? 0)") { await readMarks() }
    .onChange(of: scoped.scope) { old, scope in
      if scope == "all", position.scope == old { position.scope = scope }
    }
    .onChange(of: card.rawStatus) { _, _ in reader.followStatus(card, tower: tower) }
    .onChange(of: position.steps) { old, new in move(new - old) }
    .onChange(of: position.advance) { _, _ in markAndAdvance() }
    .onChange(of: reload) { _, _ in refresh() }
    .onChange(of: space.editors.saved) { _, revision in reader.saved(revision, tower: tower, id: card.id) }
  }

  private func toolbar(_ width: CGFloat, tree: Bool, wide: Bool) -> some View {
    HStack(spacing: 6) {
      SourceButton(symbol: "sidebar.left", title: tree ? "Hide changed files" : "Show changed files", selected: tree) {
        if wide { position.hideList.toggle() } else { presentingTree.toggle() }
      }.popover(isPresented: $presentingTree, arrowEdge: .bottom) { fileList.frame(width: 305, height: 380) }
      if reader.repositories.count > 1 && width < 480 {
        compactPicker
      } else {
        if reader.repositories.count > 1 { repositoryPicker }
        scopePicker
      }
      if let repo, width > 675 {
        Divider().frame(height: 15).padding(.horizontal, 3)
        Text("\(repo.files.count) \(repo.files.count == 1 ? "file" : "files")")
          .foregroundStyle(scheme.muted).fixedSize()
        SourceTotals(added: repo.files.reduce(0) { $0 + $1.added }, removed: repo.files.reduce(0) { $0 + $1.removed })
          .padding(.leading, 3)
      }
      Spacer(minLength: 0)
      if width > 550 {
        SourceButton(symbol: "magnifyingglass", title: "Find in diff  ⌘F") { position.navigation.find() }
        SourceButton(symbol: "return.left", title: "Wrap long lines", selected: position.wrap) {
          position.wrap.toggle()
        }
      }
      if width > 390 { layoutPicker(labels: width > 770) }
      if reader.loading { ProgressView().controlSize(.mini).frame(width: 26) }
      else { SourceButton(symbol: "arrow.clockwise", title: "Refresh changes  ⌘R", action: refresh) }
      options
    }.font(.system(size: 12)).padding(.horizontal, 9).frame(height: 39)
      .background(scheme.codeBar, ignoresSafeAreaEdges: [])
  }

  private var compactPicker: some View {
    Menu {
      Section("Repository") { repositoryItems }
      Section("Comparison") { scopeItems }
    } label: {
      Text((repo?.name ?? "") + " · " + (reader.scope == "all" ? "All" : reader.scope == "uncommitted" ? "Local" : String(reader.scope.prefix(7))))
        .lineLimit(1).truncationMode(.middle)
    }.menuStyle(.borderlessButton).frame(minWidth: 75, maxWidth: 160)
      .accessibilityLabel("Repository and comparison").help((repo?.name ?? "") + " · " + scopeLabel)
  }

  private var repositoryPicker: some View {
    Menu { repositoryItems } label: { menuLabel(repo?.name ?? "Repository", icon: "folder") }
      .menuStyle(.borderlessButton).frame(maxWidth: 140)
      .accessibilityLabel("Repository").help(repo?.dir ?? "Repository")
  }

  private var repositoryItems: some View {
    ForEach(reader.repositories) { item in
      Button {
        position.choose(item.dir)
        if reader.scope != "all" && reader.scope != "uncommitted" && !item.commits.contains(where: { $0.sha == reader.scope }) {
          selectScope("all")
        }
      } label: {
        Label(item.name, systemImage: item.dir == repo?.dir ? "checkmark" : "folder")
      }.help(item.dir)
    }
  }

  private var scopePicker: some View {
    Menu { scopeItems } label: { menuLabel(scopeLabel, icon: "arrow.triangle.branch") }
      .menuStyle(.borderlessButton)
      .frame(maxWidth: reader.scope == "all" ? 118 : reader.scope == "uncommitted" ? 143 : 270)
      .accessibilityLabel("Compare changes: " + scopeLabel).help(scopeLabel)
  }

  @ViewBuilder private var scopeItems: some View {
    Button { selectScope("all") } label: {
      Label("All changes", systemImage: reader.scope == "all" ? "checkmark" : "arrow.triangle.branch")
    }
    Button { selectScope("uncommitted") } label: {
      Label("Uncommitted", systemImage: reader.scope == "uncommitted" ? "checkmark" : "pencil")
    }
    ForEach(reader.repositories.filter { !$0.commits.isEmpty }) { repository in
      Section(repository.name) {
        ForEach(repository.commits) { commit in
          Button("\(commit.sha.prefix(7)) · \(commit.subject)") {
            position.choose(repository.dir)
            selectScope(commit.sha)
          }
        }
      }
    }
  }

  private func menuLabel(_ label: String, icon: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: icon).foregroundStyle(scheme.muted)
      Text(label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
    }.foregroundStyle(.primary)
  }

  private var scopeLabel: String {
    if reader.scope == "all" { return "All changes" }
    if reader.scope == "uncommitted" { return "Uncommitted" }
    let commit = repo?.commits.first { $0.sha == reader.scope }
    return String(reader.scope.prefix(7)) + (commit.map { " · " + $0.subject } ?? "")
  }

  private func selectScope(_ scope: String) {
    position.scope = scope
    position.filter = ""
    position.unviewedOnly = false
    position.hiddenFolders.removeAll()
  }

  private func layoutPicker(labels: Bool) -> some View {
    HStack(spacing: 1) {
      ForEach([false, true], id: \.self) { sideBySide in
        let label = sideBySide ? "Side by side" : "Unified"
        Button {
          Task {
            do { try await space.store?.setDiffLayout(split: sideBySide) }
            catch { space.issue = error.localizedDescription }
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: sideBySide ? "rectangle.split.2x1" : "rectangle.split.1x2")
            if labels { Text(label).font(.system(size: 11, weight: .medium)) }
          }.foregroundStyle(split == sideBySide ? Color.primary : scheme.muted)
            .padding(.horizontal, 8).frame(height: 23)
            .background(Color.primary.opacity(split == sideBySide ? 0.125 : 0), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
          .accessibilityAddTraits(split == sideBySide ? .isSelected : [])
      }
    }.padding(2).fixedSize().background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
  }

  private var options: some View {
    Menu {
      Button("Find in Diff", action: position.navigation.find)
      Button(split ? "Show Unified Diff" : "Show Side by Side") {
        Task {
          do { try await space.store?.setDiffLayout(split: !split) }
          catch { space.issue = error.localizedDescription }
        }
      }
      Toggle("Wrap Long Lines", isOn: $position.wrap)
      Toggle("Hide Viewed Files", isOn: $position.unviewedOnly)
      Divider()
      Button("Mark Viewed and Go to Next   ⌘↩", action: markAndAdvance).disabled(!canMark || file == nil)
      Button("Previous File") { move(-1) }.disabled(index <= 0)
      Button("Next File") { move(1) }.disabled(index < 0 || index + 1 >= files.count)
      if let file { fileActions(file) }
      Divider()
      Button("Use Web Changes for Reviews") { space.webChanges = true }
    } label: {
      Image(systemName: "ellipsis").frame(width: 23, height: 24)
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .help("Changes options").accessibilityLabel("Changes options")
  }

  private var fileList: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        SourceSearch(query: $position.filter, label: "Filter files")
        SourceButton(symbol: position.unviewedOnly ? "eye.slash" : "eye",
                     title: position.unviewedOnly ? "Show viewed files" : "Hide viewed files",
                     selected: position.unviewedOnly) { position.unviewedOnly.toggle() }
      }.padding(.leading, 10).padding(.trailing, 6).frame(height: 39)
      SourceRule()
      let activePath = file?.path
      let groups = Dictionary(grouping: files, by: \.parent)
      let folders = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 1) {
            ForEach(folders, id: \.self) { path in
              let expanded = !position.hiddenFolders.contains(path)
              let items = groups[path] ?? []
              if !path.isEmpty {
                Button {
                  if expanded { position.hiddenFolders.insert(path) } else { position.hiddenFolders.remove(path) }
                } label: {
                  HStack {
                    SourceFolderLabel(name: path, expanded: expanded)
                    Spacer(minLength: 4)
                    Text("\(items.count)").font(.system(size: 11)).foregroundStyle(.secondary)
                  }.padding(.leading, 6).padding(.trailing, 10).frame(height: 26)
                    .modifier(SourceSelection(selected: false))
                }.buttonStyle(.plain).help(path)
              }
              if expanded {
                ForEach(items) { item in
                  ChangedFileRow(item: item, selected: item.path == activePath, viewed: viewed(item)) {
                    position.pick(item)
                    presentingTree = false
                    presentingFiles = false
                  }.contextMenu { fileActions(item) }.id(item.path)
                }
              }
            }
          }.padding(6)
        }
        .focusable().focusEffectDisabled()
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.return) { if let file { open(file) }; return .handled }
        .onChange(of: file?.path, initial: true) { _, path in if let path { proxy.scrollTo(path) } }
        .overlay {
          if files.isEmpty { Text("No matching files").font(.caption).foregroundStyle(.secondary) }
        }
      }
    }.background(scheme.codeTree, ignoresSafeAreaEdges: [])
  }

  @ViewBuilder private func fileActions(_ item: ChangesFile) -> some View {
    Button(viewed(item) ? "Mark as Unviewed" : "Mark as Viewed") { toggle(item) }.disabled(!canMark)
    Button("Open in Files") { open(item) }.disabled(item.change == .deleted)
    if let repo, item.change != .deleted {
      Button("Open in Editor") { space.openPath("edit", path: repo.absolute(item)) }
      Button("Reveal in Finder") { space.openPath("reveal", path: repo.absolute(item)) }
    }
    Button("Copy Relative Path") { SourceClipboard.copy(item.path) }
    if let repo { Button("Copy Full Path") { SourceClipboard.copy(repo.absolute(item)) } }
  }

  @ViewBuilder private func detail(width: CGFloat) -> some View {
    if let repo, let file {
      VStack(spacing: 0) {
        fileHeader(file, width: width)
        SourceRule()
        if let from = file.from {
          Text("Renamed from \(from)").font(.caption).foregroundStyle(scheme.muted).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
        }
        if let message = file.omission {
          SourceEmpty(symbol: file.binary ? "doc.zipper" : "doc.text", title: file.binary ? "Binary file" : "No text changes", detail: message)
        } else {
          ChangesDiffText(file: file, identity: repo.viewedKey + "/" + file.path, fontSize: space.fontSize,
                          canOpenLines: file.change != .deleted && repo.current, split: split, wrap: position.wrap,
                          navigation: position.navigation) { line in
            space.openInFiles(repo.absolute(file), line: line)
          }.id(repo.viewedKey + "/" + file.path)
        }
      }
    } else {
      let filtered = !position.filter.isEmpty || position.unviewedOnly
      VStack(spacing: 0) {
        Spacer()
        SourceEmpty(symbol: filtered && !position.filter.isEmpty ? "magnifyingglass" : "checkmark.circle",
                    title: !position.filter.isEmpty ? "No matching files" : position.unviewedOnly ? "All files viewed" : "No changes",
                    detail: filtered ? "Show all files in this comparison." : "This checkout has no changes in the selected comparison.")
          .fixedSize(horizontal: false, vertical: true)
        if filtered {
          Button("Show All Files") { position.filter = ""; position.unviewedOnly = false }
        }
        Spacer()
      }
    }
  }

  private func fileHeader(_ item: ChangesFile, width: CGFloat) -> some View {
    let marked = viewed(item)
    return HStack(spacing: 6) {
      Button { presentingFiles.toggle() } label: {
        HStack(spacing: 6) {
          SourcePath(path: item.path)
          Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }.padding(.horizontal, 3).frame(height: 26).modifier(SourceSelection(selected: false))
      }.buttonStyle(.plain)
        .help(item.path).accessibilityLabel("Changed file: " + item.path)
        .popover(isPresented: $presentingFiles, arrowEdge: .bottom) { fileList.frame(width: 310, height: 380) }
      if width > 550 && !item.binary { SourceTotals(added: item.added, removed: item.removed) }
      Spacer(minLength: 0)
      if width > 355 {
        HStack(spacing: 0) {
          SourceButton(symbol: "chevron.up", title: "Previous file  ⌘⌥↑") { move(-1) }.disabled(index <= 0)
          SourceButton(symbol: "chevron.down", title: "Next file  ⌘⌥↓") { move(1) }.disabled(index + 1 >= files.count)
        }
        Divider().frame(height: 15)
      }
      Group {
        if width > 455 {
          SourceAction(title: "Viewed", symbol: marked ? "checkmark.circle.fill" : "circle", selected: marked) { toggle(item) }
        } else {
          SourceButton(symbol: marked ? "checkmark.circle.fill" : "circle", title: "Mark as viewed", selected: marked) { toggle(item) }
        }
      }.disabled(!canMark).help(marked ? "Mark as unviewed" : "Mark this version as viewed. Use ⌘↩ to mark and advance.")
      if item.change != .deleted {
        if width > 655 {
          SourceAction(title: "Open in Files", symbol: "square.and.pencil") { open(item) }
        } else {
          SourceButton(symbol: "square.and.pencil", title: "Open in Files") { open(item) }
        }
      }
    }.padding(.horizontal, 10).frame(height: 39).background(scheme.codeBar, ignoresSafeAreaEdges: [])
      .contextMenu { fileActions(item) }
  }

  private func footer(_ width: CGFloat) -> some View {
    HStack(spacing: 8) {
      if let repo {
        let total = repo.files.count
        let count = repo.files.filter(viewed).count
        if total > 0 {
          if width > 500 {
            ProgressView(value: Double(count), total: Double(total)).progressViewStyle(.linear)
              .controlSize(.small).frame(width: 65).tint(scheme.addedInk)
          }
          Text("\(count) of \(total) viewed").fixedSize()
        }
        if repo.more > 0 { Text("\(repo.more) untracked omitted").foregroundStyle(.orange) }
        if width > 475 {
          Divider().frame(height: 13)
          Image(systemName: "arrow.triangle.branch")
          Text(repo.shows == "all" ? repo.against : repo.shows == "uncommitted" ? "HEAD" : String(repo.shows.prefix(7)))
            .lineLimit(1).truncationMode(.middle)
        }
      }
      Spacer(minLength: 0)
      if let count = file?.hunks?.count, count > 1 {
        Text("\(count) hunks").fixedSize()
        HStack(spacing: 0) {
          SourceButton(symbol: "arrow.up", title: "Previous hunk  ⌥↑") { position.navigation.move(-1) }
          SourceButton(symbol: "arrow.down", title: "Next hunk  ⌥↓") { position.navigation.move(1) }
        }
      }
      if width > 660, let date = reader.updated {
        Divider().frame(height: 13)
        Text("Updated \(date, style: .time)").help("Refreshes every 30 seconds and when the worker’s status changes")
      }
    }.font(.system(size: 11)).foregroundStyle(scheme.muted).monospacedDigit()
      .padding(.horizontal, 12).frame(height: 27).background(scheme.codeBar, ignoresSafeAreaEdges: [])
  }

  private var canMark: Bool { !pendingMark && !marksKey.isEmpty && marksKey == reviewKey }
  private func readMarks() async {
    guard let store = space.store, store.reviewRevision > 0, !reviewKey.isEmpty else { return }
    let key = reviewKey
    do {
      let saved = try await store.marks(key)
      guard !Task.isCancelled, key == reviewKey else { return }
      marksKey = key
      marks = saved
      markError = nil
    } catch {
      if !Task.isCancelled { markError = error.localizedDescription }
    }
  }

  private func toggle(_ item: ChangesFile) { mark(item) {} }

  private func mark(_ item: ChangesFile, done: @escaping () -> Void) {
    guard let repo, let store = space.store, canMark else { return }
    pendingMark = true
    Task {
      defer { pendingMark = false }
      do {
        try await store.toggleMark(item, in: repo)
        if reviewKey == repo.viewedKey { done() }
      }
      catch { markError = error.localizedDescription }
    }
  }

  private func markAndAdvance() {
    guard let file, canMark else { return }
    let visible = files
    let rest = visible.dropFirst(index + 1) + visible.prefix(index)
    let next = rest.first { !viewed($0) }
    let previous = position.fileID
    let advance = {
      if let next, position.fileID == previous { position.pick(next) }
    }
    if viewed(file) { advance() }
    else { mark(file, done: advance) }
  }

  private var index: Int {
    let path = file?.path
    return files.firstIndex { $0.path == path } ?? -1
  }
  private func move(_ delta: Int) {
    let next = index + delta
    if files.indices.contains(next) { position.pick(files[next]) }
  }
  private func open(_ item: ChangesFile) {
    guard let repo, item.change != .deleted else { return }
    presentingTree = false
    presentingFiles = false
    space.openInFiles(repo.absolute(item))
  }
  private func refresh() { reader.refresh(tower: tower, id: card.id) }
}

private struct ChangedFileRow: View {
  let item: ChangesFile
  let selected, viewed: Bool
  let select: () -> Void
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Button(action: select) {
      HStack(spacing: 6) {
        SourceIcon(path: item.path)
        Text(item.name).strikethrough(item.change == .deleted)
          .foregroundStyle(viewed && !selected ? scheme.muted : Color.primary)
          .font(.system(size: 12, weight: selected ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 1)
        if viewed {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(scheme.addedInk)
        } else if !item.binary && item.name.count <= 16 { SourceTotals(added: item.added, removed: item.removed) }
        Text(item.change.mark).foregroundStyle(scheme.markInk(item.change.mark))
          .font(.system(size: 11, weight: .semibold, design: .monospaced)).frame(width: 13)
      }.padding(.leading, item.parent.isEmpty ? 20 : 36).padding(.trailing, 7).frame(height: 27)
        .modifier(SourceSelection(selected: selected))
    }.buttonStyle(.plain).help(item.path).accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityLabel(item.path + ", " + item.change.rawValue + (viewed ? ", viewed" : ""))
  }
}
