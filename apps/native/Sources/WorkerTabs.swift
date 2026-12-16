import SwiftUI
import UniformTypeIdentifiers
import WebKit

/** A worker pane shows one of the worker's browser tabs under this view id, followed by the tab's id. */
let browserView = "browser:"

/** A tab dragged out of a worker's strip. It names its window, since each window numbers its own tabs. */
let browserTabDrag = UTType(exportedAs: "studio.tower.native.browser-tab")

/**
 * Who a browser tab belongs to. A link opened from inside a worker (its terminal, its web views, a page in one of its
 * tabs) stays with that worker, in its strip and its panes. Everything else, and anything moved or pinned there, is the
 * dock's. A worker that leaves the board leaves its tabs to the dock, so nothing open is lost.
 */
extension Workspace {
  func owner(of id: String) -> String? {
    guard let owner = browserOwner[id], board?.worker(owner) != nil else { return nil }
    return owner
  }

  var dockTabs: [TabInfo] { tabs.filter { owner(of: $0.id) == nil } }
  func workerTabs(_ card: Worker) -> [TabInfo] { tabs.filter { owner(of: $0.id) == card.id } }

  func tabID(_ view: String?) -> String? {
    guard let view, view.hasPrefix(browserView) else { return nil }
    return String(view.dropFirst(browserView.count))
  }

  /** What a pane may show for `card`: its own views and shown files, and its own open browser tabs. */
  func offers(_ card: Worker, _ view: String) -> Bool {
    guard let id = tabID(view) else { return card.offers(view) }
    return browser.tabs[id] != nil && owner(of: id) == card.id
  }

  /** A view that covers another for a while: closing it uncovers what was there. */
  func transient(_ view: String, of worker: Worker) -> Bool {
    worker.showing(view) != nil || tabID(view) != nil
  }

  /** The worker tab in the focused pane, if that is what it shows. */
  var paneTab: BrowserTab? { tabID(pane?.view).flatMap { browser.tabs[$0] } }

  /** A new tab takes the worker it was opened for, or the owner of the page that opened it as a window. */
  func adoptNewTabs() {
    let open = Set(tabs.map(\.id))
    for id in open.subtracting(knownTabs) {
      let opener = browser.tabs[id]?.opener.flatMap { browserOwner[$0] }
      if let owner = adopting ?? opener { browserOwner[id] = owner }
    }
    knownTabs = open
    if browserOwner.keys.contains(where: { !open.contains($0) }) {
      browserOwner = browserOwner.filter { open.contains($0.key) }
    }
  }

  /** A worker tab closed by its page or a shortcut uncovers its pane, as a closed file does. */
  func leaveClosedWorkerTabs() {
    for view in [left?.view, right?.view].compactMap({ $0 }) {
      if let id = tabID(view), browser.tabs[id] == nil { leave(view) }
    }
  }

  func openWorkerTab(_ url: URL?, for workerID: String) {
    adopting = workerID
    defer { adopting = nil }
    browser.open(url)
  }

  /** The tab leaves the worker for the dock, page and history intact. The worker's pane uncovers what it hid. */
  func moveToDock(_ id: String) {
    guard browserOwner[id] != nil else { return }
    leave(browserView + id)
    browserOwner[id] = nil
  }

  func pinToDock(_ tab: TabInfo) {
    moveToDock(tab.id)
    pinTab(tab)
  }

  /** A dock tab joins a worker and opens in its panes. */
  func moveToWorker(_ id: String, _ card: Worker) {
    guard browser.tabs[id] != nil else { return }
    browserOwner[id] = card.id
    // Its pin stays in the dock, unopened, until chosen again.
    pinByTab[id] = nil
    showWorkerTab(id, of: card.id)
  }

