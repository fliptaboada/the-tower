import SwiftUI

/** Only requests that fit the menu bar. The board supplies the text and the call it belongs to. */
struct WaitPrompt: Decodable, Equatable {
  let text: String
  let detail, command: String?
  let options: [Option]?

  struct Option: Decodable, Equatable {
    let label: String
    let description: String?
  }
}

/** One inbox per app. Borrow the front workspace’s board. Only when
 * the last window closes does the menu need its own stream, with no viewer or terminal. */
@MainActor @Observable
final class StatusItem: NSObject, NSPopoverDelegate {
  static let shared = StatusItem()
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  let popover = NSPopover()
  private var windows: [Workspace] = []
  @ObservationIgnored private var openWindow: OpenWindowAction?
  @ObservationIgnored private var pending: (destination: Destination, viewer: String?)?
  @ObservationIgnored private var observer: Task<Void, Never>?
  private var standby: (tower: Tower, board: Board)?
  private var disconnected: String?
  private var failures: [String: (wait: Board.Wait, message: String)] = [:]
  private(set) var sending: String?
  // A screen the core could not safely answer belongs in the worker for this wait.
  private var terminalOnly: [String: Board.Wait] = [:]

  private var board: Board? { windows.first?.board ?? standby?.board }
  private var tower: Tower? { windows.first?.tower ?? standby?.tower }
  var problem: String? { windows.first?.disconnected ?? disconnected ?? board?.problem }
  var ready: Bool { board != nil }
  var waits: [Board.Wait] { board?.waiting ?? [] }
  /** The count every renderer shows: a worker that finished is listed, never counted. */
  var needs: Int { board?.needs ?? 0 }

  struct Entry: Identifiable {
    let wait: Board.Wait
    /** The worker that waits, none on an ask or a message, which `wait.words` say. */
    let card: Worker?
    var id: String { wait.key }
  }

  var entries: [Entry] {
    guard let board else { return [] }
    let cards = Dictionary(uniqueKeysWithValues: board.workers.map { ($0.id, $0) })
    return waits.map { wait in Entry(wait: wait, card: wait.words == nil ? wait.worker.flatMap { cards[$0] } : nil) }
  }

  private override init() {
    super.init()
    let button = item.button
    button?.image = NSImage(systemSymbolName: "building.2", accessibilityDescription: "Tower")
    button?.imagePosition = .imageLeading
    button?.target = self
    button?.action = #selector(toggle)
    popover.behavior = .transient
    popover.delegate = self
    updateCount()
  }

  private func updateCount() {
    withObservationTracking {
      let count = needs
      let title = problem != nil ? "!" : !ready ? "…" : String(count)
      if item.button?.title != title { item.button?.title = title }
      let hint = problem ?? (ready ? "Tower · \(count) waiting on you" : "Connecting to Tower…")
      if item.button?.toolTip != hint {
        item.button?.toolTip = hint
        item.button?.setAccessibilityLabel(hint)
      }
    } onChange: {
      Task { @MainActor in self.updateCount() }
    }
  }

  @objc private func toggle() {
    if popover.isShown { return close() }
    guard let button = item.button else { return }
    popover.appearance = windows.first?.window?.effectiveAppearance
    let controller = NSHostingController(rootView: StatusInbox(status: self))
    controller.sizingOptions = [.preferredContentSize]
    popover.contentViewController = controller
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }

  func close() { popover.performClose(nil) }

  func popoverDidClose(_ notification: Notification) {
    // The status count is cheap to follow. Release the hidden list and its age timers.
    popover.contentViewController = nil
    failures = [:]
  }

  func track(_ space: Workspace, openWindow: OpenWindowAction) {
    self.openWindow = openWindow
    if windows.first === space { return }
    observer?.cancel()
    observer = nil
    standby = nil
    disconnected = nil
    windows.removeAll { $0 === space }
    windows.insert(space, at: 0)
    if space.online { ready(space) }
  }

  func remove(_ space: Workspace) {
    if pending?.viewer == space.viewer { pending = nil }
    windows.removeAll { $0 === space }
    guard windows.isEmpty, observer == nil else { return }
    if let tower = space.tower, let board = space.board {
      standby = (tower, board)
    }
    observer = Task { [weak self] in
      while !Task.isCancelled {
        do {
          let address = try Tower()
          let reader = try BoardReader(viewer: "") { [weak self] board in
            guard let self, !Task.isCancelled else { return }
            disconnected = nil
            standby = (address, board)
          }
          try await reader.follow(Events(address.home.appending(path: "board/changes")))
        } catch {
          guard !Task.isCancelled else { return }
          self?.disconnected = error.localizedDescription
          try? await Task.sleep(for: .seconds(2))
        }
      }
    }
  }

