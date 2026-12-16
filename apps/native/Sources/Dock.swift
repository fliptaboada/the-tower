import SwiftUI

extension ColorScheme {
  var rail: Color { ThemePalette.shared.color("sunk", self) ?? Color(rgb: self == .dark ? 0x0b0b0e : 0xd7d9df) }
}

/** Only paint the join. The terminal and WebKit keep their rectangular surfaces and hit targets. */
struct DockCorner: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.pixelLength) private var pixel
  private let radius: CGFloat = 16

  var body: some View {
    GeometryReader { box in
      let bend = Path { path in
        path.move(to: CGPoint(x: 0, y: radius))
        path.addArc(tangent1End: .zero, tangent2End: CGPoint(x: radius, y: 0), radius: radius)
      }
      Path { path in
        path.addPath(bend)
        path.addLine(to: .zero)
        path.closeSubpath()
      }.fill(scheme.rail)
      Path { path in
        path.addPath(bend)
        path.addLine(to: CGPoint(x: box.size.width, y: 0))
        path.move(to: CGPoint(x: 0, y: radius))
        path.addLine(to: CGPoint(x: 0, y: box.size.height))
      }
      .stroke(.primary.opacity(0.085), lineWidth: pixel)
      .offset(x: pixel / 2, y: pixel / 2)
    }
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct RendererChoices: View {
  let space: Workspace

  var body: some View {
    ForEach(space.renderers) { entry in
      Button(entry.title(on: space.board)) { space.openRenderer(entry.name) }
    }
    Divider()
    Button("Refresh Renderers") { space.refreshRenderers() }
  }
}

/** The rail is derived from the current renderer catalogue, Dock's settings and WebKit's open tabs. */
enum DockItem: Identifiable {
  case renderer(Renderer)
  case pin(TabPin)
  case tab(TabInfo)

  var isRenderer: Bool {
    if case .renderer = self { return true }
    return false
  }

  var pin: TabPin? {
    if case .pin(let pin) = self { return pin }
    return nil
  }

  var host: String? {
    switch self {
    case .renderer: nil
    case .pin(let pin): URL(string: pin.url)?.host
    case .tab(let tab): tab.host
    }
  }

  func label(on board: Board?) -> String {
    switch self {
    case .renderer(let renderer): renderer.title(on: board)
    case .pin(let pin): pin.label
    case .tab(let tab): tab.label
    }
  }

  var id: String {
    switch self {
    case .renderer(let r): "renderer/" + r.name
    case .pin(let p): "pin/" + p.url
    case .tab(let tab): "tab/" + tab.id
    }
  }
}

extension TabInfo {
  var host: String? { URL(string: url)?.host }
  var label: String { title.isEmpty ? host ?? "New Tab" : title }
  var pinnable: Bool {
    guard let target = URL(string: url), let scheme = target.scheme else { return false }
    return ["http", "https"].contains(scheme) && target.host != nil && target.user == nil && target.password == nil
  }
}

extension Workspace {
  var dockWidth: CGFloat { dockVisible ? 55 : 0 }

  var pins: [TabPin] { board?.dock?.settings?.tabs ?? windowPins }

  var destinations: [DockItem] {
    let settings = board?.dock?.settings
    let order = settings?.order ?? []
    let hidden = settings?.hidden ?? []
    let visible = renderers.filter { $0.name != "dock" && !hidden.contains($0.name) }
      .sorted { (order.firstIndex(of: $0.name) ?? order.count) < (order.firstIndex(of: $1.name) ?? order.count) }
    var items = visible.map(DockItem.renderer)
    var listed = Set<String>()
    for pin in pins where listed.insert(pin.url).inserted { items.append(.pin(pin)) }
    for tab in dockTabs where pinByTab[tab.id].map(listed.contains) != true { items.append(.tab(tab)) }
    return items
  }

  func tabID(for pin: TabPin) -> String? {
    pinByTab.first { $0.value == pin.url }?.key
  }

  func openTab(for item: DockItem) -> TabInfo? {
    switch item {
    case .renderer: return nil
    case .tab(let tab): return tab
    case .pin(let pin):
      let id = tabID(for: pin)
      return tabs.first { $0.id == id }
    }
  }

  func pin(for tab: TabInfo) -> TabPin? {
    pins.first { $0.url == (pinByTab[tab.id] ?? tab.url) }
  }

  var foregroundTab: TabInfo? { tabs.first { $0.id == browserID } }

  func visit(_ item: DockItem) {
    if commandClick, let address = openTab(for: item)?.url ?? item.pin?.url,
       let url = URL(string: address), ["http", "https"].contains(url.scheme) {
      return openExternal(url)
    }
    switch item {
    case .renderer(let renderer): openRenderer(renderer.name)
    case .tab(let tab): showBrowserTab(tab.id)
    case .pin(let pin):
      if let id = tabID(for: pin) { showBrowserTab(id); return }
      guard let url = URL(string: pin.url), let scheme = url.scheme,
            ["https", "http"].contains(scheme), url.host != nil else {
        issue = "Check the address for \(pin.label) in Dock’s settings."
        return
      }
      let tab = browser.open(url)
      pinByTab[tab.id] = pin.url
    }
  }

  func visitFromNewTab(_ item: DockItem) {
    let blank = foregroundTab
    visit(item)
    if let blank, blank.url.isEmpty, !blank.loading, browserID != blank.id { _ = browser.close(blank.id) }
  }

  func cycleTab(_ direction: Int) {
    let ids: [String] = destinations.compactMap {
      switch $0 {
      case .renderer: nil
      case .tab(let tab): tab.id
      case .pin(let pin): tabID(for: pin)
      }
    }
    guard let start = ids.firstIndex(where: { $0 == browserID }) else { return }
    showBrowserTab(ids[(start + direction + ids.count) % ids.count])
  }

  func closeBrowser() {
    for id in tabs.map(\.id) { _ = browser.close(id) }
  }

  func focusAddress() {
    if browserID == nil && paneTab == nil { browser.open(nil) }
    else { addressToken += 1 }
  }

  /** The worker in the workspace behind a dock tab or renderer: where Move to Worker sends a tab. */
  var workerBehind: Worker? { board?.worker(left?.workerID) }

  func pinTab(_ tab: TabInfo) {
    guard tab.pinnable, pin(for: tab) == nil else { return }
    let pin = TabPin(url: tab.url, label: tab.label)
    changePins(pins + [pin]) {
      if self.browser.tabs[tab.id] != nil { self.pinByTab[tab.id] = pin.url }
    }
  }

  func unpin(_ pin: TabPin) {
    changePins(pins.filter { $0.url != pin.url }) {
      self.pinByTab = self.pinByTab.filter { $0.value != pin.url }
    }
  }

  private func changePins(_ next: [TabPin], then: @escaping () -> Void) {
    guard !savingPins else { return }
    guard let dock = board?.dock else {
      windowPins = next
      then()
      return
    }
    guard let tower, online else { issue = "Reconnect to Tower to edit pinned tabs."; return }
    let original = pins
    savingPins = true
    Task {
      defer { savingPins = false }
      do {
        try await tower.setPins(next, replacing: original, dockID: dock.id)
        then()
      } catch { issue = error.localizedDescription }
    }
  }
}

private func initials(_ name: String) -> String {
  let parts = name.split { $0.isWhitespace || "-_.".contains($0) }
  let text = parts.count > 1 ? String(parts.prefix(2).compactMap(\.first)) : String(name.prefix(2))
  return text.prefix(1).uppercased() + text.dropFirst()
}

private func markColor(_ name: String, _ custom: String?) -> Color {
  if let color = Color(hex: custom) { return color }
  let hash = name.utf16.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
  return Color(hue: Double(hash % 360) / 360, saturation: 0.32, brightness: 0.88)
}

/** An anchor keeps the label next to its tab while the rail scrolls. Render on
 * top of the whole stage so neither the scroll view nor the web view clips it. */
private struct TabHint {
  let title: String
  let site: String?
  let shortcut: String
}

private struct HintAnchor: PreferenceKey {
  static var defaultValue: (TabHint, Anchor<CGRect>)? { nil }
  static func reduce(value: inout (TabHint, Anchor<CGRect>)?, nextValue: () -> (TabHint, Anchor<CGRect>)?) {
    value = nextValue() ?? value
  }
}

struct TabTooltip: ViewModifier {
  func body(content: Content) -> some View {
    content.overlayPreferenceValue(HintAnchor.self) { value in
      if let (tip, anchor) = value {
        GeometryReader { proxy in
          let row = proxy[anchor]
          if row.midY > 0, row.midY < proxy.size.height {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
              VStack(alignment: .leading, spacing: 3) {
                Text(tip.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(3)
                if let site = tip.site, site != tip.title {
                  Text(site).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
              }
              if !tip.shortcut.isEmpty { Text(tip.shortcut).font(.callout).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 9).padding(.horizontal, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.13)) }
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
            .frame(maxWidth: 300, alignment: .leading)
            .alignmentGuide(.top) { $0.height / 2 }
            .frame(maxHeight: .infinity, alignment: .top)
            .offset(x: row.maxX + 7, y: min(proxy.size.height - 46, max(46, row.midY)))
          }
        }.allowsHitTesting(false).accessibilityHidden(true)
      }
    }
  }
}

private struct RailButton<Content: View>: View {
  let title: String
  let selected: Bool
  var open = false
  var hint: TabHint?
  let action: () -> Void
  @ViewBuilder let content: () -> Content
  @State private var hovered = false
  @State private var reveal = false

  var body: some View {
    Button { reveal = false; action() } label: {
      content()
        .frame(width: 38, height: 38)
        .background(.primary.opacity(hovered ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10))
        .frame(width: 54, height: 40)
        .overlay(alignment: .leading) {
          if selected {
            Capsule().fill(.primary).frame(width: 4, height: 22)
          } else if open {
            Circle().fill(.secondary).frame(width: 5, height: 5).padding(.leading, 2)
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .onHover {
      hovered = $0
      if !$0 { reveal = false }
    }
    .task(id: hovered) {
      guard hovered, hint != nil else { return }
      do { try await Task.sleep(for: .milliseconds(110)); reveal = true } catch {}
    }
    .anchorPreference(key: HintAnchor.self, value: .bounds) { anchor in
      reveal && hovered ? hint.map { ($0, anchor) } : nil
    }
  }
}

struct NativeDock: View {
  let space: Workspace

  var body: some View {
    let items = space.destinations
    VStack(spacing: 4) {
      RailButton(title: "Workers  ⌃0", selected: space.showingWorkers, action: space.backToWorkers) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 37, height: 37)
      }.help("Workers  ⌃0")
      rule
      ScrollViewReader { proxy in
        ScrollView(.vertical) {
          VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
              let key = index < 9 ? "  ⌃\(index + 1)" : ""
              if index > 0, items[index - 1].isRenderer, !item.isRenderer {
                rule.padding(.vertical, 7)
              }
              mark(item, key: key).id(item.id)
            }
          }
        }
        .scrollIndicators(.hidden)
        .onChange(of: space.browserID) { _, id in
          if let id { proxy.scrollTo(space.pinByTab[id].map { "pin/" + $0 } ?? "tab/" + id) }
        }
        .onChange(of: space.renderer) { _, name in
          if let name { proxy.scrollTo("renderer/" + name) }
        }
      }
      SymbolButton(name: "plus", title: "New browser tab  ⌘T") { space.browser.open(nil) }
        .padding(3).background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
      Menu {
        let other = space.renderers.filter { renderer in !items.contains { $0.id == "renderer/" + renderer.name } }
        Button("New Browser Tab") { space.browser.open(nil) }
        Divider()
        ForEach(items) { item in
          Button(item.label(on: space.board)) { space.visit(item) }
        }
        if !other.isEmpty {
          Menu("Other Renderers") {
            ForEach(other) { entry in
              Button(entry.title(on: space.board)) { space.openRenderer(entry.name) }
            }
          }
        }
        Divider()
        Button("Refresh Renderers") { space.refreshRenderers() }
        Button("Hide Dock") { space.dockVisible = false }
      } label: {
        Image(systemName: "square.grid.2x2").font(.system(size: 15)).frame(width: 32, height: 33)
          .contentShape(Rectangle())
      }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("Renderers and browser tabs").accessibilityLabel("Renderers and browser tabs")
    }
    .padding(.top, 4).padding(.bottom, 10)
    .padding(.trailing, 1).frame(width: space.dockWidth)
    .modifier(DockDrop(space: space))
  }

  private var rule: some View { Divider().frame(width: 26) }

  @ViewBuilder private func mark(_ item: DockItem, key: String) -> some View {
    switch item {
    case .renderer(let r):
      let custom = space.board?.dock?.settings?.marks?[r.name]
      let color = markColor(r.name, custom?.color)
      RailButton(title: item.label(on: space.board) + key, selected: space.renderer == r.name && space.browserID == nil,
                 action: { space.visit(item) }) {
        Text(custom?.initials ?? initials(r.name)).font(.system(size: 13, weight: .semibold))
          .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Color(rgb: 0x17171a))
          .frame(width: 32, height: 32).background(color, in: RoundedRectangle(cornerRadius: 9))
      }.help(item.label(on: space.board) + key)
    case .pin, .tab:
      browserMark(item, key: key, tab: space.openTab(for: item), pin: item.pin)
    }
  }

  private func browserMark(_ item: DockItem, key: String, tab: TabInfo?, pin: TabPin?) -> some View {
    let title = tab?.label ?? item.label(on: space.board)
    let site = tab?.host ?? item.host
    let color = markColor(site ?? title, pin?.color)
    let icon = space.tabIcons.icon(tab, pin: pin)
    return RailButton(title: title + key + (site.map { "\n" + $0 } ?? ""),
                      selected: tab != nil && space.browserID == tab?.id, open: tab != nil,
                      hint: TabHint(title: title, site: site, shortcut: key.trimmingCharacters(in: .whitespaces)),
                      action: { space.visit(item) }) {
      ZStack {
        RoundedRectangle(cornerRadius: 9)
          .strokeBorder(icon == nil ? color : color.opacity(0.52), lineWidth: icon == nil ? 2 : 1)
          .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
        if let icon {
          Image(nsImage: icon).resizable().interpolation(.high).scaledToFit().frame(width: 20, height: 20)
        } else if tab?.loading == true {
          ProgressView().controlSize(.small)
        } else if site == nil {
          Image(systemName: "globe")
        } else {
          Text(pin?.initials ?? initials(pin?.label ?? title))
            .font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
      }
      .frame(width: 32, height: 32)
      .overlay(alignment: .topTrailing) {
        if pin != nil {
          Image(systemName: "pin.fill").font(.system(size: 8)).padding(3)
            .background(.background, in: Circle()).offset(x: 4, y: -3)
        }
      }
    }
    .contextMenu {
      Button(title) { space.visit(item) }
      if let address = tab?.url ?? pin?.url, let url = URL(string: address), ["http", "https"].contains(url.scheme) {
        Button("Open in Default Browser") { space.openExternal(url) }
      }
      if let pin {
        Button("Unpin Tab") { space.unpin(pin) }.disabled(space.savingPins)
      } else if let tab {
        Button("Pin Tab") { space.pinTab(tab) }.disabled(!tab.pinnable || space.savingPins || space.pin(for: tab) != nil)
      }
      if let tab, let card = space.workerBehind {
        Button("Move to \(card.callsign)") { space.moveToWorker(tab.id, card) }
      }
      if let tab {
        Button("Close Tab") { _ = space.browser.close(tab.id) }
      }
    }
  }
}

/** The rail takes a worker's tab dragged from its strip, and says so while one hovers over it. */
struct DockDrop: ViewModifier {
  let space: Workspace
  @State private var over = false

  func body(content: Content) -> some View {
    content
      .overlay {
        if over {
          RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12))
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
            .padding(3)
            .overlay(alignment: .center) {
              Image(systemName: "rectangle.lefthalf.inset.filled.arrow.left")
                .font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.accentColor)
                .padding(8).background(.background, in: Circle())
            }
            .allowsHitTesting(false)
            .accessibilityLabel("Drop to move the tab to the dock")
        }
      }
      .onDrop(of: [browserTabDrag], isTargeted: $over) { space.dropOnDock($0) }
  }
}
