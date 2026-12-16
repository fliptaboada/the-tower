import SwiftUI

extension Workspace {
  /** The shell-here command is shared by the keymap and client commands. Reattach by
   * checkout just like the page, even when the shell was started in another renderer. */
  func showShell(for card: Worker) {
    guard let board, online, !openingShell else { return }
    select(card)
    if let found = board.shells.first(where: { $0.cwd == card.cwd }) {
      return showShell(found.id)
    }
    guard let offer = board.floors.first(where: { $0.id == card.project })?.shell else {
      issue = "Shells are unavailable on \(card.floor). Check that Tower’s terms daemon is running."
      return
    }
    startShell(offer, cwd: card.cwd)
  }

  func showShell(_ id: String) {
    shellID = id
    search = false
    shellFocused = true
    focusToken += 1
  }

  func startShell(_ offer: Worker.Action.Call, cwd: String) {
    guard let tower, online, !openingShell else { return }
    let original = left?.workerID
    openingShell = true
    Task {
      defer { openingShell = false }
      do {
        struct Started: Decodable { let id: String }
        var fields = offer.body
        fields["cwd"] = cwd
        let reply = try await tower.post(offer.route, fields)
        let started = try JSONDecoder().decode(Started.self, from: reply)
        guard left?.workerID == original else { return }
        showShell(started.id)
      } catch { issue = error.localizedDescription }
    }
  }

  func hideShell() {
    shellID = nil
    shellFocused = false
    focusToken += 1
  }
}

struct ShellPane: View {
  let space: Workspace
  let tower: Tower
  let shell: Board.Shell
  let history: Int
  @State private var status = TerminalStatus(text: "Connecting…")
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(spacing: 0) {
      Divider()
      HStack(spacing: 8) {
        Image(systemName: "terminal").foregroundStyle(space.shellFocused ? Color.accentColor : .secondary)
        Text("Shell").fontWeight(.semibold)
        Text(shell.cwd).lineLimit(1).truncationMode(.middle).help(shell.cwd)
        Spacer()
        Text(status.text).monospacedDigit()
        SymbolButton(name: "chevron.down", title: "Hide shell and keep it running", action: space.hideShell)
      }.foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 30).font(.caption)
      TerminalPane(tower: tower, topic: .shell(shell.id, history: history), font: space.prefs.terminalFont(size: space.fontSize),
                   colors: .of(scheme), focused: space.showingWorkers && space.shellFocused && !space.search && !space.creating,
                   token: space.focusToken, key: space.handle, status: { status = $0 },
                   select: { space.shellFocused = true; space.acted() },
                   openLink: space.openLink, report: { space.issue = $0 })
        .padding(10).background(scheme.terminalSurface, ignoresSafeAreaEdges: [])
        .frame(minHeight: 112, idealHeight: 200, maxHeight: 225)
    }
    .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
  }
}