  enum Destination: Equatable { case tower, inbox, worker(String), page(String) }

  /** Goes to what waits: the page an ask opens, else its worker. */
  func open(_ wait: Board.Wait) {
    if let hash = wait.hash { show(.page(hash)) } else if let id = wait.worker { show(.worker(id)) }
  }

  func show(_ destination: Destination) {
    close()
    NSApp.activate()
    let available = windows.filter {
      $0.window != nil && (destination == .tower || $0.window?.attachedSheet == nil)
    }
    let match = available.first { space in
      if case .worker(let id) = destination { return space.left?.workerID == id }
      return false
    }
    guard let space = match ?? available.first, let window = space.window else {
      pending = (destination, nil)
      openWindow?(id: "workspace")
      return
    }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    pending = (destination, space.viewer)
    if space.online { ready(space) }
  }

  func ready(_ space: Workspace) {
    guard let pending, pending.viewer == nil || pending.viewer == space.viewer else { return }
    self.pending = nil
    switch pending.destination {
    case .tower: break
    case .page(let hash): space.openPage(hash)
    case .inbox:
      space.backToWorkers()
      space.sidebar = true
      space.query = ""
      space.inbox = true
    case .worker(let id):
      space.backToWorkers()
      guard let card = space.board?.worker(id) else {
        space.toast("This worker has left the board.")
        return
      }
      space.select(card)
      if card.live { space.tab(terminal) }
    }
  }

  enum Reply { case dismiss, deny, allow, pick(String) }

  func failure(on entry: Entry) -> String? {
    let failure = failures[entry.wait.key]
    return failure?.wait == entry.wait ? failure?.message : nil
  }

  private func fail(_ message: String, on wait: Board.Wait) {
    failures = failures.filter { key, _ in waits.contains { $0.key == key } }
    failures[wait.key] = (wait, message)
  }

  func canAnswer(_ entry: Entry) -> Bool {
    entry.wait.call != nil && entry.wait.asked != nil && entry.card?.askAnswers == true
      && terminalOnly[entry.wait.key] != entry.wait
  }

  /** Recheck the particular wait, including call and labels, before dispatch. Tower checks
   * the live dialog again as it answers. Never synthesize terminal input here. */
  func send(_ reply: Reply, on entry: Entry) {
    let wait = entry.wait
    guard sending == nil, problem == nil, let tower else { return }
    guard waits.contains(wait) else {
      fail("This request changed. Open the worker to see what it needs now.", on: wait)
      return
    }
    failures[wait.key] = nil
    sending = wait.key
    Task {
      defer { sending = nil }
      do {
        if case .dismiss = reply {
          try await tower.dismiss(wait)
          return
        }
        guard let current = entries.first(where: { $0.wait == wait }), canAnswer(current),
              let id = wait.worker, let call = wait.call, let prompt = wait.asked else {
          fail("Answer this request in the worker’s terminal.", on: wait)
          return
        }
        let answer: [String: Any]
        switch reply {
        case .allow where prompt.command != nil: answer = ["t": "allow"]
        case .deny where prompt.command != nil: answer = ["t": "deny"]
        case .pick(let label) where prompt.options?.contains(where: { $0.label == label }) == true:
          answer = ["t": "pick", "answers": [["labels": [label]]]]
        default:
          fail("This answer is no longer offered. Open the worker to respond.", on: wait)
          return
        }
        try await tower.post("ask/answer", ["id": id, "call": call, "answer": answer])
      } catch {
        if let refusal = error as? Refusal,
           ["moved", "not_shown", "no_option", "not_offered", "mismatch", "refused"].contains(refusal.code) {
          terminalOnly = terminalOnly.filter { key, _ in waits.contains { $0.key == key } }
          terminalOnly[wait.key] = wait
        }
        fail(error.localizedDescription, on: wait)
      }
    }
  }
}

