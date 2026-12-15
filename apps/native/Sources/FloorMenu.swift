import SwiftUI

struct FloorMenuData: Decodable, Equatable {
  let past: Int
  let archive: String
  let collections, shelf: [Entry]
  let directories: [String]
  let editor: Worker.Action.Call?
  let trees: [Tree]
  let tidy: Tidy?
  let resume: Resume?

  struct Entry: Decodable, Equatable {
    let label: String
    let hash, url, hint: String?
    let count: Int?
  }

  struct Tree: Decodable, Identifiable, Equatable {
    let name, state, branch: String
    let paths: [String]
    var id: String { name }
  }

  struct Tidy: Decodable, Equatable {
    let route, body: String
    let rows: [Row]
    struct Row: Decodable, Equatable {
      let what, does, title: String
    }
  }

  struct Resume: Decodable, Equatable {
    let question: String
    let calls: [Call]
    struct Call: Decodable, Equatable {
      let id, label, route, body: String
    }
  }
}

/** The floor being clicked owns the menu, even when another floor's worker is selected. */
struct FloorMenu: View {
  let space: Workspace
  let floor: Floor
  let folded, canFold: Bool
  let fold: () -> Void

  var body: some View {
    let menu = floor.menu
    if floor.spawn {
      Button {
        space.newWorkerFloor = floor.id
        space.creating = true
      } label: { Label("New Worker on \(floor.name)…", systemImage: "square.and.pencil") }
      .disabled(!space.online)
    }
    Button(action: fold) {
      Label(folded ? "Expand Floor" : "Collapse Floor", systemImage: folded ? "chevron.right" : "chevron.down")
    }.disabled(!canFold)
    Divider()
    Button { space.openPage(menu.archive) } label: {
      Label(counted("Archive", menu.past), systemImage: "archivebox")
    }
    if !menu.trees.isEmpty {
      Menu {
        ForEach(menu.trees) { tree in
          Menu("\(tree.name)  ·  \(tree.state)") {
            Text(tree.branch)
            if tree.paths.count == 1, let path = tree.paths.first {
              directory(path)
            } else {
              directories(tree.paths)
            }
          }
        }
      } label: { Label(counted("Worktrees", menu.trees.count), systemImage: "arrow.triangle.branch") }
    }
    if let tidy = menu.tidy, !tidy.rows.isEmpty {
      Button { space.floorReview = .tidy(floor.id, floor.name, tidy) } label: {
        Label(counted("Tidy…", tidy.rows.count), systemImage: "sparkles")
      }.disabled(!space.online)
    }
    if let resume = menu.resume {
      Button { space.floorReview = .resume(floor.id, floor.name, resume) } label: {
        Label(counted("Resume Stranded Workers…", resume.calls.count), systemImage: "play.circle")
      }.disabled(!space.online)
    }
    if !menu.collections.isEmpty {
      Section("Kept") { pages(menu.collections, symbol: "tray") }
    }
    if !menu.shelf.isEmpty {
      Section("Shelf") { pages(menu.shelf, symbol: "doc.text") }
    }
    Section("Repos") { directories(menu.directories) }
    ExtensionMenu(space: space, key: "floor:" + floor.id, title: floor.name)
  }

  private func counted(_ title: String, _ count: Int) -> String {
    count == 0 ? title : "\(title)  ·  \(count)"
  }

  private func pages(_ entries: [FloorMenuData.Entry], symbol: String) -> some View {
    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
      Button {
        if let hash = entry.hash { space.openPage(hash) }
        else if let href = entry.url, let url = URL(string: href) { space.browser.open(url) }
      } label: {
        Label(counted(entry.label, entry.count ?? 0), systemImage: entry.url == nil ? symbol : "arrow.up.right")
      }.help(entry.hint ?? entry.url ?? entry.label)
    }
  }

  private func directories(_ paths: [String]) -> some View {
    ForEach(paths, id: \.self) { path in
      Menu { directory(path) } label: {
        Label(URL(fileURLWithPath: path).lastPathComponent,
              systemImage: path == floor.menu.directories.first ? "house" : "folder")
      }.help(path)
    }
  }

  @ViewBuilder private func directory(_ path: String) -> some View {
    if let offer = floor.shell {
      ForEach(space.board?.shells.filter { $0.cwd == path } ?? []) { shell in
        Button("Show Shell · \(shell.id)") { space.showShell(shell.id) }
      }
      Button("New Shell") { space.startShell(offer, cwd: path) }
        .disabled(!space.online || space.openingShell)
    }
    if let editor = floor.menu.editor {
      Button("Open in Editor") { space.openEditor(editor, dir: path) }.disabled(!space.online)
    }
    Button("Reveal in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path) }
    Button("Copy Path") {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(path, forType: .string)
    }
    if let address = space.origins[path], let url = URL(string: address), let host = url.host {
      Button("Open on \(host)") { space.browser.open(url) }
    }
  }
}

