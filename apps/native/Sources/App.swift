import SwiftUI

@main struct NativeApp: App {
  // AppKit and WebKit controls can be first responder outside SwiftUI's focus tree.
  // Menu commands belong to the key window for as long as it is open.
  @State private var current: Workspace?

  init() { NSWindow.allowsAutomaticWindowTabbing = false }

  var body: some Scene {
    WindowGroup("Tower Native", id: "workspace", for: Pane.self) { $initial in
      WorkspaceView(initial: initial, current: $current)
    }
    .windowToolbarStyle(.unified(showsTitle: false))
    .defaultSize(width: 1320, height: 820)
    .commands { TowerCommands(space: $current) }
  }
}

private struct TowerCommands: Commands {
  @Binding var space: Workspace?
  var body: some Commands {
    CommandGroup(replacing: .appSettings) {
      Button("Config…") { space?.settings = .config }.keyboardShortcut(",").disabled(space == nil)
      Button("Extensions…") { space?.settings = .extensions }.disabled(space == nil)
      if #available(macOS 15.4, *) {
        Button("Browser Extensions…") { space?.settings = .browser }.disabled(space == nil)
      }
    }
    CommandGroup(after: .newItem) { FileActions(space: $space) }
    CommandGroup(after: .sidebar) { ViewActions(space: $space) }
    CommandMenu("Dock") { DockActions(space: $space) }
  }
}

private struct FileActions: View {
  @Binding var space: Workspace?
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("New Browser Tab") { space?.browser.open(nil) }.keyboardShortcut("t")
    Button("Open Location…") { space?.focusAddress() }.keyboardShortcut("l")
    Button("New Worker…") { space?.creating = true }
      .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(space?.online != true || space?.showingWorkers != true)
    Button("Open Pane in New Window") { if let pane = space?.pane { openWindow(value: pane) } }
      .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(space?.pane == nil)
  }
}

private struct ViewActions: View {
  @Binding var space: Workspace?

