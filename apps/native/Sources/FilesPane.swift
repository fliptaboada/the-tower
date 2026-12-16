import SwiftUI
import AppKit

struct FilesPane<RootLabel: View>: View {
  @Bindable var files: WorkerFiles
  let fontSize: CGFloat
  let focus: () -> Void
  let multiple: Bool
  let inspect: (String) -> Void
  let edit: (String) -> Void
  @ViewBuilder let rootLabel: () -> RootLabel
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    GeometryReader { area in
      let wide = area.size.width >= 650
      let tree = wide && !files.tree.hidden
      let width = area.size.width - (tree ? min(files.tree.width, area.size.width * 0.48) : 0)
      VStack(spacing: 0) {
        if let issue = files.issue {
          SourceMessage(message: issue, actionName: "Dismiss") { files.issue = nil }
        }
        SourcePanel(width: Bindable(files.tree).width, visible: tree, available: area.size.width) {
          browser { files.tree.hidden = true }
        } detail: {
          VStack(spacing: 0) {
            tabs(width: width, tree: tree, wide: wide)
            SourceRule()
            if let document = files.selected {
              breadcrumb(document, width: width)
                .task(id: document.path) { await files.watch(document) }
              SourceRule()
              if let message = document.diskNotice, files.issue == nil {
                SourceMessage(message: message + (document.isDirty ? " Your edits are still here." : ""),
                              actionName: document.isDirty ? "Reload…" : "Reload", action: files.reload)
              }
              switch document.content {
              case .picture(let picture):
                FilesImageViewer(document: document, picture: picture).id(document.path)
              case .text(let format):
                if document.preview {
                  FilesArticle(document: document, size: fontSize, files: files).id(document.path)
                } else {
                  FilesEditor(document: document, fontSize: fontSize, wrap: files.wrap, focus: focus)
                    .id(document.path)
                }
                SourceRule()
                status(document, format: format, width: width)
              }
            } else { FilesWelcome(files: files) }
          }
        }
      }.background(scheme.codeCanvas, ignoresSafeAreaEdges: [])
        .overlay(alignment: .leading) {
          if !tree && files.sidebarOverlay {
            Color.black.opacity(0.24).onTapGesture { files.sidebarOverlay = false; files.refocus += 1 }
            browser { files.sidebarOverlay = false; files.refocus += 1 }
              .frame(width: min(290, area.size.width - 16))
              .shadow(color: .black.opacity(0.26), radius: 12, x: 6)
          }
        }
        .onChange(of: tree) { _, shown in if shown { files.sidebarOverlay = false } }
        .clipped()
    }
  }

  private func browser(_ close: @escaping () -> Void) -> some View {
    FilesBrowser(files: files, tree: files.tree, close: close, inspect: inspect, edit: edit, rootLabel: rootLabel)
  }

  private func tabs(width: CGFloat, tree: Bool, wide: Bool) -> some View {
    HStack(spacing: 2) {
      if !tree {
        SourceButton(symbol: "sidebar.left", title: "Show explorer") {
          if wide { files.tree.hidden = false } else { files.sidebarOverlay = true }
        }.padding(.leading, 6)
      }
      if files.documents.isEmpty {
        Text("Files").font(.system(size: 12, weight: .medium)).foregroundStyle(scheme.muted).padding(.leading, 10)
        Spacer(minLength: 0)
      } else {
        ScrollViewReader { proxy in
          ScrollView(.horizontal) {
            HStack(spacing: 0) {
              ForEach(files.documents) { document in
                FilesTab(files: files, document: document, active: document === files.selected)
                  .id(document.path).contextMenu { tabMenu(document) }
                Rectangle().fill(scheme.codeRule).frame(width: 1)
              }
            }
          }.scrollIndicators(.hidden)
            .onChange(of: files.selected?.path, initial: true) { _, path in if let path { proxy.scrollTo(path) } }
        }
      }
      if files.opening { ProgressView().controlSize(.mini).frame(width: 26) }
      if !tree { SourceButton(symbol: "magnifyingglass", title: "Quick Open  ⌘P") { files.quickOpen = true } }
      if let document = files.selected {
        if document.isMarkdown {
          SourceButton(symbol: document.preview ? "chevron.left.forwardslash.chevron.right" : "eye",
                       title: document.preview ? "Show source  ⇧⌘V" : "Preview Markdown  ⇧⌘V",
                       selected: document.preview, action: files.togglePreview)
        }
        if document.isText, width > 385 {
          SourceButton(symbol: "doc.text.magnifyingglass", title: "Find in file  ⌘F") { document.visibleEditor?.showCodeFindBar() }
          if !document.preview {
            SourceButton(symbol: "return.left", title: "Wrap long lines", selected: files.wrap) { files.wrap.toggle() }
          }
        }
        if document.isDirty {
          SourceAction(title: "Save", symbol: "square.and.arrow.down", action: files.save).help("Save  ⌘S")
        }
      }
      options.padding(.trailing, 8)
    }.frame(height: 39).background(scheme.codeBar, ignoresSafeAreaEdges: [])
  }

  private func breadcrumb(_ document: FilesDocument, width: CGFloat) -> some View {
    let path = files.relative(document.path)
    let parent = (path as NSString).deletingLastPathComponent
    let parts = parent.split(separator: "/").map(String.init)
    return HStack(spacing: 5) {
      if multiple || width > 700 {
        rootLabel().frame(maxWidth: multiple ? 117 : nil)
        separator
      }
      if !parts.isEmpty {
        if parts.count > 3 || width < 480 {
          Text(parts.joined(separator: "  ›  ")).truncationMode(.head).foregroundStyle(scheme.muted)
          separator
        } else {
          ForEach(parts.indices, id: \.self) { index in
            let folder = files.absolute(parts[...index].joined(separator: "/"))
            Button { revealFolder(folder, width: width) } label: {
              Text(parts[index]).foregroundStyle(scheme.muted).padding(.horizontal, 3).frame(height: 22)
                .modifier(SourceSelection(selected: false))
            }.buttonStyle(.plain).help("Show \(parts[index]) in explorer")
            separator
          }
        }
      }
      SourceIcon(path: path)
      Text((path as NSString).lastPathComponent).fontWeight(.medium).truncationMode(.middle).layoutPriority(1)
      Spacer(minLength: 0)
      if let mark = files.marks.files[path] {
        Button { inspect(path) } label: {
          HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.branch")
            if width > 465 { Text("Show changes") } else { Text(mark) }
          }.font(.system(size: 11, weight: .medium)).foregroundStyle(scheme.markInk(mark))
            .padding(.horizontal, 6).frame(height: 22).modifier(SourceSelection(selected: false))
        }.fixedSize().buttonStyle(.plain).help("See this file in Changes").accessibilityLabel("Show changes for " + path)
      }
      if width > 465 {
        SourceButton(symbol: "doc.on.doc", title: "Copy relative path") { SourceClipboard.copy(path) }
      }
    }.lineLimit(1).font(.system(size: 12)).padding(.horizontal, 10).frame(height: 39)
      .background(scheme.codeTree, ignoresSafeAreaEdges: []).help(document.path)
      .contextMenu { pathMenu(document.path) }
  }

  private var separator: some View {
    Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
  }

  private func revealFolder(_ folder: String, width: CGFloat) {
    files.tree.reveal(folder)
    if !files.tree.expanded.contains(folder) { files.tree.toggle(folder) }
    files.tree.hidden = false
    if width < 650 { files.sidebarOverlay = true }
  }

  private var options: some View {
    Menu {
      Button("Quick Open…   ⌘P") { files.quickOpen = true }
      Button("Refresh Explorer") { files.index = nil; files.tree.refresh() }
      Toggle("Show Hidden Files", isOn: Bindable(files.tree).showHidden)
      Toggle("Wrap Long Lines", isOn: $files.wrap)
      if let document = files.selected {
        Divider()
        if document.isText {
          Button("Find in File   ⌘F") { document.visibleEditor?.showCodeFindBar() }
          Button("Go to Line…   ⌃G") { files.goToLine = true }
          if document.isMarkdown { Button(document.preview ? "Show Source   ⇧⌘V" : "Preview Markdown   ⇧⌘V", action: files.togglePreview) }
          Button("Save   ⌘S", action: files.save).disabled(!document.isDirty)
        }
        Button("Reload from Disk   ⌘R", action: files.reload)
        Divider()
        tabMenu(document)
      }
    } label: {
      Image(systemName: "ellipsis").frame(width: 22, height: 26)
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("File options").accessibilityLabel("File options")
  }

  @ViewBuilder private func pathMenu(_ path: String) -> some View {
    Button("Copy Relative Path") { SourceClipboard.copy(files.relative(path)) }
    Button("Copy Full Path") { SourceClipboard.copy(path) }
    Button("Open in Editor") { edit(path) }
    Button("Reveal in Finder") { files.revealInFinder(path) }
  }

  @ViewBuilder private func tabMenu(_ document: FilesDocument) -> some View {
    let path = files.relative(document.path)
    if files.marks.files[path] != nil { Button("Show Changes") { inspect(path) } }
    pathMenu(document.path)
    Divider()
    Button("Close File") { files.close(document) }
    Button("Close Other Files") { files.closeOthers(keeping: document) }.disabled(files.documents.count < 2)
  }

  private func status(_ document: FilesDocument, format: FilesText, width: CGFloat) -> some View {
    return HStack(spacing: 10) {
      if document.isDirty { Circle().fill(scheme.accent).frame(width: 6, height: 6) }
      Text(document.isDirty ? "Edited" : document.diskNotice == nil ? "Saved" : "Changed on disk")
      if width >= 550 {
        Divider().frame(height: 13)
        Text(document.language)
        Text(format.bom ? "UTF-8 BOM" : "UTF-8")
        Text(format.newline == "\n" ? "LF" : format.newline == "\r" ? "CR" : "CRLF")
      }
      Spacer(minLength: 0)
      if width > 400 {
        Text("\(document.lineCount) lines")
        Divider().frame(height: 13)
      }
      Button {
        if document.preview { files.togglePreview() } else { files.goToLine = true }
      } label: {
        Text(document.preview ? "Show source" : document.position).padding(.horizontal, 4).frame(height: 22).modifier(SourceSelection(selected: false))
      }.buttonStyle(.plain).help("Go to line  ⌃G").accessibilityLabel("Go to line · " + document.position)
        .popover(isPresented: $files.goToLine, arrowEdge: .top) { FilesLinePicker(files: files, document: document) }
    }.font(.system(size: 11)).foregroundStyle(scheme.muted).monospacedDigit().lineLimit(1)
      .padding(.horizontal, 12).frame(height: 27).background(scheme.codeBar, ignoresSafeAreaEdges: [])
  }
}

