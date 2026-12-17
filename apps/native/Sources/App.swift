import SwiftUI

@main struct NativeApp: App {
  @NSApplicationDelegateAdaptor(EditorTermination.self) private var termination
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
      Button("Settings…") { space?.settings = .appearance }.keyboardShortcut(space?.shortcut("settings")).disabled(space == nil)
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
    Button("New Browser Tab") { space?.browser.open(nil) }.keyboardShortcut(space?.shortcut("new-tab"))
    Button("Open Location…") { space?.focusAddress() }.keyboardShortcut(space?.shortcut("address"))
    Button("New Worker…") { space?.creating = true }
      .keyboardShortcut(space?.shortcut("spawn")).disabled(space?.online != true || space?.showingWorkers != true)
    Button("Open Pane in New Window") { if let pane = space?.pane { openWindow(value: pane) } }
      .keyboardShortcut(space?.shortcut("new-window")).disabled(space?.pane == nil)
    Button("Quick Open File…") { space?.quickOpenFile() }
      .keyboardShortcut(space?.shortcut("quick-open")).disabled(space?.worker?.offers(explorer) != true)
    if let files = space?.currentFiles, let document = files.selected {
      Divider()
      Button("Save File") { files.save() }.keyboardShortcut("s").disabled(!document.isDirty)
      Button("Close File") { files.close(document) }.keyboardShortcut(space?.shortcut("close"))
    }
  }
}

private struct ViewActions: View {
  @Binding var space: Workspace?

  var body: some View {
    Button(space?.dockVisible == true ? "Hide Dock" : "Show Dock") { space?.dockVisible.toggle() }
      .keyboardShortcut(space?.shortcut("dock"))
    if let space, let tab = space.foregroundTab, let page = space.browser.tabs[tab.id] {
      Button("Back") { page.go("back") }.keyboardShortcut(space.shortcut("back")).disabled(!tab.canGoBack)
      Button("Forward") { page.go("forward") }.keyboardShortcut(space.shortcut("forward")).disabled(!tab.canGoForward)
      Button("Next Browser Tab") { space.cycleTab(1) }.keyboardShortcut(space.shortcut("next-tab"))
      Button("Previous Browser Tab") { space.cycleTab(-1) }.keyboardShortcut(space.shortcut("prev-tab"))
      Button("Close Browser Tab") { _ = space.browser.close(tab.id) }.keyboardShortcut(space.shortcut("close"))
    } else if space?.renderer != nil {
      Button("Back to Workers") { space?.backToWorkers() }.keyboardShortcut(space?.shortcut("back"))
    } else {
      Button(space?.sidebar == true ? "Hide Sidebar" : "Show Sidebar") { space?.sidebar.toggle() }
        .keyboardShortcut(space?.shortcut("sidebar"))
      Button("Search Workers") { space?.sidebar = true; space?.search = true }
        .keyboardShortcut(space?.shortcut("palette"))
      Button("Next Waiting Worker") { space?.nextWait() }
        .keyboardShortcut(space?.shortcut("next-waiting")).disabled(space?.waiting.isEmpty != false)
      Divider()
      Button("Terminal") { space?.tab(terminal) }.keyboardShortcut(space?.shortcut("pane-terminal")).disabled(space?.worker == nil)
      Button("Brief") { space?.tab(brief) }.keyboardShortcut(space?.shortcut("pane-brief"))
        .disabled(space?.worker?.panels.contains { $0.id == brief } != true)
      Button("Changes") { space?.tab(changes) }.keyboardShortcut(space?.shortcut("pane-changes"))
        .disabled(space?.worker?.panels.contains { $0.id == changes } != true)
      Button("Latest Shown File") {
        if let card = space?.worker { space?.openLatest(card) }
      }.keyboardShortcut(space?.shortcut("latest-shown")).disabled(space?.worker?.shown.isEmpty != false)
      Button("Files") { space?.tab(explorer) }.keyboardShortcut(space?.shortcut("files"))
        .disabled(space?.worker?.offers(explorer) != true)
      if let item = space?.currentShowing {
        Button("Close Shown Tab") { space?.closeShowing(item) }.keyboardShortcut(space?.shortcut("close"))
      } else if let page = space?.paneTab {
        Button("Back") { page.go("back") }.keyboardShortcut(space?.shortcut("back")).disabled(!page.web.canGoBack)
        Button("Forward") { page.go("forward") }.keyboardShortcut(space?.shortcut("forward")).disabled(!page.web.canGoForward)
        Button("Close Browser Tab") { _ = space?.browser.close(page.id) }.keyboardShortcut(space?.shortcut("close"))
        Button("Move Tab to Dock") { space?.moveToDock(page.id) }
      }
      Button(space?.right == nil ? "Split View" : "Close Split View") { space?.split() }
        .keyboardShortcut(space?.shortcut("split")).disabled(space?.canSplit != true)
      Button("Focus Other Pane") { space?.focusOtherPane() }
        .keyboardShortcut(space?.shortcut("next-tab")).disabled(space?.right == nil)
      Divider()
      Button("Larger Text") { space?.stepTermSize(1) }.keyboardShortcut(space?.shortcut("text-larger"))
      Button("Smaller Text") { space?.stepTermSize(-1) }.keyboardShortcut(space?.shortcut("text-smaller"))
      Button("Actual Size") { space?.stepTermSize(0) }.keyboardShortcut(space?.shortcut("text-actual"))
    }
    Divider()
    Button("Reload") { space?.reloadCurrent() }.keyboardShortcut(space?.shortcut("reload"))
    if let space { Menu("Renderer") { RendererChoices(space: space) } }
  }
}

