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

struct RendererBar: View {
  let space: Workspace
  let tower: Tower
  let name: String

  var body: some View {
    HStack(spacing: 8) {
      Button { space.backToWorkers() } label: {
        HStack(spacing: 5) {
          Image(systemName: "chevron.left").font(.caption.weight(.bold))
          Text("Workers").fontWeight(.medium)
        }.frame(height: 28).contentShape(Rectangle())
      }
      .buttonStyle(.plain).help("Back to workers  ⌘[")
      Spacer()
      SymbolButton(name: "arrow.clockwise", title: "Reload renderer  ⌘R") { space.reloadCurrent() }
      SymbolButton(name: "safari", title: "Open in browser") { NSWorkspace.shared.open(tower.renderer(name)) }
    }
    .padding(.leading, space.dockVisible ? 29 : 84).padding(.trailing, 12).frame(height: 40)
    .overlay {
      RendererMenu(space: space) {
        HStack(spacing: 6) {
          Image(systemName: "square.3.layers.3d").foregroundStyle(.secondary)
          Text(space.renderers.first { $0.name == name }?.title(on: space.board) ?? name).font(.headline).lineLimit(1)
          Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
        }.frame(height: 28).contentShape(Rectangle())
      }
    }
    .background(WindowDragArea())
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
    Menu {
      ForEach(choices) { panel in
        Button { space.show(panel.id, in: side) } label: {
          Label(panel.label, systemImage: symbol(panel.id))
        }
      }
    } label: {
      Label(choices.first(where: { $0.id == current })?.label ?? "View", systemImage: symbol(current))
        .font(.system(size: 12, weight: .medium)).lineLimit(1)
    }
    .menuStyle(.borderlessButton).fixedSize()
  }
}

struct WindowBar: View {
  @Bindable var space: Workspace
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    HStack(spacing: 6) {
      if !space.sidebar {
        SymbolButton(name: "sidebar.left", title: "Show sidebar") { space.sidebar = true }
          .padding(.leading, space.dockVisible ? 14 : 69)
      }
      title
        .padding(.leading, space.sidebar ? 6 : 4)
        .frame(minWidth: 78, maxWidth: .infinity, alignment: .leading)
      if let card = space.worker, let current = space.pane?.view, space.right == nil {
        ViewThatFits(in: .horizontal) {
          Picker("View", selection: Binding(get: { current }, set: space.tab)) {
            ForEach(card.views) { tab in
              Label(tab.label, systemImage: symbol(tab.id)).tag(tab.id)
            }
          }
          .pickerStyle(.segmented).labelsHidden().controlSize(.regular).fixedSize()
          PanelMenu(space: space, card: card, current: current, side: space.side)
        }
      }
      SymbolButton(name: space.right == nil ? "rectangle.split.2x1" : "rectangle.split.2x1.fill",
                   title: space.right == nil ? "Split this worker’s views" : "Close right pane", enabled: space.canSplit) { space.split() }
        .foregroundStyle(space.right == nil ? Color.primary : .accentColor)
      SymbolButton(name: "arrow.up.right.square", title: "Open in new window", enabled: space.pane != nil) {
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
        Image(systemName: "ellipsis").frame(width: 23, height: 26).contentShape(Rectangle())
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
    }
    .padding(.horizontal, 12)
    .frame(height: 54)
    .background(WindowDragArea())
  }

  @ViewBuilder private var title: some View {
    if let card = space.worker {
      VStack(alignment: .leading, spacing: 3) {
        Text(card.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(card.title)
        HStack(spacing: 6) {
          Lamp(card: card)
          Text(card.callsign).fontWeight(.semibold)
          Text("·")
          Text(card.floor)
          Text("·")
          Text(card.status)
        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
    } else {
      Text("Tower").font(.headline)
    }
  }
}

struct WindowDragArea: NSViewRepresentable {
  final class Handle: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
  }
  func makeNSView(context: Context) -> NSView { Handle() }
  func updateNSView(_ view: NSView, context: Context) {}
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
        .background(Color(nsColor: enamel))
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
    .background(Color.accentColor.opacity(space.side == side ? 0.065 : 0))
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
