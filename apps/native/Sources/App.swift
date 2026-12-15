import SwiftUI

@main struct NativeApp: App {
  var body: some Scene {
    WindowGroup("Tower Native", for: Pane.self) { $initial in
      WorkspaceView(initial: initial)
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1200, height: 780)
    .commands { TowerCommands() }
  }
}

private struct WorkspaceKey: FocusedValueKey { typealias Value = Workspace }
private extension FocusedValues {
  var workspace: Workspace? {
    get { self[WorkspaceKey.self] }
    set { self[WorkspaceKey.self] = newValue }
  }
}

private struct TowerCommands: Commands {
  @FocusedValue(\.workspace) private var space
  @Environment(\.openWindow) private var openWindow

  var body: some Commands {
    CommandGroup(after: .newItem) {
      Button("New Worker…") { space?.creating = true }
        .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(space?.online != true || space?.renderer != nil)
      Button("Open Pane in New Window") { if let pane = space?.pane { openWindow(value: pane) } }
        .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(space?.pane == nil)
    }
    CommandGroup(after: .sidebar) {
      if space?.renderer != nil {
        Button("Back to Workers") { space?.backToWorkers() }.keyboardShortcut("[")
      } else {
        Button(space?.sidebar == true ? "Hide Sidebar" : "Show Sidebar") { space?.sidebar.toggle() }
          .keyboardShortcut("s", modifiers: [.command, .control])
        Button("Search Workers") { space?.sidebar = true; space?.search = true }
          .keyboardShortcut("k")
        Button("Next Waiting Worker") { space?.nextWait() }
          .keyboardShortcut("]", modifiers: [.command, .shift]).disabled(space?.board?.waiting.isEmpty != false)
        Divider()
        Button("Terminal") { space?.tab(terminal) }.keyboardShortcut("1").disabled(space?.worker == nil)
        Button("Brief") { space?.tab(brief) }.keyboardShortcut("2")
          .disabled(space?.worker?.panels.contains { $0.id == brief } != true)
        Button("Changes") { space?.tab(changes) }.keyboardShortcut("3")
          .disabled(space?.worker?.panels.contains { $0.id == changes } != true)
        Button(space?.right == nil ? "Split View" : "Close Split View") { space?.split() }
          .keyboardShortcut("\\").disabled(space?.canSplit != true)
        Button("Focus Other Pane") { space?.focusOtherPane() }
          .keyboardShortcut(.tab, modifiers: [.control]).disabled(space?.right == nil)
        Divider()
        Button("Larger Text") { if let space { space.fontSize = min(26, space.fontSize + 1) } }.keyboardShortcut("=")
        Button("Smaller Text") { if let space { space.fontSize = max(9, space.fontSize - 1) } }.keyboardShortcut("-")
        Button("Actual Size") { space?.fontSize = 14 }.keyboardShortcut("0")
      }
      Divider()
      Button(space?.renderer == nil ? "Reload Pane" : "Reload Renderer") { space?.reloadCurrent() }.keyboardShortcut("r")
      Menu("Renderer") {
        ForEach(space?.renderers ?? []) { renderer in
          Button(renderer.name) { space?.openRenderer(renderer.name) }
        }
      }
    }
  }
}

private struct WorkspaceView: View {
  let initial: Pane?
  @State private var space = Workspace()
  @Environment(\.controlActiveState) private var active

