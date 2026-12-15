import SwiftUI
import AppKit

struct FilesPane<RootLabel: View>: View {
  @Bindable var files: WorkerFiles
  let fontSize: CGFloat
  @ViewBuilder let rootLabel: () -> RootLabel
  @State private var pathPresented = false
  @State private var destination = ""

  var body: some View {
    GeometryReader { geometry in
      let compact = geometry.size.width < 580
      VStack(spacing: 0) {
        toolbar(compact: compact)
        Divider()
        if let issue = files.issue {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(issue).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button { files.issue = nil } label: { Image(systemName: "xmark") }
              .buttonStyle(.plain).help("Dismiss message").accessibilityLabel("Dismiss message")
          }.padding(10).background(Color(nsColor: .controlBackgroundColor))
          Divider()
        }
        if compact {
          if files.browserVisible || files.selected == nil { browser }
          else { editor }
        } else {
          HSplitView {
            browser.frame(minWidth: 160, idealWidth: 235, maxWidth: 250)
            editor.frame(minWidth: 200, maxWidth: .infinity)
          }
        }
      }
      .background(Color(nsColor: .textBackgroundColor), ignoresSafeAreaEdges: [])
      .clipped()
    }
  }

  private func toolbar(compact: Bool) -> some View {
    HStack(spacing: 8) {
      if compact, files.selected != nil {
        Button { files.browserVisible.toggle() } label: {
          Image(systemName: files.browserVisible ? "doc.text" : "sidebar.left")
        }.help(files.browserVisible ? "Show editor" : "Browse files")
          .accessibilityLabel(files.browserVisible ? "Show editor" : "Browse files")
      }
      Image(systemName: "folder").foregroundStyle(.secondary)
      rootLabel()
      if let document = files.selected {
        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
        Text(String(document.path.dropFirst(files.root.count + (files.root == "/" ? 0 : 1))))
          .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(document.path)
      }
      Spacer(minLength: 0)
      if files.opening { ProgressView().controlSize(.small) }
      Button {
        destination = files.selected?.path ?? files.root + "/"
        pathPresented = true
      } label: { Image(systemName: "arrow.right.doc.on.clipboard") }
        .help("Open an absolute file path").accessibilityLabel("Open file by path")
        .popover(isPresented: $pathPresented) {
          VStack(alignment: .leading, spacing: 12) {
            Text("Open file in checkout").font(.headline)
            TextField("Absolute file path", text: $destination).textFieldStyle(.roundedBorder)
              .onSubmit { files.open(destination); pathPresented = false }
            HStack {
              Spacer()
              Button("Cancel") { pathPresented = false }
              Button("Open") { files.open(destination); pathPresented = false }.buttonStyle(.borderedProminent)
            }
          }.padding(16).frame(width: 340)
        }
      Menu {
        Button("Refresh folder", action: { files.browse(files.folder) })
        Toggle("Show hidden files", isOn: $files.showHidden)
        Divider()
        Button("Reload selected file from disk", action: files.reload).disabled(files.selected == nil)
        Button("Save selected file", action: files.save).disabled(files.selected?.isDirty != true)
      } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize().help("File options").accessibilityLabel("File options")
    }
    .buttonStyle(.borderless).font(.system(size: 12)).padding(.horizontal, 10).frame(height: 34)
    .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
  }

  private var browser: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Button(action: files.up) { Image(systemName: "chevron.left") }
          .disabled(files.folder == files.root).help("Enclosing folder").accessibilityLabel("Enclosing folder")
        Menu {
          Button((files.root as NSString).lastPathComponent) { files.browse(files.root) }
          ForEach(ancestors, id: \.self) { path in
            Button((path as NSString).lastPathComponent) { files.browse(path) }
          }
        } label: {
          Text((files.folder as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
        }.menuStyle(.borderlessButton).help(files.folder)
        Spacer(minLength: 0)
        if files.listing { ProgressView().controlSize(.mini) }
        else {
          Button { files.browse(files.folder) } label: { Image(systemName: "arrow.clockwise") }
            .help("Refresh folder").accessibilityLabel("Refresh folder")
        }
      }.buttonStyle(.borderless).font(.caption).padding(10)
      TextField("Filter this folder", text: $files.filter).textFieldStyle(.roundedBorder)
        .padding(.horizontal, 10).padding(.bottom, 8).accessibilityLabel("Filter this folder")
      Divider()
      ScrollViewReader { proxy in
        List {
          ForEach(files.visibleEntries) { entry in
            Button {
              if entry.directory { files.browse(entry.path) }
              else { files.open(entry.path) }
            } label: {
              HStack(spacing: 8) {
                Image(systemName: entry.blocked ? "link" : entry.directory ? "folder.fill" : "doc.text")
                  .foregroundStyle(entry.directory ? Color.accentColor : .secondary)
                  .frame(width: 16)
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if files.documents.contains(where: { $0.path == entry.path && $0.isDirty }) {
                  Circle().fill(Color.accentColor).frame(width: 5, height: 5).accessibilityLabel("Unsaved changes")
                }
                if entry.directory { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
              }.padding(.vertical, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(entry.blocked).id(entry.path)
              .help(entry.blocked ? "Symlinks and special files are not opened" : entry.path)
              .listRowBackground(files.selected?.path == entry.path ? Color.accentColor.opacity(0.12) : Color.clear)
          }
        }.listStyle(.plain)
        .onChange(of: files.listing, initial: true) { _, loading in
          if !loading, let path = files.selected?.path { proxy.scrollTo(path, anchor: .center) }
        }
        .overlay {
          if files.visibleEntries.isEmpty && !files.listing {
            Text(files.filter.isEmpty ? "No visible files" : "No matching files")
              .font(.caption).foregroundStyle(.secondary).allowsHitTesting(false)
          }
        }
      }
      Divider()
      HStack {
        Text("\(files.visibleEntries.count) items").foregroundStyle(.secondary)
        Spacer()
        Button { files.showHidden.toggle() } label: {
          Image(systemName: files.showHidden ? "eye" : "eye.slash")
        }.buttonStyle(.borderless).help(files.showHidden ? "Hide hidden files" : "Show hidden files")
          .accessibilityLabel(files.showHidden ? "Hide hidden files" : "Show hidden files")
      }.font(.caption).padding(.horizontal, 10).frame(height: 28)
    }.background(Color(nsColor: .controlBackgroundColor))
  }

  private var ancestors: [String] {
    guard files.folder != files.root else { return [] }
    var result: [String] = []
    var path = files.folder
    while path != files.root && path != "/" {
      result.insert(path, at: 0)
      path = (path as NSString).deletingLastPathComponent
    }
    return result
  }

  private var editor: some View {
    VStack(spacing: 0) {
      if let document = files.selected {
        ScrollViewReader { proxy in
          ScrollView(.horizontal) {
            HStack(spacing: 0) {
              ForEach(files.documents) { item in
                HStack(spacing: 6) {
                  Button { files.select(item) } label: {
                    HStack(spacing: 5) {
                      if item.isDirty { Circle().fill(Color.accentColor).frame(width: 6, height: 6) }
                      Text((item.path as NSString).lastPathComponent).lineLimit(1)
                    }.contentShape(Rectangle())
                  }.buttonStyle(.plain).help(item.path)
                    .accessibilityLabel("\((item.path as NSString).lastPathComponent)\(item.isDirty ? ", unsaved changes" : "")")
                  Button { files.close(item) } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Close \((item.path as NSString).lastPathComponent)")
                    .accessibilityLabel("Close \((item.path as NSString).lastPathComponent)")
                }.padding(.horizontal, 10).frame(height: 32).id(item.path)
                  .background(item === document ? Color.accentColor.opacity(0.12) : Color.clear)
                Divider().frame(height: 16)
              }
            }
          }.background(Color(nsColor: .windowBackgroundColor))
            .onChange(of: document.path, initial: true) { _, path in proxy.scrollTo(path) }
        }
        Divider()
        FilesEditor(document: document, fontSize: fontSize).id(document.path)
        Divider()
        HStack(spacing: 8) {
          Text(document.position).lineLimit(1).monospacedDigit().layoutPriority(1)
          Spacer(minLength: 0)
          Text(document.isDirty ? "Edited" : "Saved").lineLimit(1)
          Button(action: files.reload) { Image(systemName: "arrow.clockwise") }
            .help("Reload from disk").accessibilityLabel("Reload from disk")
          Button(action: files.save) { Image(systemName: "square.and.arrow.down") }
            .disabled(!document.isDirty).help("Save  ⌘S").accessibilityLabel("Save file")
        }.buttonStyle(.borderless).font(.caption).foregroundStyle(.secondary)
          .padding(.horizontal, 10).frame(height: 28).background(Color(nsColor: .windowBackgroundColor))
      } else {
        VStack(spacing: 10) {
          Image(systemName: "doc.text").font(.system(size: 30)).foregroundStyle(.tertiary)
          Text("Open a file").font(.headline)
          Text("Browse the worker’s checkout to edit a text file.")
            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }
}

private struct FilesEditor: NSViewRepresentable {
  let document: FilesDocument
  let fontSize: CGFloat
  func makeNSView(context: Context) -> NSScrollView { document.scroll }
  func updateNSView(_ view: NSScrollView, context: Context) {
    let editor = document.editor
    let font = NSFont.monospacedSystemFont(ofSize: max(10, min(fontSize, 32)), weight: .regular)
    if editor.font != font { editor.font = font }
    editor.textColor = .textColor
    editor.backgroundColor = .textBackgroundColor
    editor.insertionPointColor = .textColor
    view.needsLayout = true
  }
}
