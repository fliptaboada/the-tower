import SwiftUI

extension ToolbarContent {
  // macOS 26 otherwise draws a shared button background around static titles and text fields.
  @ToolbarContentBuilder func ungroupedTitle() -> some ToolbarContent {
    if #available(macOS 26, *) { sharedBackgroundVisibility(.hidden) }
    else { self }
  }
}

struct RendererBar: ToolbarContent {
  let space: Workspace
  let tower: Tower
  let name: String

  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      Button(action: space.backToWorkers) {
        Label("Workers", systemImage: "chevron.left").labelStyle(.titleAndIcon)
      }.help("Back to workers  ⌘[")
    }
    ToolbarItem(placement: .principal) {
      Text(space.renderers.first { $0.name == name }?.title(on: space.board) ?? name)
        .font(.headline).lineLimit(1).frame(maxWidth: 230)
    }.ungroupedTitle()
    ToolbarItemGroup(placement: .primaryAction) {
      Button(action: space.reloadCurrent) { Label("Reload renderer", systemImage: "arrow.clockwise") }.help("Reload renderer  ⌘R")
      Button { NSWorkspace.shared.open(tower.renderer(name)) } label: {
        Label("Open in browser", systemImage: "safari")
      }.help("Open in default browser")
    }
  }
}

private func symbol(_ id: String) -> String {
  switch id {
  case terminal: "terminal"
  case brief: "text.bubble"
  case changes: "arrow.triangle.branch"
  case explorer: "folder"
  case gallery: "square.grid.2x2"
  default: "puzzlepiece.extension"
  }
}

/** AppKit owns the traffic lights, dragging and full screen. The task leads the workspace.
 * Only the worker controls change width as the sidebar or dock moves. */
struct WindowBar: ToolbarContent {
  let space: Workspace

  var body: some ToolbarContent {
    ToolbarItemGroup(placement: .navigation) {
      Button { space.sidebar.toggle() } label: {
        Label(space.sidebar ? "Hide sidebar" : "Show sidebar", systemImage: "sidebar.left")
      }
      .help(space.sidebar ? "Hide sidebar" : "Show sidebar")
      Button { space.creating = true } label: {
        Label("New worker", systemImage: "square.and.pencil")
      }
      .disabled(!space.online).help("New worker  ⇧⌘N")
    }.ungroupedTitle()
  }
}

/** The variable-width content shares the toolbar's safe area, outside its overflow layout.
 * Its identity and hit targets stay in place throughout a live resize. */
struct WorkerHeader: View {
  let space: Workspace
  let width: CGFloat

  var body: some View {
    let edge = space.sidebar ? space.sidebarWidth + space.dockWidth : (width < 830 ? 172 : 270)
    let actions = space.worker?.quickActions ?? []
    // Reserve each action's icon and gap before deciding how many view tabs can show.
    let room = width - edge - CGFloat(actions.count) * 32
    HStack(spacing: 0) {
      if edge > 240, let board = space.board {
        WorkerSummary(space: space, board: board, compact: edge < 342)
          .frame(width: edge - 172, alignment: .trailing).padding(.trailing, 12)
      }
      Divider().frame(height: 24)
      WorkerHeading(space: space, actions: actions)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15)
      if let card = space.worker {
        if space.right == nil {
          WorkerSwitcher(space: space, card: card, side: .left, width: room - 348)
        } else if !card.shown.isEmpty || !space.workerTabs(card).isEmpty {
          let count = card.shown.count + space.workerTabs(card).count
          ShownTabs(space: space, card: card, compact: room < 794)
            .id(card.id)
            .frame(width: max(234, min(room - 325, room * 0.59, 218 + 177 * CGFloat(count))))
        }
      }
      WorkerControls(space: space).padding(.leading, 12)
    }
  }
}

/** One switcher per visible pane. A view already in its neighbour is dimmed so that a press here
 * never replaces a view over there. The shared file tabs and keyboard shortcuts can still focus it. */
private struct WorkerSwitcher: View {
  let space: Workspace
  let card: Worker
  let side: Side
  let width: CGFloat
  @State private var hovered: String?
  @Environment(\.colorScheme) private var scheme

  private var split: Bool { space.right != nil }
  private var selected: String? { (side == .left ? space.left : space.right)?.view }
  private var peer: String? { (side == .left ? space.right : space.left)?.view }
  private var name: String { side == .left ? "left" : "right" }
  private var available: CGFloat { width - (split && !card.shown.isEmpty ? 95 : 0) }
  private var iconsOnly: Bool { available < 286 || (split && width < 360) }

