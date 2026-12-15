import SwiftUI

struct RendererMenu<Content: View>: View {
  let space: Workspace
  @ViewBuilder let label: () -> Content

  var body: some View {
    Menu {
      ForEach(space.renderers) { renderer in
        Button { space.openRenderer(renderer.name) } label: {
          if space.renderer == renderer.name {
            Label(renderer.title(on: space.board), systemImage: "checkmark")
          } else { Text(renderer.title(on: space.board)) }
        }
      }
      Divider()
      Button("Refresh Renderers") { space.refreshRenderers() }
    } label: { label() }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).disabled(!space.online)
  }
}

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
      RendererMenu(space: space) {
        HStack(spacing: 6) {
          Image(systemName: "square.3.layers.3d").foregroundStyle(.secondary)
          Text(space.renderers.first { $0.name == name }?.title(on: space.board) ?? name)
            .font(.headline).lineLimit(1).frame(maxWidth: 230)
          Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
        }.fixedSize().padding(.horizontal, 6).contentShape(Rectangle())
      }
    }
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
  case gallery: "square.grid.2x2"
  default: "puzzlepiece.extension"
  }
}

struct PanelMenu: View {
  let space: Workspace
  let card: Worker
  let current: String
  let side: Side

  var body: some View {
    let choices = card.views
    let document = card.showing(current)
    let title = document?.label ?? choices.first(where: { $0.id == current })?.label ?? "View"
    Menu {
      ForEach(choices) { panel in
        Button { space.show(panel.id, in: side) } label: {
          Label(panel.label, systemImage: symbol(panel.id))
        }
      }
      if !card.shown.isEmpty {
        Section("Shown") {
          ForEach(card.shown) { item in
            Button { space.show(item.id, in: side) } label: { Label(item.label, systemImage: item.symbol) }
          }
        }
      }
    } label: {
      // An extension's label can be longer than the pane. Keep Split and Close within reach.
      HStack(spacing: 5) {
        Image(systemName: document?.symbol ?? symbol(current))
        if document == nil {
          Text(title).lineLimit(1).frame(maxWidth: card.shown.isEmpty ? 188 : 80)
        }
        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
      }
      .font(.system(size: 12, weight: .medium)).fixedSize().frame(height: 27).contentShape(Rectangle())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(title).accessibilityLabel(title)
  }
}

/** AppKit owns the traffic lights, dragging and full screen. The task leads the workspace.
 * Only the worker controls change width as the sidebar or dock moves. */
struct WindowBar: ToolbarContent {
  let space: Workspace

  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      HStack(spacing: 6) {
        SymbolButton(name: "sidebar.left", title: space.sidebar ? "Hide sidebar" : "Show sidebar") { space.sidebar.toggle() }
        SymbolButton(name: "square.and.pencil", title: "New worker  ⇧⌘N", enabled: space.online) { space.creating = true }
      }.padding(.horizontal, 4)
    }.ungroupedTitle()
    // A toolbar item which overflowed stops receiving size changes from SwiftUI.
    // Refit the middle to this width even when a single resize skips past its old minimum.
    ToolbarItem(id: "worker-\(Int(space.windowWidth))", placement: .principal) {
      WorkerMiddle(space: space).frame(width: space.windowWidth - 274)
    }.ungroupedTitle()
    ToolbarItem(placement: .primaryAction) {
      WorkerControls(space: space)
    }.ungroupedTitle()
  }
}

private struct WorkerMiddle: View {
  let space: Workspace
  var body: some View {
    let width = space.windowWidth
    let edge = space.sidebar ? space.sidebarWidth + (space.dockVisible ? 55 : 0) : (width < 830 ? 172 : 270)
    let room = width - edge
    HStack(spacing: 0) {
      if edge > 240, let board = space.board {
        WorkerSummary(space: space, board: board, compact: edge < 342)
          .frame(width: edge - 172, alignment: .trailing).padding(.trailing, 12)
      }
      Divider().frame(height: 24)
      WorkerHeading(space: space, width: room)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15)
      if let card = space.worker { WorkerSwitcher(space: space, card: card, width: room) }
    }
  }
}

/** The same switcher controls one pane or the view alongside Terminal.
 * At small sizes keep direct targets for the core views and fold the extensions into a menu. */
private struct WorkerSwitcher: View {
  let space: Workspace
  let card: Worker
  let width: CGFloat
  @State private var hovered: String?
  @Environment(\.colorScheme) private var scheme

  private var core: [Worker.Panel] { card.views.filter { [terminal, brief, changes].contains($0.id) } }
  private var more: [Worker.Panel] { card.panels.filter { ![brief, changes, gallery].contains($0.id) } }
  private var count: Int { width >= 1010 ? 2 : width >= 818 ? 1 : 0 }
  private var selected: String? { space.pane?.view }
  private var other: String? { space.side == .right ? space.left?.view : space.right?.view }

