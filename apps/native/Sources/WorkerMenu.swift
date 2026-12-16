import SwiftUI

/** Right-click and the ellipsis act on the card under the pointer, even across floors. */
struct WorkerMenu: View {
  let space: Workspace
  let card: Worker
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    WaitAction(space: space, card: card)
    Menu("Open View") {
      ForEach(card.views) { panel in
        Button(panel.label) { space.select(card); space.tab(panel.id) }
      }
    }
    if !card.shown.isEmpty {
      Menu("Shown") {
        ForEach(card.shown) { file in
          Button { space.select(card); space.tab(file.id) } label: {
            Label(file.label, systemImage: file.symbol)
          }
        }
      }
    }
    Button("Open in New Window") { openWindow(value: Pane(card.id, card.initialView)) }
    Divider()
    Button("Reveal in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: card.cwd) }
    Button("Open in Editor") { space.openPath("edit", path: card.cwd) }
    Button("Copy Callsign") { copy(card.callsign) }
    Button("Copy Path") { copy(card.cwd) }
    if !card.branch.isEmpty { Button("Copy Branch") { copy(card.branch) } }
    ExtensionMenu(space: space, key: card.subject, title: card.callsign)
    WorkerActions(space: space, card: card)
  }

  private func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

struct WaitAction: View {
  let space: Workspace
  let card: Worker

  var body: some View {
    if let wait = space.board?.waiting.first(where: { $0.id == card.id }) {
      let hidden = space.store?.dismissed?.contains(wait.key) == true
      Button(hidden ? "Restore to Waiting on You" : "Dismiss This Wait") {
        space.setWait(wait, dismissed: !hidden)
      }
      .disabled(space.store?.dismissed == nil)
      .help("This only changes the inbox. \(card.callsign) stays on duty.")
      Divider()
    }
  }
}

struct WorkerActions: View {
  let space: Workspace
  let card: Worker

  var body: some View {
    if !card.actions.isEmpty {
      Divider()
      ForEach(card.actions) { action in
        Button(action.label + (action.ask == nil ? "" : "…"), role: action.ask == nil ? nil : .destructive) {
          space.request(action, on: card)
        }
        .help(action.hint).disabled(!space.canManageWorkers)
      }
    }
  }
}
