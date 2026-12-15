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
  case "tower/shown": "doc.on.doc"
  default: "puzzlepiece.extension"
  }
}

private struct PanelMenu: View {
  let space: Workspace
  let card: Worker
  let current: String
  let side: Side

  var body: some View {
    let choices = card.views
    let title = choices.first(where: { $0.id == current })?.label ?? "View"
    Menu {
      ForEach(choices) { panel in
        Button { space.show(panel.id, in: side) } label: {
          Label(panel.label, systemImage: symbol(panel.id))
        }
      }
    } label: {
      // An extension's label can be longer than the pane. Keep Split and Close within reach.
      HStack(spacing: 5) {
        Image(systemName: symbol(current))
        Text(title).lineLimit(1).frame(maxWidth: space.right == nil ? 116 : 188)
        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
      }
      .font(.system(size: 12, weight: .medium)).fixedSize().frame(height: 27).contentShape(Rectangle())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(title).accessibilityLabel(title)
  }
}

/** Keep the title and controls in the system toolbar. AppKit reserves space for the window
 * buttons, manages their spacing in full screen and handles dragging and double-clicks. */
struct WindowBar: ToolbarContent {
  let space: Workspace
  let width: CGFloat

  var body: some ToolbarContent {
    ToolbarItemGroup(placement: .navigation) {
      Button { space.sidebar.toggle() } label: {
        Label(space.sidebar ? "Hide sidebar" : "Show sidebar", systemImage: "sidebar.left")
      }.help(space.sidebar ? "Hide sidebar" : "Show sidebar")
      Button { space.creating = true } label: {
        Label("New worker", systemImage: "square.and.pencil")
      }.disabled(!space.online).help("New worker  ⇧⌘N")
    }
    if width >= 830, let board = space.board {
      ToolbarItem(placement: .navigation) { WorkerSummary(space: space, board: board, compact: width < 1040) }
        .ungroupedTitle()
    }
    ToolbarItem(placement: .principal) {
      WorkerHeading(space: space, width: width)
    }.ungroupedTitle()
    ToolbarItem(placement: .primaryAction) {
      WorkerControls(space: space)
    }
  }
}

private struct WorkerControls: View {
  let space: Workspace
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    HStack(spacing: 5) {
      if let card = space.worker, let view = space.pane?.view, space.right == nil {
        PanelMenu(space: space, card: card, current: view, side: space.side)
          .padding(.leading, 5).padding(.trailing, 2)
        Divider().frame(height: 16)
      }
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
    .padding(.horizontal, 5).fixedSize()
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
        if !compact || waiting.isEmpty { Text("\(duty) on duty").fontWeight(.medium) }
        if !waiting.isEmpty {
          if !compact { Divider().frame(height: 12) }
          if let urgent = waiting.first(where: { $0.attention == "needs" }) ?? waiting.first { Lamp(card: urgent) }
          Text("\(waiting.count) waiting")
        }
        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
      }.font(.callout).lineLimit(1).padding(.horizontal, 5).frame(height: 26).contentShape(Rectangle())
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
      VStack(spacing: 2) {
        Text(card.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(card.title)
        HStack(spacing: 5) {
          Lamp(card: card)
          Text(card.callsign).fontWeight(.semibold).layoutPriority(1)
          Text("·")
          Text(card.floor)
          Text("·")
          Text(card.status)
          if width > 1100 {
            Text("·")
            Text(card.runtime)
          }
        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      .frame(maxWidth: min(650, max(150, width - (width >= 1040 ? 730 : width >= 830 ? 600 : 490))))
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
  }
}

private struct PaneView: View {
  let space: Workspace
  let tower: Tower
  let pane: Pane
  let side: Side
  @State private var mode = TerminalStatus(text: "Connecting…")
  private var card: Worker? { space.board?.worker(pane.workerID) }
  private var focused: Bool { space.showingWorkers && space.side == side && !space.search && !space.creating }

  var body: some View {
    VStack(spacing: 0) {
      if space.right != nil {
        paneBar
        Divider()
      }
      surface
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(pane)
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
      if pane.view == terminal {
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
      } else if card.panels.contains(where: { $0.id == pane.view }) {
        web
      } else {
        ContentUnavailableView("View unavailable", systemImage: "puzzlepiece.extension",
                               description: Text("Choose another view for this worker."))
      }
    } else {
      ContentUnavailableView("Worker left the board", systemImage: "rectangle.stack",
                             description: Text("Select another worker from the sidebar."))
    }
  }

  private var web: some View {
    WebPane(space: space, tower: tower, page: .worker(pane), focused: focused, token: space.focusToken)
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
    .overlay(alignment: .top) { if space.side == side { Color.accentColor.frame(height: 2) } }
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