  var body: some View {
    // Keep the core targets in place. If an extension was chosen from More,
    // use the last available slot to name it while it is active.
    let extra = more
    var pinned = Array(extra.prefix(count))
    if count > 0, let active = extra.dropFirst(count).first(where: { $0.id == selected }) {
      pinned[count - 1] = active
    }
    return switcher(pinned, overflow: extra.filter { !pinned.contains($0) })
  }

  private func switcher(_ pinned: [Worker.Panel], overflow: [Worker.Panel]) -> some View {
    HStack(spacing: 2) {
      ForEach(core + pinned) { item in
        segment(item)
      }
      if !overflow.isEmpty {
        let current = overflow.first { $0.id == selected }
        Menu {
          ForEach(overflow) { panel in
            Button { space.tab(panel.id) } label: {
              if selected == panel.id { Label(panel.label, systemImage: "checkmark") }
              else { Text(panel.label) }
            }
          }
        } label: {
          HStack(spacing: 3) {
            if let current, width >= 578 { Text(current.label).lineLimit(1).frame(maxWidth: 59) }
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
          }
          .padding(.horizontal, 7).frame(minWidth: 26, minHeight: 26)
          .background { highlight(current != nil, over: false) }
          .contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
          .accessibilityLabel(current?.label ?? "More worker views").help(current?.label ?? "More worker views")
      }
    }
    .font(.system(size: 12, weight: .medium))
    .padding(3)
    .background(.primary.opacity(0.073), in: RoundedRectangle(cornerRadius: 9))
    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.045)) }
    .fixedSize()
  }

  private func segment(_ item: Worker.Panel) -> some View {
    let on = selected == item.id
    let shortcut = [terminal: "  ⌘1", brief: "  ⌘2", changes: "  ⌘3"][item.id] ?? ""
    return Button { space.tab(item.id) } label: {
      HStack(spacing: 5) {
        if width >= 742 || width < 578 {
          Image(systemName: symbol(item.id))
            .foregroundStyle(on ? Color.primary : .secondary)
        }
        if width >= 578 {
          Text(item.label).lineLimit(1).frame(maxWidth: 59)
        }
      }
      .foregroundStyle(on || hovered == item.id ? Color.primary : Color.primary.opacity(0.77))
      .padding(.horizontal, width < 578 ? 8 : 9).frame(height: 26)
      .background { highlight(on, over: hovered == item.id) }
      .overlay(alignment: .bottom) {
        if other == item.id { Capsule().fill(Color.accentColor).frame(width: 12, height: 2) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(item.label + (space.pane?.view == terminal && space.right != nil && item.id != terminal
                       ? " beside Terminal" : "") + shortcut).accessibilityLabel(item.label)
    .accessibilityAddTraits(on ? .isSelected : [])
    .onHover { over in
      if over { hovered = item.id } else if hovered == item.id { hovered = nil }
    }
  }

  private func highlight(_ selected: Bool, over: Bool) -> some View {
    RoundedRectangle(cornerRadius: 6)
      .fill(selected ? (scheme == .dark ? Color(rgb: 0x52525a) : .white) : .primary.opacity(over ? 0.06 : 0))
      .shadow(color: .black.opacity(selected ? 0.15 : 0), radius: 1.3, y: 1)
  }
}

private struct WorkerControls: View {
  let space: Workspace
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    HStack(spacing: 5) {
      SymbolButton(name: space.right == nil ? "rectangle.split.2x1" : "rectangle.split.2x1.fill",
                   title: space.right == nil ? "Split this worker’s views  ⌘\\" : "Close right pane  ⌘\\",
                   enabled: space.canSplit, action: space.split)
        .foregroundStyle(space.right == nil ? Color.primary : .accentColor)
      SymbolButton(name: "arrow.up.right.square", title: "Open pane in a new window  ⇧⌘O", enabled: space.pane != nil) {
        if let pane = space.pane { openWindow(value: pane) }
      }
      Menu {
        Button("New Worker…") { space.creating = true }.disabled(!space.online)
        Button("Next Waiting Worker") { space.nextWait() }.disabled(space.board?.waiting.isEmpty != false)
        Divider()
        Menu("Renderers") {
          ForEach(space.renderers) { entry in
            Button(entry.title(on: space.board)) { space.openRenderer(entry.name) }
          }
        }
        if let tower = space.tower {
          Button("Open in Browser") {
            var url = tower.home
            if let card = space.worker { url = URL(string: "#" + card.id, relativeTo: tower.renderer("page"))!.absoluteURL }
            NSWorkspace.shared.open(url)
          }
        }
        Divider()
        Button("Larger Text") { space.fontSize = min(space.fontSize + 1, 26) }
        Button("Smaller Text") { space.fontSize = max(space.fontSize - 1, 9) }
        Button("Reset Text Size") { space.fontSize = 14 }
      } label: {
        Image(systemName: "ellipsis").frame(width: 27, height: 27).contentShape(Rectangle())
      }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("More").help("More")
    }
    .padding(.trailing, 4).fixedSize()
  }
}

/** Available without expanding the sidebar. The same oldest-first list lives above the floors. */
private struct WorkerSummary: View {
  let space: Workspace
  let board: Board
  let compact: Bool

  var body: some View {
    let cards = board.workers
    let byID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
    let waiting = board.inbox.compactMap { byID[$0] }
    let duty = cards.filter(\.onDuty).count
    Menu {
      Button("Search Workers…") { space.sidebar = true; space.search = true }
      Button("Next Waiting Worker", action: space.nextWait).disabled(waiting.isEmpty)
      if !waiting.isEmpty {
        Divider()
        ForEach(waiting) { card in
          Button("\(card.callsign) · \(card.floor) · \(card.word)") { space.select(card) }
        }
      }
    } label: {
      HStack(spacing: 6) {
        if !compact || waiting.isEmpty { Text("\(duty) on duty").foregroundStyle(.secondary) }
        if !waiting.isEmpty {
          if !compact { Divider().frame(height: 12) }
          if let urgent = waiting.first(where: { $0.attention == "needs" }) ?? waiting.first { Lamp(card: urgent) }
          Text("\(waiting.count) waiting").fontWeight(.medium)
        }
        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
      }.font(.system(size: 11.5)).lineLimit(1).padding(.horizontal, 3).frame(height: 26).contentShape(Rectangle())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .help("Search workers or jump to a waiting worker")
  }
}

private struct WorkerHeading: View {
  let space: Workspace
  let width: CGFloat

  var body: some View {
    if let card = space.worker {
      VStack(alignment: .leading, spacing: 3) {
        Text(card.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(card.title)
        HStack(spacing: 5) {
          Lamp(card: card)
          Text(card.callsign).fontWeight(.semibold).layoutPriority(1)
          Text("·")
          Text(card.floor)
          Text("·")
          Text(card.status)
          if width > 740 {
            Text("·")
            Text(card.runtime)
          }
        }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
      }
    } else {
      Text("Tower").font(.headline)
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
    .id(left.workerID)
  }
}

private struct PaneView: View {
  let space: Workspace
  let tower: Tower
  let pane: Pane
  let side: Side
  @State private var openedPanel = false
  @State private var mode = TerminalStatus(text: "Connecting…")
  private var card: Worker? { space.board?.worker(pane.workerID) }
  private var focused: Bool { space.showingWorkers && space.side == side && !space.search && !space.creating }

  var body: some View {
    VStack(spacing: 0) {
      if space.right != nil, card?.shown.isEmpty == true {
        paneBar
        Divider()
      }
      surface
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(space.reload[side] ?? 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay(alignment: .top) {
      if space.right != nil, space.side == side { Color.accentColor.frame(height: 2).allowsHitTesting(false) }
    }
    .background(PanePress {
      guard space.showingWorkers else { return }
      if space.side != side { space.focus(side) } else { space.acted() }
    })
  }

  @ViewBuilder private var surface: some View {
    if let card {
      if card.offers(pane.view) {
        let inTerminal = pane.view == terminal
        ZStack {
          if inTerminal { terminalView(card) }
          // The first switch away from Terminal loads one WebKit host for this side.
          // A return trip keeps the host and the worker's in-progress edits.
          if !inTerminal || openedPanel {
            web
              .onAppear { openedPanel = true }
              .opacity(inTerminal ? 0 : 1).allowsHitTesting(!inTerminal).accessibilityHidden(inTerminal)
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
      TerminalPane(tower: tower, id: card.id, fontSize: space.fontSize,
                   focused: focused, token: space.focusToken,
                   key: space.handle,
                   status: { mode = $0 }, select: { space.focus(side) },
                   openLink: { space.browser.open($0) }, report: { space.issue = $0 })
        .padding(.horizontal, 15).padding(.vertical, 13)
      HStack(spacing: 8) {
        Image(systemName: "arrow.triangle.branch")
        Text(card.branch).lineLimit(1).truncationMode(.middle).help(card.cwd)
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
      .foregroundStyle(Color(red: 0.68, green: 0.73, blue: 0.81))
      .padding(.horizontal, 16).frame(height: 32).background(.white.opacity(0.04)).help(mode.text)
    }
    .background(Color(nsColor: enamel), ignoresSafeAreaEdges: [])
  }

  private var web: some View {
    var excluded = space.closedShowings
    if let peer = side == .left ? space.right : space.left { excluded.insert(peer.view) }
    return WebPane(space: space, tower: tower, page: .worker(pane, excluding: excluded),
                   focused: focused && pane.view != terminal, token: space.focusToken)
  }

  private var paneBar: some View {
    HStack(spacing: 7) {
      if let card {
        PanelMenu(space: space, card: card, current: pane.view, side: side)
      }
      Spacer(minLength: 1)
      SymbolButton(name: "xmark", title: "Close pane") { space.close(side) }.scaleEffect(0.8)
    }
    .padding(.leading, 14).padding(.trailing, 7).frame(height: 37)
    .background(Color.accentColor.opacity(space.side == side ? 0.065 : 0), ignoresSafeAreaEdges: [])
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
