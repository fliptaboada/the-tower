import SwiftUI

extension Worker {
  // Only route files within this worker's own checkout. A floor can have nested repos.
  func root(containing path: String) -> Root? {
    roots.filter { path.hasPrefix($0.path == "/" ? "/" : $0.path + "/") }
      .max { $0.path.count < $1.path.count }
  }
}

/** One file browser per visited worker directory. Closing a split or switching workers
 * leaves unsaved buffers with the window that opened them. */
@MainActor @Observable final class SourceEditors: NSObject {
  private struct Key: Hashable {
    let worker, path: String
  }
  private var buffers: [Key: WorkerFiles] = [:]
  private var picks: [String: String] = [:]

  func root(for card: Worker) -> String {
    if let path = picks[card.id], card.roots.contains(where: { $0.path == path }) { return path }
    return card.cwd
  }

  func current(_ card: Worker) -> WorkerFiles? {
    buffers[Key(worker: card.id, path: root(for: card))]
  }

  @discardableResult func select(_ path: String, for card: Worker) -> WorkerFiles {
    let key = Key(worker: card.id, path: path)
    picks[card.id] = path
    if let files = buffers[key] { return files }
    let files = WorkerFiles(root: path)
    buffers[key] = files
    return files
  }

  var isDirty: Bool { buffers.values.contains(where: \.isDirty) }

  func edited(_ card: Worker) -> Bool {
    card.roots.contains { edited($0, for: card) }
  }

  func edited(_ root: Worker.Root, for card: Worker) -> Bool {
    buffers[Key(worker: card.id, path: root.path)]?.isDirty == true
  }

  func canClose() -> Bool { buffers.values.allSatisfy { $0.canClose() } }
}

extension Workspace {
  var currentFiles: WorkerFiles? {
    guard pane?.view == explorer, !shellFocused, let worker else { return nil }
    return editors.current(worker)
  }

  func openInFiles(_ path: String, line: Int? = nil) {
    guard let worker, let root = worker.root(containing: path) else {
      issue = "This file is outside the worker’s current checkout."
      return
    }
    let files = editors.select(root.path, for: worker)
    tab(explorer)
    files.open(path, line: line)
  }
}

struct WorkerEditor: View {
  let space: Workspace
  let card: Worker
  let focused: Bool

  var body: some View {
    let editors = space.editors
    let path = editors.root(for: card)
    if let files = editors.current(card) {
      FilesPane(files: files, fontSize: space.fontSize) {
        if card.roots.count > 1 {
          Menu {
            ForEach(card.roots) { location in
              Button { editors.select(location.path, for: card) } label: {
                let title = location.name + (editors.edited(location, for: card) ? " •" : "")
                Label(title, systemImage: location.path == path ? "checkmark" : "folder")
              }.help(location.path)
            }
          } label: { rootName(path) }
          .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
          .accessibilityLabel("Repository").help(path)
        } else { rootName(path) }
      }
        .id(path)
        .onChange(of: focused) { _, active in
          guard let editor = files.selected?.editor, let window = space.window else { return }
          if !active, window.firstResponder === editor { window.makeFirstResponder(nil) }
        }
        .onChange(of: space.focusToken, initial: true) { _, _ in
          if focused { focusEditor(files) }
        }
        .onChange(of: files.selected?.path) { _, _ in
          if focused { focusEditor(files) }
        }
    } else {
      ProgressView().onAppear { editors.select(path, for: card) }
    }
  }

  private func rootName(_ path: String) -> some View {
    Text(card.roots.first { $0.path == path }?.name ?? path).fontWeight(.medium)
      .lineLimit(1).truncationMode(.middle).help(path)
  }

  private func focusEditor(_ files: WorkerFiles) {
    DispatchQueue.main.async {
      guard space.currentFiles === files, !space.search, !space.creating,
            let editor = files.selected?.editor, let window = editor.window,
            window.attachedSheet == nil, window.firstResponder !== editor else { return }
      window.makeFirstResponder(editor)
    }
  }
}

/** AppKit asks the window delegate about the red close button, and the app delegate
 * about Quit. Keep SwiftUI's own window delegate in charge of every other message. */
@MainActor final class EditorCloseGuard: NSObject, NSWindowDelegate {
  private weak var original: NSWindowDelegate?
  private weak var attached: NSWindow?
  private weak var editors: SourceEditors?

  func attach(to window: NSWindow?, editors: SourceEditors?) {
    self.editors = editors
    let edited = editors?.isDirty == true
    if let attached, attached !== window || !edited {
      if attached.delegate === self { attached.delegate = original }
      self.attached = nil
    }
    guard let window else { return }
    if window.isDocumentEdited != edited { window.isDocumentEdited = edited }
    if edited, window.delegate !== self {
      original = window.delegate
      attached = window
      window.delegate = self
    }
  }

  override func responds(to selector: Selector!) -> Bool {
    super.responds(to: selector) || original?.responds(to: selector) == true
  }

  override func forwardingTarget(for selector: Selector!) -> Any? { original }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    canClose() && original?.windowShouldClose?(sender) != false
  }

  func canClose() -> Bool { editors?.canClose() != false }
}

@MainActor final class EditorTermination: NSObject, NSApplicationDelegate {
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let guards = sender.windows.compactMap { $0.delegate as? EditorCloseGuard }
    return guards.allSatisfy { $0.canClose() } ? .terminateNow : .terminateCancel
  }
}