private struct FilesTab: View {
  let files: WorkerFiles
  let document: FilesDocument
  let active: Bool
  @Environment(\.colorScheme) private var scheme
  @State private var hover = false
  private var name: String { (document.path as NSString).lastPathComponent }

  var body: some View {
    HStack(spacing: 5) {
      Button { files.select(document) } label: {
        HStack(spacing: 6) {
          SourceIcon(path: document.path)
          Text(name).font(.system(size: 12, weight: active ? .medium : .regular))
            .lineLimit(1).truncationMode(.middle).foregroundStyle(active ? Color.primary : scheme.muted)
            .frame(maxWidth: 195)
        }.padding(.leading, 12).frame(height: 39).contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityLabel(name + (document.isDirty ? ", edited" : ""))
        .accessibilityAddTraits(active ? .isSelected : [])
      Button { files.close(document) } label: {
        ZStack {
          if document.isDirty && !hover { Circle().fill(scheme.accent).frame(width: 7, height: 7) }
          else {
            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
              .foregroundStyle(scheme.muted).opacity(hover || active ? 1 : 0)
          }
        }.frame(width: 17, height: 19).modifier(SourceSelection(selected: false))
      }.buttonStyle(.plain).padding(.trailing, 7).help("Close \(name)").accessibilityLabel("Close \(name)")
    }.background(active ? scheme.codeCanvas : hover ? Color.primary.opacity(0.05) : .clear)
      .overlay(alignment: .top) { if active { Rectangle().fill(scheme.accent).frame(height: 2) } }
      .onHover { hover = $0 }.help(files.relative(document.path))
  }
}

private struct FilesLinePicker: View {
  let files: WorkerFiles
  let document: FilesDocument
  @State private var line = ""
  @FocusState private var focused: Bool
  var body: some View {
    HStack {
      TextField("Line 1–\(document.lineCount)", text: $line).textFieldStyle(.roundedBorder)
        .focused($focused).onSubmit(jump)
      Button("Go", action: jump).disabled(Int(line) == nil)
    }.padding(12).frame(width: 214).onAppear { focused = true }
  }
  private func jump() {
    guard let number = Int(line) else { return }
    files.goToLine = false
    document.go(to: number)
    files.refocus += 1
  }
}

private struct FilesWelcome: View {
  let files: WorkerFiles
  @Environment(\.colorScheme) private var scheme
  @Environment(\.keyLabels) private var keyLabels