  /** Accepts a tab dragged from this window's strip; another window's tabs are its own. */
  func dropOnDock(_ providers: [NSItemProvider]) -> Bool {
    guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(browserTabDrag.identifier) }) else { return false }
    let window = viewer
    provider.loadDataRepresentation(forTypeIdentifier: browserTabDrag.identifier) { data, _ in
      guard let data, let text = String(data: data, encoding: .utf8) else { return }
      let parts = text.split(separator: "/", maxSplits: 1).map(String.init)
      guard parts.count == 2, parts[0] == window else { return }
      Task { @MainActor [weak self] in self?.moveToDock(parts[1]) }
    }
    return true
  }

  func dragProvider(_ tab: TabInfo) -> NSItemProvider {
    let provider = NSItemProvider()
    let payload = Data("\(viewer)/\(tab.id)".utf8)
    provider.registerDataRepresentation(forTypeIdentifier: browserTabDrag.identifier, visibility: .ownProcess) { done in
      done(payload, nil)
      return nil
    }
    // Other apps get the address, as a tab dragged out of Safari gives it.
    if tab.pinnable, let url = URL(string: tab.url) { provider.registerObject(url as NSURL, visibility: .all) }
    provider.suggestedName = tab.label
    return provider
  }
}

/** A worker's tab in its pane: the page under a compact toolbar that says what it is and where it can go. */
struct WorkerBrowserView: View {
  let space: Workspace
  let tab: TabInfo
  let page: BrowserTab
  let focused: Bool
  /** ⌘L reaches only the address of the focused pane's tab. */
  @State private var token = 0

  var body: some View {
    VStack(spacing: 0) {
      WorkerBrowserBar(space: space, tab: tab, page: page, token: token)
      Divider()
      if let failure = tab.failure {
        LoadFailure(message: failure) { page.retry() }
      }
      BrowserPage(page: page)
        .overlay {
          if tab.url.isEmpty, !tab.loading, tab.failure == nil {
            ContentUnavailableView {
              Label("New Tab", systemImage: "globe")
            } description: {
              Text("Search or enter an address above. The tab stays with this worker until you move it to the dock.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
          }
        }
    }
    .background(.background, ignoresSafeAreaEdges: [])
    .onChange(of: space.addressToken) { _, next in if focused { token = next } }
    .onChange(of: focused, initial: true) { _, on in
      if on {
        space.webExtensions?.update(space.browser, tabs: space.tabs, selected: tab.id)
        page.focusIfIdle()
      }
    }
  }
}

private struct WorkerBrowserBar: View {
  let space: Workspace
  let tab: TabInfo
  let page: BrowserTab
  let token: Int

  var body: some View {
    // Close lives on the tab in the strip and ⌘W. In a narrow pane the dock control keeps only its icon.
    GeometryReader { box in
      let wide = box.size.width >= 600
      HStack(spacing: 2) {
        SymbolButton(name: "chevron.left", title: "Back  ⌘[", enabled: tab.canGoBack) { page.go("back") }
        SymbolButton(name: "chevron.right", title: "Forward  ⌘]", enabled: tab.canGoForward) { page.go("forward") }
        SymbolButton(name: tab.loading ? "xmark" : "arrow.clockwise", title: tab.loading ? "Stop loading" : "Reload  ⌘R") {
          page.go(tab.loading ? "stop" : "reload")
        }
        AddressBox(space: space, tab: tab, page: page, token: token)
          .frame(maxWidth: .infinity).padding(.horizontal, 6)
        if #available(macOS 15.4, *), let host = space.webExtensions as? WebExtensions {
          BrowserExtensionButton(host: host, page: page) { space.settings = .browser }
        }
        SymbolButton(name: "safari", title: "Open in default browser", enabled: tab.pinnable) {
          if let url = URL(string: tab.url) { space.openExternal(url) }
        }
        DockMenu(space: space, tab: tab, wide: wide)
      }
      .frame(maxHeight: .infinity)
    }
    .padding(.horizontal, 8).frame(height: 42)
    .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
  }
}

/** Move to Dock as the primary click, Move and Pin in its menu. */
private struct DockMenu: View {
  let space: Workspace
  let tab: TabInfo
  let wide: Bool
  @State private var hovered = false