  var body: some View {
    let coreIDs = [terminal, brief, changes, explorer]
    let extra = card.views.filter { !coreIDs.contains($0.id) && $0.id != gallery }
    let count = available >= 610 ? 2 : available >= 494 ? 1 : 0
    // Keep the core targets in place. Give an active extension the last available slot.
    var pinned = Array(extra.prefix(count))
    if count > 0, let active = extra.dropFirst(count).first(where: { $0.id == selected }) {
      pinned[count - 1] = active
    }
    let overflow = extra.filter { !pinned.contains($0) }
    return HStack(spacing: 2) {
      // As the Tower page draws them: the core tabs first and always in sight, then an extension's while
      // it has room, the layout's order arranging each group apart.
      ForEach(card.views.filter { coreIDs.contains($0.id) } + pinned) { item in segment(item) }
      if !overflow.isEmpty || (split && (!card.shown.isEmpty || !space.workerTabs(card).isEmpty)) { more(overflow) }
    }
    .font(.system(size: 12, weight: .medium))
    .padding(3)
    .background(.primary.opacity(split ? 0.045 : 0.075), in: RoundedRectangle(cornerRadius: 9))
    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.055)) }
    .fixedSize()
    .accessibilityElement(children: .contain)
    .accessibilityLabel(split ? "Change \(name) pane" : "Worker views")
  }

  private func more(_ overflow: [Worker.Panel]) -> some View {
    let file = card.showing(selected)
    let active = overflow.first { $0.id == selected }
    let browsing = space.tabID(selected).flatMap { id in space.tabs.first { $0.id == id } }
    let title = file?.label ?? browsing?.label ?? active?.label ?? (split && selected == gallery ? "Shown" : nil)
    let help = title ?? (split ? "More views for the \(name) pane" : "More worker views")
    return Menu {
      ForEach(overflow) { panel in
        Button { space.show(panel.id, in: side) } label: {
          Label(panel.label, systemImage: panel.id == selected ? "checkmark" : symbol(panel.id))
        }.disabled(panel.id == peer)
      }
      if split, !card.shown.isEmpty {
        Section("Shown") {
          Button("All Shown Files") { space.show(gallery, in: side) }.disabled(peer == gallery)
          ForEach(card.shown) { item in
            Button { space.show(item.id, in: side) } label: {
              Label(item.label, systemImage: selected == item.id ? "checkmark" : item.symbol)
            }.disabled(item.id == peer)
          }
        }
      }
      if split, !space.workerTabs(card).isEmpty {
        Section("Browser Tabs") {
          ForEach(space.workerTabs(card), id: \.id) { tab in
            let view = browserView + tab.id
            Button { space.show(view, in: side) } label: {
              Label(tab.label, systemImage: selected == view ? "checkmark" : "globe")
            }.disabled(view == peer)
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        if let title {
          if let file { Image(systemName: file.symbol) }
          else if browsing != nil { Image(systemName: "globe") }
          if width >= 215 { Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: split ? 86 : 60) }
          else if file == nil, browsing == nil, let selected { Image(systemName: symbol(selected)) }
        }
        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
      }
      .padding(.horizontal, 7).frame(minWidth: 26, minHeight: 26)
      .background { highlight(title != nil, over: false) }
      .contentShape(Rectangle())
    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
      .accessibilityLabel(help).help(help)
  }

  private func segment(_ item: Worker.Panel) -> some View {
    let on = selected == item.id
    let elsewhere = peer == item.id
    let command = [terminal: "pane-terminal", brief: "pane-brief", changes: "pane-changes", explorer: "files"][item.id] ?? item.id
    let shortcut = space.keyLabels[command].map { "  \($0)" } ?? ""
    let edited = item.id == explorer && space.editors.edited(card)
    let hint = elsewhere ? "Already open on the \(side == .left ? "right" : "left")"
      : split ? "Show \(item.label) on the \(name)" : item.label + shortcut
    return Button { space.show(item.id, in: side) } label: {
      HStack(spacing: 5) {
        if available >= 400 || iconsOnly {
          Image(systemName: symbol(item.id)).foregroundStyle(on ? Color.primary : .secondary)
        }
        if !iconsOnly { Text(item.label).lineLimit(1).frame(maxWidth: 59) }
      }
      .foregroundStyle(on || hovered == item.id ? Color.primary : Color.primary.opacity(0.8))
      .padding(.horizontal, iconsOnly ? 7 : 9).frame(height: 26)
      .background { highlight(on, over: hovered == item.id && !elsewhere) }
      .overlay(alignment: .topTrailing) {
        if edited { Circle().fill(scheme.selection).frame(width: 5, height: 5).padding(3) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).disabled(elsewhere)
    .help(edited ? hint + " · Unsaved edits" : hint).accessibilityLabel(item.label).accessibilityHint(hint)
    .accessibilityAddTraits(on ? .isSelected : [])
    .onHover { over in
      if over { hovered = item.id } else if hovered == item.id { hovered = nil }
    }
  }

  private func highlight(_ selected: Bool, over: Bool) -> some View {
    let active = split && space.side == side
    let fill = active ? scheme.selection.opacity(scheme == .dark ? 0.32 : 0.16)
      : scheme == .dark ? Color(rgb: 0x48484f) : .white
    return RoundedRectangle(cornerRadius: 6)
      .fill(selected ? fill : .primary.opacity(over ? 0.08 : 0))
      .shadow(color: .black.opacity(selected ? 0.15 : 0), radius: 1.3, y: 1)
  }
}

private struct WorkerControls: View {
  let space: Workspace
  @Environment(\.openWindow) private var openWindow
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    HStack(spacing: 5) {
      SymbolButton(name: space.right == nil ? "rectangle.split.2x1" : "rectangle.split.2x1.fill",
                   title: space.right == nil ? "Split this worker’s views  ⌘\\" : "Close right pane  ⌘\\",
                   enabled: space.canSplit, action: space.split)
        .foregroundStyle(space.right == nil ? Color.primary : scheme.selection)
      SymbolButton(name: "arrow.up.right.square", title: "Open pane in a new window  ⇧⌘O",
                   enabled: space.pane != nil && space.paneTab == nil) {
        if let pane = space.pane { openWindow(value: pane) }
      }
      Menu {
        if let card = space.worker { WorkerActions(space: space, card: card) }
        if space.worker?.offers(changes) == true {
          Toggle("Use Web Changes for Reviews", isOn: Bindable(space).webChanges)
        }
        Button("New Worker…") { space.creating = true }.disabled(!space.online)
        Button("Next Waiting Worker") { space.nextWait() }.disabled(space.board?.waiting.isEmpty != false)
        Divider()
        if let tower = space.tower {
          Button("Open in Browser") {
            var url = tower.home
            if let card = space.worker { url = URL(string: "#" + card.id, relativeTo: tower.renderer("page"))!.absoluteURL }
            NSWorkspace.shared.open(url)
          }
        }
        Divider()
        Button("Larger Text") { space.stepTermSize(1) }
        Button("Smaller Text") { space.stepTermSize(-1) }
        Button("Reset Text Size") { space.stepTermSize(0) }
        if let card = space.worker {
          ExtensionMenu(space: space, key: card.subject, title: card.callsign)
        }
      } label: {
        Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium))
          .frame(width: 27, height: 27).contentShape(Rectangle())
      }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("More").help("More")
    }
    .padding(.trailing, 4).fixedSize()
  }
}