  var body: some View {
    let recent = !files.recent.isEmpty
    let paths = recent ? files.recent : files.marks.changed
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 9) {
          Image(systemName: "folder").foregroundStyle(scheme.link)
          Text((files.root as NSString).lastPathComponent).fontWeight(.semibold).lineLimit(1)
        }.font(.system(size: 18))
        Button { files.quickOpen = true } label: {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            Text("Open a file by name or path")
            Spacer()
            Text(keyLabels["quick-open"] ?? "").foregroundStyle(scheme.muted)
          }.font(.system(size: 13)).padding(.horizontal, 13).frame(height: 38)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            .modifier(SourceSelection(selected: false))
        }.buttonStyle(.plain).padding(.top, 3)
        if !paths.isEmpty {
          Text(recent ? "Recent files" : "Changed files").font(.system(size: 12, weight: .medium))
            .foregroundStyle(scheme.muted).padding(.top, 17)
          VStack(spacing: 1) {
            ForEach(paths.prefix(8), id: \.self) { path in
              Button { files.open(files.absolute(path)) } label: {
                HStack(spacing: 8) {
                  SourceIcon(path: path)
                  Text((path as NSString).lastPathComponent).fontWeight(.medium).truncationMode(.middle).layoutPriority(1)
                  Text((path as NSString).deletingLastPathComponent).foregroundStyle(.secondary).truncationMode(.head)
                  Spacer(minLength: 0)
                  if let mark = files.marks.files[path] { Text(mark).foregroundStyle(scheme.markInk(mark)) }
                }.font(.system(size: 12)).lineLimit(1).padding(.horizontal, 8).frame(height: 29)
                  .modifier(SourceSelection(selected: false))
              }.buttonStyle(.plain).help(path)
            }
          }
        }
      }.frame(maxWidth: 410).padding(.horizontal, 25).padding(.top, 76)
        .frame(maxWidth: .infinity, alignment: .center)
    }
  }
}

private struct FilesEditor: NSViewRepresentable {
  let document: FilesDocument
  let fontSize: CGFloat
  let wrap: Bool
  let focus: () -> Void
  @Environment(\.colorScheme) private var scheme
  func makeNSView(context: Context) -> NSScrollView {
    (document.scroll as? FilesScrollView)?.attached = focus
    return document.scroll
  }
  func updateNSView(_ view: NSScrollView, context: Context) {
    document.configure(size: fontSize, dark: scheme == .dark, wrap: wrap)
  }
}

private extension FilesDocument {
  var language: String {
    let ext = (path as NSString).pathExtension.lowercased()
    switch ext {
    case "ts", "tsx": return "TypeScript"
    case "js", "jsx", "mjs", "cjs": return "JavaScript"
    case "md", "mdx", "markdown": return "Markdown"
    case "py": return "Python"
    case "rs": return "Rust"
    case "go": return "Go"
    case "rb": return "Ruby"
    case "sh", "zsh": return "Shell"
    case "swift": return "Swift"
    case "css", "scss", "html", "json", "xml", "sql", "toml", "yaml", "yml": return ext.uppercased()
    default: return ext.isEmpty ? "Plain text" : ext.uppercased()
    }
  }
}