  var body: some View {
    Button(space?.dockVisible == true ? "Hide Dock" : "Show Dock") { space?.dockVisible.toggle() }
      .keyboardShortcut("d", modifiers: [.command, .shift])
    if let space, let tab = space.foregroundTab, let page = space.browser.tabs[tab.id] {
      Button("Back") { page.go("back") }.keyboardShortcut("[").disabled(!tab.canGoBack)
      Button("Forward") { page.go("forward") }.keyboardShortcut("]").disabled(!tab.canGoForward)
      Button("Next Browser Tab") { space.cycleTab(1) }.keyboardShortcut(.tab, modifiers: .control)
      Button("Previous Browser Tab") { space.cycleTab(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
      Button("Close Browser Tab") { _ = space.browser.close(tab.id) }.keyboardShortcut("w")
    } else if space?.renderer != nil {
      Button("Back to Workers") { space?.backToWorkers() }.keyboardShortcut("[")
    } else {
      Button(space?.sidebar == true ? "Hide Sidebar" : "Show Sidebar") { space?.sidebar.toggle() }
        .keyboardShortcut("s", modifiers: [.command, .control])
      Button("Search Workers") { space?.sidebar = true; space?.search = true }
        .keyboardShortcut("k")
      Button("Next Waiting Worker") { space?.nextWait() }
        .keyboardShortcut("]", modifiers: [.command, .shift]).disabled(space?.waiting.isEmpty != false)
      Divider()
      Button("Terminal") { space?.tab(terminal) }.keyboardShortcut("1").disabled(space?.worker == nil)
      Button("Brief") { space?.tab(brief) }.keyboardShortcut("2")
        .disabled(space?.worker?.panels.contains { $0.id == brief } != true)
      Button("Changes") { space?.tab(changes) }.keyboardShortcut("3")
        .disabled(space?.worker?.panels.contains { $0.id == changes } != true)
      Button("Latest Shown File") {
        if let card = space?.worker { space?.openLatest(card) }
      }.keyboardShortcut("4").disabled(space?.worker?.shown.isEmpty != false)
      if let item = space?.currentShowing {
        Button("Close Shown Tab") { space?.closeShowing(item) }.keyboardShortcut("w")
      }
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
    Button("Reload") { space?.reloadCurrent() }.keyboardShortcut("r")
    if let space { Menu("Renderer") { RendererChoices(space: space) } }
  }
}

private struct DockActions: View {
  @Binding var space: Workspace?

  var body: some View {
    Button("Workers") { space?.backToWorkers() }.keyboardShortcut("0", modifiers: .control)
    Divider()
    if let space {
      ForEach(Array(space.destinations.enumerated()), id: \.element.id) { index, item in
        let title = item.label(on: space.board)
        if index < 9 {
          Button(title) { space.visit(item) }.keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .control)
        } else {
          Button(title) { space.visit(item) }
        }
      }
    }
  }
}

private struct WorkspaceView: View {
  let initial: Pane?
  @Binding var current: Workspace?
  @State private var space = Workspace()
  @Environment(\.openWindow) private var openWindow
  @Environment(\.controlActiveState) private var active
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    GeometryReader { layout in
      VStack(spacing: 0) {
        if let tab = space.foregroundTab, let page = space.browser.tabs[tab.id] {
          BrowserHeader(space: space, tab: tab, page: page)
            .frame(height: max(42, layout.safeAreaInsets.top))
            .padding(.leading, 241).padding(.trailing, 7)
        } else if space.showingWorkers {
          WorkerHeader(space: space, width: layout.size.width)
            .frame(height: max(42, layout.safeAreaInsets.top))
            .padding(.leading, 160).padding(.trailing, 7)
        }
        HStack(spacing: 0) {
          if space.dockVisible {
            NativeDock(space: space)
          }
          stage
        }
        .modifier(TabTooltip())
      }
      .ignoresSafeArea(.container, edges: space.showingWorkers || space.foregroundTab != nil ? .top : [])
      .toolbar {
        if let tab = space.foregroundTab, let page = space.browser.tabs[tab.id] {
          BrowserBar(space: space, tab: tab, page: page)
        } else if let name = space.renderer, let tower = space.tower {
          RendererBar(space: space, tower: tower, name: name)
        } else {
          WindowBar(space: space)
        }
      }
    }
    .frame(minWidth: (space.sidebar ? space.sidebarWidth + 592 : 660) + (space.dockVisible ? 55 : 0), minHeight: 480)
    .background(scheme.rail, ignoresSafeAreaEdges: .top)
    .toolbarBackground(.hidden, for: .windowToolbar)
    .background(WindowShortcuts(space: space))
    .navigationTitle(space.foregroundTab?.label ?? space.renderer ?? space.worker?.callsign ?? "Tower Native")
    .task(id: space.reconnect) { await space.connect(initial: initial) }
    .task(id: space.store?.layout) {
      if let layout = space.store?.layout { await space.applyLayout(layout) }
    }
    .onAppear { StatusItem.shared.track(space, openWindow: openWindow) }
    .onChange(of: space.online) { _, online in
      if online { StatusItem.shared.ready(space) }
    }
    .onChange(of: active, initial: true) { _, value in
      if value == .key {
        current = space
        StatusItem.shared.track(space, openWindow: openWindow)
      }
      space.activate(value == .key)
    }
    .onDisappear {
      StatusItem.shared.remove(space)
      if current === space { current = nil }
      space.command?.cancel()
      space.webExtensions?.close()
      space.closeBrowser()
    }
    .alert(space.confirmation?.title ?? "", isPresented: Binding(
      get: { space.confirmation != nil },
      set: { if !$0 { space.confirmation = nil } }
    ), presenting: space.confirmation) { request in
      Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
      Button(request.action.label, role: .destructive) { space.run(request) }
    } message: { request in
      Text(request.detail)
    }
    .modifier(ExtensionDialogs(space: space))
    .modifier(SettingsDialogs(space: space))
    .sheet(isPresented: $space.creating, onDismiss: { space.newWorkerFloor = nil }) {
      if let board = space.board { NewWorker(space: space, board: board) }
    }
  }

  private var stage: some View {
    let browsing = space.browserID != nil
    let workers = space.showingWorkers
    return ZStack {
      // Keep the worker tree mounted so a renderer round trip preserves the PTY, split and composer.
      HStack(spacing: 0) {
        if space.sidebar {
          Sidebar(space: space).frame(width: space.sidebarWidth)
          ResizeHandle(width: space.sidebarWidth, reset: 312) { space.sidebarWidth = min(440, max(268, $0)) }
            .frame(width: 7).padding(.horizontal, -3).zIndex(1)
            .help("Drag to resize the sidebar. Double-click to reset.")
        }
        VStack(spacing: 0) {
          if space.right == nil, let card = space.board?.worker(space.left?.workerID), !card.shown.isEmpty {
            ShownTabs(space: space, card: card).id(card.id)
              .padding(.leading, 16).padding(.trailing, 9)
              .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
              .overlay(alignment: .bottom) { Divider() }
          }
          feedback
          content
          if let id = space.shellID, let tower = space.tower, let board = space.board,
             let shell = board.shells.first(where: { $0.id == id }) {
            ShellPane(space: space, tower: tower, shell: shell, history: board.shellHistory)
              .id(id)
          }
        }.frame(minWidth: 590, maxWidth: .infinity, maxHeight: .infinity)
      }
      .opacity(workers ? 1 : 0).allowsHitTesting(workers).accessibilityHidden(!workers)
      if let name = space.renderer, let tower = space.tower {
        VStack(spacing: 0) {
          feedback
          WebPane(space: space, tower: tower, page: .renderer(name), focused: !browsing, token: space.focusToken)
            .id(tower.renderer(name)).id(space.rendererReload)
        }
        .background(.background, ignoresSafeAreaEdges: [])
        .opacity(browsing ? 0 : 1).allowsHitTesting(!browsing).accessibilityHidden(browsing)
      }
      if let tab = space.foregroundTab, let page = space.browser.tabs[tab.id] {
        VStack(spacing: 0) {
          feedback
          if let failure = tab.failure {
            Text(failure).textSelection(.enabled).foregroundStyle(.red).padding(10)
          }
          BrowserPage(page: page)
            .onChange(of: tab.loading, initial: true) { _, loading in
              if !loading, !tab.url.isEmpty { page.focusIfIdle() }
            }
            .overlay {
              if tab.url.isEmpty, !tab.loading, tab.failure == nil { NewTab(space: space) }
            }
        }
        .id(tab.id).background(.background, ignoresSafeAreaEdges: [])
      }
    }
  }

  @ViewBuilder private var feedback: some View {
    if let message = space.issue ?? space.disconnected ?? space.board?.problem ?? space.store?.problem {
      HStack {
        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        Text(message).lineLimit(3).textSelection(.enabled)
        Spacer()
        if space.issue != nil {
          Button("Dismiss") { space.issue = nil }
        } else if space.disconnected != nil {
          Button("Retry") { space.reconnect += 1 }
        } else if space.board?.problem == nil {
          Button("Retry") { space.store?.load() }
        }
      }
      .font(.callout).padding(.vertical, 7).padding(.horizontal, 14).background(.orange.opacity(0.08))
      Divider()
    } else if let text = space.notice {
      HStack {
        Text(text).lineLimit(3).textSelection(.enabled)
        Spacer()
        Button("Dismiss") { space.notice = nil }
      }.font(.callout).padding(.vertical, 7).padding(.horizontal, 14)
      Divider()
    }
  }

  @ViewBuilder private var content: some View {
    if let tower = space.tower, let left = space.left {
      WorkerPanes(space: space, tower: tower, left: left, right: space.right).id(tower.origin)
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
      project = (floors.first { $0.id == (space.newWorkerFloor ?? space.worker?.project) } ?? floors.first)?.id ?? ""
      runtime = board.runtimes.first?.id ?? ""
    }
  }
}

private struct ExtensionDialogs: ViewModifier {
  let space: Workspace

  func body(content: Content) -> some View {
    content
      .alert((space.extensionConfirmation?.action.label ?? "") + "?", isPresented: Binding(
        get: { space.extensionConfirmation != nil },
        set: { if !$0 { space.extensionConfirmation = nil } }
      ), presenting: space.extensionConfirmation) { request in
        Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
        Button(request.action.label, role: .destructive) { space.run(request) }
      } message: { request in
        Text([request.title, request.action.hint].compactMap { $0 }.joined(separator: "\n\n"))
      }
      .sheet(item: Binding(
        get: { space.command?.presented == true ? space.command : nil },
        set: { if $0 == nil { space.command?.cancel() } }
      )) { host in CommandSheet(host: host) }
  }
}