/** Available without expanding the sidebar. The same list lives above the floors. */
private struct WorkerSummary: View {
  let space: Workspace
  let board: Board
  let compact: Bool

  var body: some View {
    let waiting = board.waiting
    let cards = Dictionary(uniqueKeysWithValues: board.workers.map { ($0.id, $0) })
    let duty = board.workers.filter(\.onDuty).count
    Menu {
      Button("Search Workers…") { space.sidebar = true; space.search = true }
      Button("Next Waiting Worker", action: space.nextWait).disabled(waiting.isEmpty)
      if !waiting.isEmpty {
        Divider()
        ForEach(waiting.filter(\.needs)) { item($0, cards) }
        let finished = waiting.filter { !$0.needs }
        if !finished.isEmpty {
          Section("Finished") { ForEach(finished) { item($0, cards) } }
        }
      }
    } label: {
      HStack(spacing: 6) {
        if !compact || board.needs == 0 { Text("\(duty) on duty").foregroundStyle(.secondary) }
        if board.needs > 0 {
          if !compact { Divider().frame(height: 12) }
          if let urgent = waiting.lazy.filter(\.needs).compactMap({ $0.worker.flatMap { cards[$0] } }).first { Lamp(card: urgent) }
          Text("\(board.needs) waiting").fontWeight(.medium)
        }
        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
      }.font(.system(size: 11.5)).lineLimit(1).padding(.horizontal, 3).frame(height: 26).contentShape(Rectangle())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .help("Search workers or jump to a waiting worker")
  }

  @ViewBuilder private func item(_ wait: Board.Wait, _ cards: [String: Worker]) -> some View {
    if let words = wait.words {
      Button(words.title) { space.go(worker: wait.worker, hash: wait.hash) }.disabled(!wait.opens)
    } else if let card = wait.worker.flatMap({ cards[$0] }) {
      Button("\(card.callsign) · \(card.floor) · \(card.word)") { space.select(card) }
    }
  }
}

private struct WorkerHeading: View {
  let space: Workspace
  let actions: [Worker.Action]