  var body: some View {
    Menu {
      Button("Move to Dock") { space.moveToDock(tab.id) }
      Button("Move and Pin to Dock") { space.pinToDock(tab) }
        .disabled(!tab.pinnable || space.savingPins || space.pin(for: tab) != nil)
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "rectangle.lefthalf.inset.filled.arrow.left").font(.system(size: 13, weight: .medium))
        if wide { Text("Move to Dock").font(.system(size: 12, weight: .medium)) }
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
      }
      .padding(.horizontal, wide ? 9 : 6).frame(height: 26)
      .background(.primary.opacity(hovered ? 0.11 : 0.06), in: RoundedRectangle(cornerRadius: 7))
      .contentShape(Rectangle())
    } primaryAction: {
      space.moveToDock(tab.id)
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.visible).fixedSize()
    .onHover { hovered = $0 }
    .padding(.leading, 4)
    .help("Move to Dock, where every worker can reach this tab. Its menu also pins it. You can also drag the tab onto the dock.")
    .accessibilityLabel("Move to Dock")
  }
}

/** A worker's browser tab in the strip above its panes, after its shown files. Drag it onto the dock to move it there. */
struct WorkerBrowserTab: View {
  let space: Workspace
  let card: Worker
  let tab: TabInfo
  let width: CGFloat
  @State private var hover = false

  private var view: String { browserView + tab.id }
  private var active: Bool { space.pane?.view == view }
  private var visible: Bool { space.left?.view == view || space.right?.view == view }
  /** A page that failed on its first load is named by the site it tried. */
  private var title: String {
    guard tab.url.isEmpty, let host = space.browser.tabs[tab.id]?.failedURL?.host else { return tab.label }
    return host
  }

  var body: some View {
    let labelWidth = min(168, max(56, width - 107))
    HStack(spacing: 0) {
      Button {
        if space.commandClick, let url = URL(string: tab.url) { space.openExternal(url) }
        else if NSApp.currentEvent?.modifierFlags.contains(.option) == true { space.show(view, in: space.opposite) }
        else { space.tab(view) }
      } label: {
        HStack(spacing: 6) {
          Group {
            if let icon = space.tabIcons.icon(tab) {
              Image(nsImage: icon).resizable().interpolation(.high).scaledToFit().frame(width: 14, height: 14)
            } else if tab.loading {
              ProgressView().controlSize(.mini).frame(width: 14, height: 14)
            } else {
              Image(systemName: "globe").foregroundStyle(visible ? Color.accentColor : .secondary)
            }
          }
          Text(title).lineLimit(1).truncationMode(.middle)
            .fontWeight(visible ? .semibold : .regular).frame(maxWidth: labelWidth)
        }
        .padding(.leading, 9).padding(.trailing, 3).frame(height: 27).contentShape(Rectangle())
      }
      .help(title + (tab.host.map { "\n" + $0 } ?? "") + "\nBrowser tab of \(card.callsign). Drag onto the dock to move it there.")
      .accessibilityLabel("Browser tab · " + title)
      .accessibilityAddTraits(active ? .isSelected : [])
      Button { _ = space.browser.close(tab.id) } label: {
        Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
          .frame(width: 22, height: 27).contentShape(Rectangle())
      }
      .help("Close tab").accessibilityLabel("Close tab · " + tab.label)
      .opacity(visible || hover ? 1 : 0).allowsHitTesting(visible || hover)
    }
    .fixedSize().padding(.trailing, 3)
    .background {
      // A browser tab's outline is dashed, as its dock mark is outlined, so it never reads as a shown file.
      let shape = RoundedRectangle(cornerRadius: 6)
      shape.fill(active ? Color.accentColor.opacity(0.15) : Color.primary.opacity(visible || hover ? 0.08 : 0.035))
      shape.strokeBorder(active ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.16),
                         style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .onDrag { space.dragProvider(tab) }
    .contextMenu {
      if space.right == nil {
        Button("Open Beside") { space.show(view, in: .right) }.disabled(visible)
      } else if !visible {
        Button("Open on Left") { space.show(view, in: .left) }
        Button("Open on Right") { space.show(view, in: .right) }
      }
      Divider()
      Button("Move to Dock") { space.moveToDock(tab.id) }
      Button("Move and Pin to Dock") { space.pinToDock(tab) }
        .disabled(!tab.pinnable || space.savingPins || space.pin(for: tab) != nil)
      Divider()
      if let url = URL(string: tab.url), tab.pinnable {
        Button("Open in Default Browser") { space.openExternal(url) }
        Button("Copy Link") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(url.absoluteString, forType: .string)
        }
      }
      Divider()
      Button("Close Tab") { _ = space.browser.close(tab.id) }
    }
  }
}