extension Workspace {
  func openEditor(_ offer: Worker.Action.Call, dir: String) {
    guard let tower else { return }
    var fields = offer.body
    fields["dir"] = dir
    Task {
      do { try await tower.post(offer.route, fields) }
      catch { issue = error.localizedDescription }
    }
  }
}

/** A floor-wide action must still offer the exact calls shown in its review. */
enum FloorReview: Identifiable {
  case tidy(String, String, FloorMenuData.Tidy)
  case resume(String, String, FloorMenuData.Resume)

  var id: String {
    switch self { case .tidy(let id, _, _), .resume(let id, _, _): return id }
  }

  func offered(on board: Board?) -> Bool {
    let menu = board?.floors.first { $0.id == id }?.menu
    switch self {
    case .tidy(_, _, let plan): return menu?.tidy?.body == plan.body && menu?.tidy?.route == plan.route
    case .resume(_, _, let group): return menu?.resume == group
    }
  }
}

struct FloorReviewSheet: View {
  let space: Workspace
  let review: FloorReview
  @State private var running = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      switch review {
      case .tidy(_, let name, let plan):
        Text("Tidy \(name)?").font(.title2.bold())
        Text("Review everything Tower will change on this floor.").foregroundStyle(.secondary)
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(plan.rows.enumerated()), id: \.offset) { _, row in
              VStack(alignment: .leading, spacing: 4) {
                Text(row.what).bold() + Text("  ·  " + row.does)
                Text(row.title).font(.callout).foregroundStyle(.secondary)
              }
              Divider()
            }
          }
        }.frame(maxHeight: 300)
      case .resume(_, _, let group):
        ViewThatFits(in: .vertical) {
          Text(group.question).fixedSize(horizontal: false, vertical: true)
          ScrollView { Text(group.question).frame(maxWidth: .infinity, alignment: .leading) }
        }.frame(maxHeight: 300)
      }
      if !review.offered(on: space.board) {
        Text("This floor changed. Reopen its menu to review the new list.").foregroundStyle(.orange)
      }
      HStack {
        Spacer()
        Button("Cancel") { space.floorReview = nil }.keyboardShortcut(.cancelAction).disabled(running)
        Group {
          switch review {
          case .tidy: Button("Tidy All", role: .destructive, action: confirm)
          case .resume: Button("Resume Workers", action: confirm)
          }
        }.disabled(running || !space.online || !review.offered(on: space.board))
      }
    }.padding(22).frame(width: 480).interactiveDismissDisabled(running)
  }

  private func confirm() {
    guard let tower = space.tower, space.online, review.offered(on: space.board), !running else { return }
    running = true
    Task {
      defer { space.floorReview = nil }
      switch review {
      case .tidy(_, _, let plan):
        do {
          let reply = try await tower.postJSON(plan.route, Data(plan.body.utf8))
          let result = try Core.make("tidyReport", arguments: [String(decoding: reply, as: UTF8.self)])
          space.notice = result.forProperty("text").toString()
        } catch { space.issue = error.localizedDescription }
      case .resume(_, _, let group):
        var failures: [String] = []
        for call in group.calls {
          do {
            let reply = try await tower.postJSON(call.route, Data(call.body.utf8))
            if space.left?.workerID == call.id { try space.selectArriving(reply) }
          }
          catch { failures.append(call.label + " · " + error.localizedDescription) }
        }
        if failures.isEmpty { space.notice = "Resumed " + group.calls.map(\.label).joined(separator: ", ") }
        else { space.issue = failures.joined(separator: "\n") }
      }
    }
  }
}
