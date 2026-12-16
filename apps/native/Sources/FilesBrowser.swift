import SwiftUI

struct FilesBrowser<RootLabel: View>: View {
  let files: WorkerFiles
  @Bindable var tree: FilesTree
  let close: () -> Void
  let inspect: (String) -> Void
  let edit: (String) -> Void
  @ViewBuilder let rootLabel: () -> RootLabel
  @Environment(\.colorScheme) private var scheme
  @Environment(\.keyLabels) private var keyLabels
  @FocusState private var focused: Bool
  @State private var pendingReveal: String?

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 3) {
        SourceButton(symbol: "sidebar.left", title: "Hide explorer", selected: true, action: close)
        rootLabel().font(.system(size: 12)).padding(.leading, 3)
        Spacer(minLength: 0)
        if !tree.loading.isEmpty { ProgressView().controlSize(.mini).frame(width: 26) }
        else { SourceButton(symbol: "arrow.clockwise", title: "Refresh folders") { files.index = nil; tree.refresh() } }
        SourceButton(symbol: "rectangle.compress.vertical", title: "Collapse all folders", action: tree.collapse)
          .disabled(tree.expanded.isEmpty)
      }.padding(.horizontal, 8).frame(height: 39).background(scheme.codeBar)
      SourceRule()
      Button {
        files.sidebarOverlay = false
        files.quickOpen = true
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
          Text("Quick Open").lineLimit(1)
          Spacer(minLength: 2)
          Text(keyLabels["quick-open"] ?? "").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }.font(.system(size: 12)).foregroundStyle(scheme.muted).padding(.horizontal, 8)
          .frame(height: 25).background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
          .modifier(SourceSelection(selected: false))
      }.buttonStyle(.plain).padding(.horizontal, 9).frame(height: 39).help("Open a file by name or path  ⌘P")
      SourceRule()
      if let error = tree.error {
        SourceMessage(message: error, actionName: "Retry", action: tree.refresh)
      }
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(tree.rows) { row in
              let item = row.entry
              let relative = files.relative(item.path)
              let current = (focused ? tree.cursor : files.selected?.path) == item.path
              let mark = files.marks.files[relative]
              let dirty = files.documents.contains { $0.path == item.path && $0.isDirty }
              Button { activate(item) } label: {
                FilesTreeLabel(row: row, expanded: tree.expanded.contains(item.path), selected: current,
                               modified: files.marks.folders.contains(relative), mark: mark, dirty: dirty)
              }.buttonStyle(.plain).disabled(item.blocked).id(item.path)
                .help(item.blocked ? "Links and special files can’t be opened" : relative)
                .accessibilityLabel(relative + (dirty ? ", unsaved changes" : ""))
                .accessibilityAddTraits(current ? .isSelected : [])
                .contextMenu {
                  if item.directory {
                    Button(tree.expanded.contains(item.path) ? "Collapse Folder" : "Expand Folder") { tree.toggle(item.path) }
                  } else {
                    Button("Open File") { files.open(item.path) }
                    if mark != nil { Button("Show Changes") { inspect(relative) } }
                  }
                  Divider()
                  Button("Copy Relative Path") { SourceClipboard.copy(relative) }
                  Button("Copy Full Path") { SourceClipboard.copy(item.path) }
                  Button("Open in Editor") { edit(item.path) }
                  Button("Reveal in Finder") { files.revealInFinder(item.path) }
                }
            }
          }.padding(5)
        }
        .overlay {
          if tree.rows.isEmpty && tree.loading.isEmpty && tree.error == nil {
            Text("No visible files").font(.callout).foregroundStyle(.secondary)
          }
        }
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(.downArrow) { tree.move(1); return .handled }
        .onKeyPress(.upArrow) { tree.move(-1); return .handled }
        .onKeyPress(.leftArrow) { tree.ascend(); return .handled }
        .onKeyPress(.rightArrow) { tree.descend(); return .handled }
        .onKeyPress(.return) {
          if let row = tree.rows.first(where: { $0.id == tree.cursor }), !row.entry.blocked { activate(row.entry) }
          return .handled
        }
        .onChange(of: tree.cursor, initial: true) { _, path in
          pendingReveal = nil
          if let path {
            if !tree.loading.isEmpty && path == files.selected?.path { pendingReveal = path }
            else { proxy.scrollTo(path, anchor: path == files.selected?.path ? .center : nil) }
          }
        }
        .onChange(of: tree.loading) { _, loading in
          if loading.isEmpty, let path = pendingReveal {
            pendingReveal = nil
            proxy.scrollTo(path, anchor: .center)
          }
        }
      }
      SourceRule()
      HStack(spacing: 5) {
        if !files.marks.files.isEmpty {
          Image(systemName: "arrow.triangle.branch").foregroundStyle(scheme.modifiedInk)
          Text("\(files.marks.files.count) changed")
        } else { Text("\(tree.rows.count) items") }
        Spacer(minLength: 0)
        SourceButton(symbol: tree.showHidden ? "eye" : "eye.slash", title: tree.showHidden ? "Hide hidden files" : "Show hidden files",
                     selected: tree.showHidden) { tree.showHidden.toggle() }
      }.font(.system(size: 11)).foregroundStyle(scheme.muted)
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 27).background(scheme.codeBar)
    }.background(scheme.codeTree, ignoresSafeAreaEdges: [])
  }

  private func activate(_ item: FilesEntry) {
    tree.cursor = item.path
    if item.directory { focused = true; tree.toggle(item.path) }
    else { files.open(item.path) }
  }
}

private struct FilesTreeLabel: View {
  let row: FilesRow
  let expanded, selected, modified: Bool
  let mark: String?
  let dirty: Bool
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let entry = row.entry
    let indent = CGFloat(min(8, row.depth)) * 14
    HStack(spacing: 5) {
      if entry.directory {
        SourceFolderLabel(name: entry.name, expanded: expanded)
      } else {
        if entry.blocked { Image(systemName: "link").frame(width: 16) }
        else { SourceIcon(path: entry.path) }
        Text(entry.name).font(.system(size: 12, weight: selected ? .medium : .regular))
          .lineLimit(1).truncationMode(.middle).foregroundStyle(mark.map { scheme.markInk($0) } ?? .primary)
      }
      Spacer(minLength: 0)
      if dirty { Circle().fill(scheme.accent).frame(width: 6, height: 6) }
      if modified { Circle().fill(scheme.modifiedInk).frame(width: 5, height: 5).padding(.trailing, 4) }
      if let mark {
        Text(mark).font(.system(size: 11, weight: .semibold, design: .monospaced))
          .foregroundStyle(scheme.markInk(mark)).frame(width: 13)
      }
    }.padding(.leading, (entry.directory ? 6 : 22) + indent).padding(.trailing, 7)
      .frame(height: 25).frame(maxWidth: .infinity, alignment: .leading)
      .background(alignment: .leading) {
        ForEach(0..<min(8, row.depth), id: \.self) { level in
          Rectangle().fill(scheme.codeRule).frame(width: 1).offset(x: CGFloat(level * 14 + 11))
        }
      }.modifier(SourceSelection(selected: selected))
  }
}