  var body: some View {
    let global = space.renderer != nil
    ZStack {
      // Keep the worker tree mounted so a renderer round trip preserves the PTY, split and composer.
      HStack(spacing: 0) {
        if space.sidebar {
          Sidebar(space: space).frame(width: space.sidebarWidth)
          SidebarDivider(width: $space.sidebarWidth)
            .frame(width: 7).padding(.horizontal, -3).zIndex(1)
            .help("Drag to resize the sidebar. Double-click to reset.")
        }
        VStack(spacing: 0) {
          WindowBar(space: space)
          Divider()
          feedback
          content
        }.frame(minWidth: 590, maxWidth: .infinity, maxHeight: .infinity)
      }
      .opacity(global ? 0 : 1).allowsHitTesting(!global).accessibilityHidden(global)
      if let name = space.renderer, let tower = space.tower {
        VStack(spacing: 0) {
          RendererBar(space: space, tower: tower, name: name)
          Divider()
          feedback
          WebPane(tower: tower, page: .renderer(name), focused: true, token: space.focusToken) { space.issue = $0 }
            .id(tower.renderer(name)).id(space.rendererReload)
        }
        .background(.background)
      }
    }
    .frame(minWidth: space.sidebar ? space.sidebarWidth + 592 : 660, minHeight: 480)
    .ignoresSafeArea(.container, edges: .top)
    .focusedSceneValue(\.workspace, space)
    .navigationTitle(space.renderer ?? space.worker?.callsign ?? "Tower Native")
    .task(id: space.reconnect) { await space.connect(initial: initial) }
    .onChange(of: active, initial: true) { _, value in space.activate(value == .key) }
    .sheet(isPresented: $space.creating) {
      if let board = space.board { NewWorker(space: space, board: board) }
    }
  }

  @ViewBuilder private var feedback: some View {
    if let message = space.issue ?? space.disconnected ?? space.board?.problem {
      HStack {
        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        Text(message).lineLimit(3).textSelection(.enabled)
        Spacer()
        if space.issue != nil {
          Button("Dismiss") { space.issue = nil }
        } else if space.disconnected != nil {
          Button("Retry") { space.reconnect += 1 }
        }
      }
      .font(.callout).padding(.vertical, 7).padding(.horizontal, 14).background(.orange.opacity(0.08))
      Divider()
    }
  }

  @ViewBuilder private var content: some View {
    if let tower = space.tower, let left = space.left {
      HSplitView {
        PaneView(space: space, tower: tower, pane: left, side: .left)
        if let right = space.right { PaneView(space: space, tower: tower, pane: right, side: .right) }
      }
      .id(tower.origin)
    } else if space.disconnected != nil {
      ContentUnavailableView("Waiting for Tower", systemImage: "network.slash",
        description: Text("Start Tower with “tower up” in a terminal.\n\(Tower.config)"))
    } else if space.board == nil {
      ProgressView("Connecting to Tower…").frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ContentUnavailableView {
        Label("No workers on the board", systemImage: "terminal")
      } description: {
        Text("Start a worker or open a renderer from the sidebar.")
      } actions: {
        Button("New Worker…") { space.creating = true }.buttonStyle(.borderedProminent)
      }
    }
  }
}

private struct NewWorker: View {
  let space: Workspace
  let board: Board
  @State private var project = ""
  @State private var runtime = ""
  @State private var prompt = ""
  @State private var busy = false
  @State private var problem: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("New worker").font(.title2.weight(.semibold))
      Form {
        Picker("Floor", selection: $project) {
          ForEach(board.floors.filter(\.spawn)) { floor in Text(floor.name).tag(floor.id) }
        }
        Picker("Runtime", selection: $runtime) {
          ForEach(board.runtimes) { item in Text(item.label).tag(item.id) }
        }
        TextField("First prompt", text: $prompt, prompt: Text("Optional"), axis: .vertical).lineLimit(3...7)
      }.disabled(busy)
      Text("Starts in the floor’s hub. The runtime opens in its terminal.")
        .font(.callout).foregroundStyle(.secondary)
      if let problem { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
        Button(busy ? "Starting…" : "Start Worker") {
          busy = true
          Task {
            do { try await space.create(project: project, runtime: runtime, prompt: prompt) }
            catch { problem = error.localizedDescription }
            busy = false
          }
        }
        .keyboardShortcut(.defaultAction).disabled(project.isEmpty || runtime.isEmpty || busy)
      }
    }
    .padding(24).frame(width: 440).interactiveDismissDisabled(busy)
    .onAppear {
      let floors = board.floors.filter(\.spawn)
      project = (floors.first { $0.id == space.worker?.project } ?? floors.first)?.id ?? ""
      runtime = board.runtimes.first?.id ?? ""
    }
  }
}