  var body: some View {
    if let card = space.worker {
      let extras = space.board?.adds[card.subject]
      GeometryReader { box in
        HStack(spacing: 5) {
          GeometryReader { remaining in
            HStack(spacing: 10) {
              summary(card, extras: extras).frame(maxWidth: .infinity, alignment: .leading)
              if let extras, !extras.header.isEmpty {
                HeaderContributions(space: space, card: card, extras: extras, width: remaining.size.width)
              }
            }.frame(height: remaining.size.height)
          }
          if !actions.isEmpty {
            WorkerHeaderActions(space: space, card: card, actions: actions, width: box.size.width)
          }
        }.frame(height: box.size.height)
      }.frame(height: 38)
    } else {
      Text("Tower").font(.headline)
    }
  }

  private func summary(_ card: Worker, extras: Contributions?) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(card.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(card.title)
      HStack(spacing: 5) {
        Lamp(card: card)
        Text(card.callsign).fontWeight(.semibold).layoutPriority(1)
        if let extras {
          ForEach(extras.badges.filter(\.exempt)) { badge in ExtensionBadge(space: space, badge: badge) }
        }
        ViewThatFits(in: .horizontal) {
          Text("·  \(card.floor)  ·  \(card.status)  ·  \(card.runtime)").fixedSize()
          Text("·  \(card.floor)  ·  \(card.status)").fixedSize()
          Text("·  \(card.status)").fixedSize()
          Color.clear.frame(width: 0, height: 1)
        }
      }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
    }
  }
}

/** Keep the primary view mounted across split changes. In particular, a hidden terminal shouldn't
 * get a new PTY size when a global renderer closes. */
struct WorkerPanes: View {
  let space: Workspace
  let tower: Tower
  let left: Pane
  let right: Pane?
  @State private var fraction: CGFloat = 0.5
  private let minimum: CGFloat = 290

  var body: some View {
    GeometryReader { size in
      let available = max(minimum * 2, size.size.width - 1)
      let width = max(minimum, min(available - minimum, (available * fraction).rounded()))
      HStack(spacing: 0) {
        PaneView(space: space, tower: tower, pane: left, side: .left)
          .frame(width: right == nil ? size.size.width : width)
        if let right {
          ResizeHandle(width: width, reset: available / 2) { value in
            fraction = max(minimum, min(available - minimum, value)) / available
          }
          .frame(width: 7).padding(.horizontal, -3).zIndex(1)
          .help("Drag to resize the panes. Double-click to split evenly.")
          PaneView(space: space, tower: tower, pane: right, side: .right)
            .frame(width: available - width)
        }
      }
    }
    .overlay {
      if let files = space.filePicker {
        FilesQuickOpen(files: files, space: space)
          .onChange(of: space.pane) { _, _ in files.quickOpen = false }
          .onChange(of: space.search) { _, active in if active { files.quickOpen = false } }
          .onDisappear {
            files.quickOpen = false
            if space.left?.view != explorer && space.right?.view != explorer { files.index = nil }
          }
      }
    }
    .id(left.workerID)
  }
}

private struct PaneView: View {
  let space: Workspace
  let tower: Tower
  let pane: Pane
  let side: Side
  @Environment(\.colorScheme) private var scheme
  @State private var openedPanel = false
  @State private var mode = TerminalStatus(text: "Connecting…")
  private var card: Worker? { space.board?.worker(pane.workerID) }
  private var focused: Bool {
    space.showingWorkers && !space.shellFocused && space.side == side && !space.search && !space.creating && space.filePicker == nil
  }