private struct DockActions: View {
  @Binding var space: Workspace?

  var body: some View {
    Button("Workers") { space?.backToWorkers() }.keyboardShortcut(space?.shortcut("workers"))
    Divider()
    if let space {
      ForEach(Array(space.destinations.enumerated()), id: \.element.id) { index, item in
        let title = item.label(on: space.board)
        if index < 9 {
          Button(title) { space.visit(item) }.keyboardShortcut(space.shortcut("dock-\(index + 1)"))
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
            .overlay(alignment: .topLeading) {
              if space.dockVisible { DockCorner() }
            }
            .toasts(space)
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
    .frame(minWidth: (space.sidebar ? space.sidebarWidth + 592 : 660) + space.dockWidth, minHeight: 480)
    .background(scheme.rail, ignoresSafeAreaEdges: .top)
    .toolbarBackground(.hidden, for: .windowToolbar)
    .background(WindowShortcuts(space: space))
    .navigationTitle(space.foregroundTab?.label ?? space.renderer ?? space.worker?.callsign ?? "Tower Native")
    .task(id: space.reconnect) { await space.connect(initial: initial) }
    .task(id: space.store?.layout) {
      if let layout = space.store?.layout { await space.applyLayout(layout) }
    }
    .task(id: space.board?.pageThemes) {
      guard let themes = space.board?.pageThemes, let store = space.store else { return }
      do { try await store.followTheme(themes) } catch { space.issue = error.localizedDescription }
    }
    .onAppear { StatusItem.shared.track(space, openWindow: openWindow) }
    .onChange(of: space.online) { _, online in
      if online { StatusItem.shared.ready(space) }
      if online, active == .key { lendTrees() }
    }
    .onChange(of: active, initial: true) { _, value in
      if value == .key {
        current = space
        StatusItem.shared.track(space, openWindow: openWindow)
        lendTrees()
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
    .modifier(WorkerConfirmationDialog(space: space))
    .modifier(ExtensionDialogs(space: space))
    .modifier(SettingsDialogs(space: space))
    .sheet(isPresented: $space.creating, onDismiss: { space.newWorkerFloor = nil }) {
      if let board = space.board { NewWorker(space: space, board: board) }
    }
  }

  /** The window in front shows what a tree view's press asks to display: the tree host is one for every window. */
  private func lendTrees() {
    guard let tower = space.tower else { return }
    TreeHost.at(tower.home).display = { [weak space] key in space?.display(key) }
  }

  private var stage: some View {
    let browsing = space.browserID != nil
    let workers = space.showingWorkers
    return ZStack {
      // Keep the worker tree mounted so a renderer round trip preserves the PTY, split and composer.
      VStack(spacing: 0) {
        if let problem = space.windowLayout.problem {
          LayoutProblem(problem: problem, showing: space.windowLayout.drawn?.title)
        }
        if let drawn = space.windowLayout.drawn, let tower = space.tower {
          // The window as its layout draws it (WindowLayout.swift): the sidebar and the main column are its parts.
          LayoutFrame(space: space, tower: tower, node: drawn.root, sidebar: { Sidebar(space: space) }, main: { mainColumn })
            .onPreferenceChange(LayoutSidebarEdge.self) { edge in
              if space.windowLayout.sidebarEdge != edge { space.windowLayout.sidebarEdge = edge }
            }
        } else {
          HStack(spacing: 0) {
            if space.sidebar {
              Sidebar(space: space).frame(width: space.sidebarWidth)
              ResizeHandle(width: space.sidebarWidth, reset: 312) { space.sidebarWidth = min(440, max(268, $0)) }
                .frame(width: 7).padding(.horizontal, -3).zIndex(1)
                .help("Drag to resize the sidebar. Double-click to reset.")
            }
            mainColumn.frame(minWidth: 590)
          }
        }
      }
      .task(id: LayoutWatch(named: space.board?.windowLayout, board: space.board, worker: space.worker?.id)) {
        await space.followWindowLayout()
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
            LoadFailure(message: failure) { page.retry() }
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

  /** The worker's column: its shown tabs, what's wrong, its panes, and the open shell under them. */
  private var mainColumn: some View {
    VStack(spacing: 0) {
      if space.right == nil, let card = space.board?.worker(space.left?.workerID),
         !card.shown.isEmpty || !space.workerTabs(card).isEmpty {
        ShownTabs(space: space, card: card).id(card.id)
          .padding(.leading, 16).padding(.trailing, 9)
          .background(scheme.surface, ignoresSafeAreaEdges: [])
          .overlay(alignment: .bottom) { Divider() }
      }
      feedback
      content
      if let id = space.shellID, let tower = space.tower, let board = space.board,
         let shell = board.shells.first(where: { $0.id == id }) {
        ShellPane(space: space, tower: tower, shell: shell, history: board.shellHistory)
          .id(id)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
