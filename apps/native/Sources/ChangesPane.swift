import SwiftUI

/** Native, read-only Changes. The host owns pane identity, keyboard commands and Files routing. */
struct ChangesPane: View {
  let tower: Tower
  let card: Worker
  let fontSize: CGFloat
  let openFile: (String, Int?) -> Void
  @Environment(\.colorScheme) private var scheme
  @State private var reader = ChangesReader()
  @State private var repositoryID = ""
  @State private var fileID: String?
  @State private var filter = ""
  @State private var showFiles = true

  private var repository: ChangesRepository? { reader.repositories.first { $0.dir == repositoryID } ?? reader.repositories.first }
  private var files: [ChangesFile] {
    (repository?.files ?? []).filter { filter.isEmpty || $0.path.localizedCaseInsensitiveContains(filter) }
  }
  private var file: ChangesFile? { files.first { $0.path == fileID } ?? files.first }

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 0) {
        controls(width: geometry.size.width)
        Divider()
        if let error = reader.error {
          HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(error).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry") { refresh() }
          }.font(.callout).padding(10).background(Color.orange.opacity(0.08))
          Divider()
        }
        if reader.updated == nil && reader.loading {
          ProgressView("Reading changes…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if reader.repositories.isEmpty {
          ContentUnavailableView(reader.error == nil ? "No repositories" : "Changes unavailable",
                                 systemImage: "tray", description: Text(reader.error == nil ? "This worker has no repository changes to read." : "Retry after resolving the error above."))
        } else if geometry.size.width >= 650 && showFiles {
          HSplitView {
            fileList.frame(minWidth: 200, idealWidth: 220, maxWidth: 245)
            detail.frame(minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)
          }
        } else {
          VStack(spacing: 0) {
            compactNavigation
            Divider()
            detail
          }
        }
        Divider()
        footer
      }
      .background(Color(nsColor: .textBackgroundColor), ignoresSafeAreaEdges: [])
    }
    .task(id: tower.origin + "/" + card.id) {
      repositoryID = ""; fileID = nil; filter = ""
      reader.compare("all", tower: tower, id: card.id)
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(30)) } catch { break }
        refresh()
      }
    }
    .onDisappear { reader.stop() }
    // Native cards carry display status, including stuck/going-home qualifiers.
    .onChange(of: card.status) { _, _ in refresh() }
  }

  private func controls(width: CGFloat) -> some View {
    VStack(spacing: 8) {
      if reader.repositories.count > 1 && width < 500 {
        repositoryPicker
        HStack(spacing: 10) { scopePicker; refreshButton }
      } else {
        HStack(spacing: 10) {
          if reader.repositories.count > 1 { repositoryPicker }
          scopePicker
          refreshButton
        }
      }
    }.padding(10)
  }

  private var repositoryPicker: some View {
    Menu {
      ForEach(reader.repositories) { repo in
        Button {
          repositoryID = repo.dir; fileID = nil; filter = ""
        } label: {
          if repo.dir == repository?.dir { Label(repo.name, systemImage: "checkmark") }
          else { Text(repo.name) }
        }.help(repo.dir)
      }
    } label: {
      Text(repository?.name ?? "Repository").lineLimit(1).truncationMode(.middle)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }.accessibilityLabel("Repository").help(repository?.dir ?? "Repository")
  }

  private var scopePicker: some View {
    Menu {
      Button("All changes") { selectScope("all") }
      Button("Uncommitted") { selectScope("uncommitted") }
      ForEach(reader.repositories.filter { !$0.commits.isEmpty }) { repo in
        Section(repo.name) {
          ForEach(repo.commits) { commit in
            Button("\(commit.sha.prefix(7)) · \(commit.subject)") {
              // The same SHA can appear in more than one repository: the chosen
              // menu section, not a first-match lookup, determines its owner.
              repositoryID = repo.dir
              fileID = nil
              filter = ""
              selectScope(commit.sha)
            }
          }
        }
      }
    } label: {
      Text(scopeLabel).lineLimit(1).truncationMode(.tail)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }.accessibilityLabel("Compare changes: " + scopeLabel).help(scopeLabel)
  }

  private var scopeLabel: String {
    if reader.scope == "all" { return "All changes" }
    if reader.scope == "uncommitted" { return "Uncommitted" }
    let commit = repository?.commits.first { $0.sha == reader.scope }
    return String(reader.scope.prefix(7)) + (commit.map { " · " + $0.subject } ?? "")
  }

  private func selectScope(_ scope: String) {
    reader.compare(scope, tower: tower, id: card.id)
  }

  private var refreshButton: some View {
    HStack(spacing: 7) {
      if reader.loading { ProgressView().controlSize(.small) }
      Button(action: refresh) { Image(systemName: "arrow.clockwise") }
        .help("Refresh changes").accessibilityLabel("Refresh changes")
    }.fixedSize()
  }

  private var fileList: some View {
    VStack(spacing: 0) {
      TextField("Filter files", text: $filter).textFieldStyle(.roundedBorder).padding(8)
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 3) {
            ForEach(files) { item in
              Button { fileID = item.path } label: {
                HStack(alignment: .top, spacing: 7) {
                  Text(item.change.mark).font(.system(.caption, design: .monospaced).bold())
                    .foregroundStyle(statusColor(item)).frame(width: 14)
                  VStack(alignment: .leading, spacing: 3) {
                    Text((item.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                      .foregroundStyle(.primary)
                    let parent = (item.path as NSString).deletingLastPathComponent
                    if !parent.isEmpty {
                      Text(parent).font(.caption).foregroundStyle(scheme.muted).lineLimit(1).truncationMode(.middle)
                    }
                    stats(item)
                  }
                  Spacer(minLength: 0)
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(file?.path == item.path ? scheme.accentWash : .clear, in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                  RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(file?.path == item.path ? scheme.accent.opacity(0.62) : .clear, lineWidth: 1)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain).id(item.path).help(item.path)
              .accessibilityElement(children: .combine)
              .accessibilityAddTraits(file?.path == item.path ? .isSelected : [])
            }
          }.padding(.horizontal, 8).padding(.bottom, 8)
        }
        .focusable()
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onChange(of: file?.path) { _, path in
          if let path { proxy.scrollTo(path) }
        }
      }
    }.background(scheme.sidebarBackdrop, ignoresSafeAreaEdges: [])
  }

  private var compactNavigation: some View {
    VStack(spacing: 7) {
      TextField("Filter files", text: $filter).textFieldStyle(.roundedBorder)
      HStack {
        Picker("File", selection: Binding(get: { file?.path ?? "" }, set: { fileID = $0 })) {
          if files.isEmpty { Text("No files").tag("") }
          ForEach(files) { file in Text("\(file.change.mark)  \(file.path)").tag(file.path) }
        }.labelsHidden().accessibilityLabel("Changed file")
        Button { move(-1) } label: { Image(systemName: "chevron.up") }.disabled(fileIndex <= 0).help("Previous file").accessibilityLabel("Previous file")
        Button { move(1) } label: { Image(systemName: "chevron.down") }.disabled(fileIndex < 0 || fileIndex >= files.count - 1).help("Next file").accessibilityLabel("Next file")
      }
    }.padding(8)
  }

  @ViewBuilder private var detail: some View {
    if let repo = repository, let file {
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 6) {
          Text(file.path).font(.system(.callout, design: .monospaced).weight(.semibold)).textSelection(.enabled)
          if let from = file.from { Text("Renamed from \(from)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
          HStack {
            Text(file.change.rawValue.capitalized).foregroundStyle(statusColor(file))
            stats(file)
            Spacer(minLength: 4)
            if file.change != .deleted {
              Button("Open File") { openFile(absolutePath(repo, file), nil) }
                .help("Open the current file; historical line numbers may differ")
            }
          }.font(.caption)
        }.padding(12)
        Divider()
        if let message = file.omission {
          ContentUnavailableView(file.binary ? "Binary file" : "No diff preview", systemImage: file.binary ? "doc.zipper" : "doc.text", description: Text(message))
        } else {
          ChangesDiffText(file: file, identity: repo.dir + "/" + file.path + "@" + reader.scope,
                          fontSize: fontSize, canOpenLines: file.change != .deleted && (reader.scope == "all" || reader.scope == "uncommitted")) { line in
            openFile(absolutePath(repo, file), line)
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ContentUnavailableView(filter.isEmpty ? "No changes" : "No matching files", systemImage: filter.isEmpty ? "checkmark.circle" : "magnifyingglass",
                             description: Text(filter.isEmpty ? "There are no changed files in this repository and scope." : "Try a different file filter."))
    }
  }

  private var footer: some View {
    HStack(spacing: 8) {
      Button { showFiles.toggle() } label: { Image(systemName: "sidebar.left") }
        .buttonStyle(.plain).help("Toggle file sidebar in wide panes").accessibilityLabel("Toggle file sidebar")
      if let repo = repository {
        Text("\(repo.files.count) files · \(repo.shows == "all" ? "since " + repo.against : repo.shows == "uncommitted" ? "since HEAD" : String(repo.shows.prefix(7)))")
          .lineLimit(1).truncationMode(.middle)
        if repo.more > 0 { Text("\(repo.more) untracked omitted").foregroundStyle(.orange).help("Tower limits the number of untracked files returned.") }
      }
      Spacer(minLength: 0)
      if let date = reader.updated { Text(date, style: .time).help("Last successful refresh; refreshes every 30 seconds while open") }
    }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 7)
  }

  private func stats(_ file: ChangesFile) -> some View {
    HStack(spacing: 5) {
      if file.binary { Text("Binary").foregroundStyle(.secondary) }
      else {
        Text("+\(file.added)").foregroundStyle(Color(nsColor: .systemGreen))
        Text("−\(file.removed)").foregroundStyle(Color(nsColor: .systemRed))
      }
    }.font(.system(.caption, design: .monospaced)).accessibilityLabel("\(file.added) added, \(file.removed) removed")
  }
  private func statusColor(_ file: ChangesFile) -> Color {
    switch file.change { case .added: return Color(nsColor: .systemGreen); case .deleted: return Color(nsColor: .systemRed); case .modified: return .secondary; case .renamed: return .accentColor }
  }
  private var fileIndex: Int { files.firstIndex { $0.path == file?.path } ?? -1 }
  private func move(_ offset: Int) { let next = fileIndex + offset; if files.indices.contains(next) { fileID = files[next].path } }
  private func absolutePath(_ repo: ChangesRepository, _ file: ChangesFile) -> String { URL(fileURLWithPath: repo.dir).appendingPathComponent(file.path).standardized.path }
  private func refresh() { reader.refresh(tower: tower, id: card.id) }
}