  var body: some View {
    VStack(spacing: 0) {
      if space.right != nil, let card {
        GeometryReader { size in
          HStack(spacing: 4) {
            WorkerSwitcher(space: space, card: card, side: side, width: size.size.width - 52)
            Spacer(minLength: 0)
            SymbolButton(name: "xmark", title: side == .left ? "Close left pane" : "Close right pane") {
              space.close(side)
            }.scaleEffect(0.8)
          }
          .padding(.leading, 10).padding(.trailing, 7)
          .frame(maxHeight: .infinity)
        }
        .frame(height: 40)
        .background(scheme.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) {
          if space.side == side { scheme.selection.frame(height: 2) } else { Divider() }
        }
      }
      surface
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(space.reload[side] ?? 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(PanePress {
      guard space.showingWorkers else { return }
      if space.side != side { space.focus(side) } else { space.acted() }
    })
  }

  @ViewBuilder private var surface: some View {
    if let card {
      if space.offers(card, pane.view) {
        let inChanges = pane.view == changes && !space.webChanges
        let tabID = space.tabID(pane.view)
        let inWeb = pane.view != terminal && pane.view != explorer && !inChanges && tabID == nil
        ZStack {
          if pane.view == terminal { terminalView(card) }
          if let tabID, let tab = space.tabs.first(where: { $0.id == tabID }), let page = space.browser.tabs[tabID] {
            WorkerBrowserView(space: space, tab: tab, page: page, focused: focused).id(tabID)
          }
          if inChanges {
            ChangesPane(tower: tower, card: card, space: space, position: space.editors.review(card.id),
                        reload: space.reload[side] ?? 0)
            .id(card.id)
            .clipped()
          }
          if pane.view == explorer { WorkerEditor(space: space, card: card, focused: focused) }
          // Load WebKit only for a web view. Park a previous host to keep its composer intact.
          if inWeb || openedPanel {
            web(active: inWeb)
              .onAppear { openedPanel = true }
              .opacity(inWeb ? 1 : 0).allowsHitTesting(inWeb).accessibilityHidden(!inWeb)
          }
        }
      } else {
        ContentUnavailableView("View unavailable", systemImage: "puzzlepiece.extension",
                               description: Text("Choose another view for this worker."))
      }
    } else {
      ContentUnavailableView("Worker left the board", systemImage: "rectangle.stack",
                             description: Text("Select another worker from the sidebar."))
    }
  }

  private func terminalView(_ card: Worker) -> some View {
    VStack(spacing: 0) {
      TerminalPane(tower: tower, topic: .worker(card.id), font: space.prefs.terminalFont(size: space.fontSize),
                   colors: .of(scheme), focused: focused, token: space.focusToken,
                   key: space.handle,
                   status: { mode = $0 }, select: { space.focus(side) },
                   openLink: { url, modifiers in space.openLink(url, modifiers: modifiers, from: card.id) },
                   report: { space.issue = $0 })
        .padding(.horizontal, 15).padding(.vertical, 13)
      HStack(spacing: 12) {
        if !card.branch.isEmpty {
          copyable(card.branch, icon: "arrow.triangle.branch", help: "Copy the branch · \(card.cwd)")
        }
        if !card.worktreeName.isEmpty {
          copyable(card.worktreeName, icon: "folder", help: "Copy the worktree’s name · \(card.cwd)")
        }
        Spacer(minLength: 6)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 12) {
            Text(card.runtime)
            if let context = card.context { Text("\(context)% context") }
            Text(mode.text)
          }.fixedSize()
          Text(mode.text).lineLimit(1)
        }
        if let takeControl = mode.takeControl {
          Button("Take Control", action: takeControl)
            .font(.system(size: 11, weight: .medium)).controlSize(.small)
            .fixedSize().layoutPriority(2)
            .help("Fit the shared terminal to this pane. Other windows will follow its size.")
        }
      }
      .font(.system(size: 11, weight: .regular, design: .monospaced))
      .foregroundStyle(scheme.terminalNote)
      .padding(.horizontal, 16).frame(height: 32).background(.white.opacity(0.04)).help(mode.text)
    }
    .background(scheme.terminalSurface, ignoresSafeAreaEdges: [])
  }

  /** A footer fact that copies itself on click, saying so in a toast. */
  private func copyable(_ text: String, icon: String, help: String) -> some View {
    Button {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
      space.toast("Copied \(text)")
    } label: {
      HStack(spacing: 6) {
        Image(systemName: icon)
        Text(text).lineLimit(1).truncationMode(.middle)
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain).help(help)
  }

  private func web(active: Bool) -> some View {
    var excluded = space.closedShowings
    if let peer = side == .left ? space.right : space.left { excluded.insert(peer.view) }
    // The host's terminal selection suspends the current web view without mounting another.
    let selection = active ? pane : Pane(pane.workerID, terminal)
    return WebPane(space: space, tower: tower, page: .worker(selection, excluding: excluded),
                   focused: focused && active, token: space.focusToken)
  }
}

/** Hand selection across the split even for a press deep inside a WebKit frame. */
private struct PanePress: NSViewRepresentable {
  let action: () -> Void
  final class Watch: NSView {
    var action: (() -> Void)?
    private var monitor: Any?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
        if let self, event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) {
          action?()
        }
        return event
      }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
  func makeNSView(context: Context) -> Watch { Watch() }
  func updateNSView(_ view: Watch, context: Context) { view.action = action }
}