struct StatusInbox: View {
  let status: StatusItem
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let entries = status.entries
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
        Text("Tower").font(.headline)
        Spacer()
        if status.ready { Text("\(status.needs) waiting").foregroundStyle(.secondary) }
        SymbolButton(name: "xmark", title: "Close menu", action: status.close)
      }.padding(.leading, 14).padding(.trailing, 9).frame(height: 49)
      Divider()
      if let message = status.problem {
        Text(message).foregroundStyle(.secondary).padding(14)
      }
      if entries.isEmpty {
        if status.problem == nil {
          Text(status.ready ? "You’re all caught up." : "Connecting to Tower…")
            .foregroundStyle(.secondary).padding(.vertical, 35)
        }
      } else {
        ViewThatFits(in: .vertical) {
          if entries.count <= 4 {
            VStack(spacing: 10) { cards(entries) }.padding(13).fixedSize(horizontal: false, vertical: true)
          }
          ScrollView {
            LazyVStack(spacing: 10) { cards(entries) }.padding(13)
          }
        }.frame(maxHeight: 454)
      }
      Divider()
      HStack {
        Button { status.show(.inbox) } label: {
          HStack(spacing: 4) { Text("Open Inbox"); Image(systemName: "arrow.up.right") }
        }
        Spacer()
        Button("Back to Tower") { status.show(.tower) }
      }.buttonStyle(.link).font(.callout).padding(.horizontal, 17).frame(height: 40)
    }.frame(width: 367).background(scheme.sidebarBackdrop)
  }

  @ViewBuilder private func cards(_ entries: [StatusItem.Entry]) -> some View {
    let finished = entries.filter { !$0.wait.needs }
    ForEach(entries.filter(\.wait.needs)) { StatusCard(status: status, entry: $0) }
    if !finished.isEmpty {
      Text("Finished").font(.callout).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
      ForEach(finished) { StatusCard(status: status, entry: $0) }
    }
  }
}

private struct StatusCard: View {
  let status: StatusItem
  let entry: StatusItem.Entry
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let card = entry.card
    let wait = entry.wait
    let name = card?.callsign ?? wait.words?.title ?? ""
    let body = wait.words?.detail ?? card?.gist?.text ?? card?.title ?? ""
    VStack(alignment: .leading, spacing: 9) {
      // Keep the jump reachable above a long command, separate from the decision buttons.
      Button { status.open(wait) } label: {
        HStack(spacing: 7) {
          if let card {
            Lamp(card: card)
            Text(card.callsign).fontWeight(.semibold).fixedSize()
            Text(card.floor).foregroundStyle(.secondary).lineLimit(1)
          } else if let words = wait.words {
            Circle().fill(scheme.needsLamp).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(words.title).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading)
          }
          Spacer(minLength: 2)
          Age(since: wait.since).foregroundStyle(.secondary)
        }.font(.callout).contentShape(Rectangle())
      }.buttonStyle(.plain).allowsHitTesting(wait.opens).help("Open \(name) in Tower")
        .accessibilityLabel(card.map { "Open \($0.callsign) on \($0.floor)" } ?? name)
      if let prompt = wait.asked {
        Text(prompt.text).fixedSize(horizontal: false, vertical: true)
        if let detail = prompt.detail { Text(detail).foregroundStyle(.secondary) }
        if let command = prompt.command {
          Text(command).font(.system(.callout, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 7))
        }
        if status.canAnswer(entry), let choices = prompt.options {
          ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
            Button { status.send(.pick(choice.label), on: entry) } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text(choice.label).fontWeight(.medium)
                if let detail = choice.description { Text(detail).font(.caption).foregroundStyle(.secondary) }
              }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(status.sending != nil || status.problem != nil)
          }
        }
      } else {
        Text(body).lineLimit(4).help(body)
      }
      if let message = status.failure(on: entry) {
        Text(message).font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      } else if wait.call != nil && !status.canAnswer(entry) {
        Text("Respond in the worker’s terminal.").font(.callout).foregroundStyle(.secondary)
      }
      HStack(spacing: 7) {
        if wait.opens {
          Button { status.open(wait) } label: {
            HStack(spacing: 4) { Text("Open"); Image(systemName: "arrow.up.right") }.fixedSize()
          }.buttonStyle(.link).help("Open \(name) in Tower")
        }
        Spacer()
        if status.sending == wait.key { ProgressView().controlSize(.small) }
        Group {
          Button(wait.act.label) { status.send(.dismiss, on: entry) }.help(wait.act.tip)
          if wait.asked?.command != nil, status.canAnswer(entry) {
            Button("Deny") { status.send(.deny, on: entry) }
            Button("Allow Once") { status.send(.allow, on: entry) }.buttonStyle(.borderedProminent)
          }
        }.disabled(status.sending != nil || status.problem != nil)
      }.font(.callout).padding(.top, 3)
    }
    .padding(13)
    .background(scheme.panel, in: RoundedRectangle(cornerRadius: 12))
    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.11), lineWidth: 0.6) }
  }
}
