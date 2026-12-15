import SwiftUI

extension Showing {
  var symbol: String {
    guard kind == .file else { return kind == .link ? "link" : "globe" }
    switch (target as NSString).pathExtension.lowercased() {
    case "png", "jpg", "jpeg", "heic", "webp", "gif", "svg", "avif": return "photo"
    case "html", "htm": return "safari"
    case "mov", "mp4", "webm": return "film"
    case "wav", "mp3", "m4a": return "waveform"
    case "pdf": return "doc.richtext"
    case "md", "markdown", "txt": return "doc.text"
    default: return "doc"
    }
  }
}

/** Files share one strip across both panes. The overview remains available even after
 * closing every tab. A click on an already visible file focuses its pane. */
struct ShownTabs: View {
  let space: Workspace
  let card: Worker
  @State private var fresh: String?
  private var compact: Bool {
    let sidebar = space.sidebar ? space.sidebarWidth : 0
    let dock: CGFloat = space.dockVisible ? 55 : 0
    return space.right != nil && space.windowWidth - sidebar - dock < 700
  }
  private var visible: [Showing] { card.shown.filter { !space.closedShowings.contains($0.id) } }

  var body: some View {
    HStack(spacing: 9) {
      if space.right != nil, let left = space.left {
        pane(left, side: .left)
        Divider().frame(height: 18)
      }
      overview
      Divider().frame(height: 16)
      tabs
      if let right = space.right {
        Divider().frame(height: 18)
        pane(right, side: .right)
      }
    }
    .font(.system(size: 12))
    .padding(.leading, space.right == nil ? 16 : 9).padding(.trailing, 9)
    .frame(height: 37)
    .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
    .overlay(alignment: .bottom) { Divider() }
  }

  private var overview: some View {
    HStack(spacing: 1) {
      Button { space.tab(gallery) } label: {
        HStack(spacing: 5) {
          Image(systemName: "square.grid.2x2")
          if !compact { Text("Shown").fontWeight(.medium) }
          Text(String(card.shown.count)).font(.system(size: 10, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
            .background(fresh == nil ? Color.primary.opacity(0.08) : Color.accentColor.opacity(0.25), in: Capsule())
        }.frame(height: 28).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(space.pane?.view == gallery ? Color.accentColor : .secondary)
      .help("Browse all shown files and links").accessibilityLabel("Shown · \(card.shown.count)")
      Menu {
        ForEach(card.shown) { item in
          Button { space.tab(item.id) } label: {
            Label(item.label, systemImage: item.id == space.pane?.view ? "checkmark" : item.symbol)
          }
        }
      } label: {
        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
          .frame(width: 20, height: 26).contentShape(Rectangle())
      }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
      .accessibilityLabel("All shown files").help("All shown files and links")
    }.fixedSize()
  }

  private var tabs: some View {
    GeometryReader { size in
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          HStack(spacing: 4) {
            ForEach(visible) { item in
              ShownTab(space: space, card: card, item: item, width: size.size.width).id(item.id)
            }
          }
          .frame(height: 36)
        }
        .scrollIndicators(.hidden)
        .onChange(of: space.currentShowing?.id, initial: true) { _, id in
          if let id {
            if id == fresh { fresh = nil }
            proxy.scrollTo(id)
          }
        }
        .onChange(of: size.size.width) { _, _ in
          if let id = space.currentShowing?.id { proxy.scrollTo(id) }
        }
        .onChange(of: card.shown.first?.id) { _, id in
          guard let id else { return }
          fresh = space.left?.view == id || space.right?.view == id ? nil : id
          proxy.scrollTo(space.currentShowing?.id ?? id, anchor: .leading)
        }
      }
    }
  }

  private func pane(_ pane: Pane, side: Side) -> some View {
    let close = SymbolButton(name: "xmark", title: side == .left ? "Close left pane" : "Close right pane") {
      space.close(side)
    }
    return HStack(spacing: 3) {
      if side == .left { close.scaleEffect(0.8) }
      PanelMenu(space: space, card: card, current: pane.view, side: side)
        .foregroundStyle(space.side == side ? Color.primary : .secondary)
      if side == .right { close.scaleEffect(0.8) }
    }.fixedSize()
  }
}

private struct ShownTab: View {
  let space: Workspace
  let card: Worker
  let item: Showing
  let width: CGFloat
  @State private var hover = false
  @Environment(\.openWindow) private var openWindow

  private var active: Bool { space.pane?.view == item.id }
  private var visible: Bool { space.left?.view == item.id || space.right?.view == item.id }

  var body: some View {
    // Reserve a complete row of actions, even if this tab becomes active in a narrow split.
    let labelWidth = min(168, max(56, width - (item.session == nil ? 107 : 141)))
    HStack(spacing: 0) {
      Button {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true { space.show(item.id, in: space.opposite) }
        else { space.tab(item.id) }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: item.symbol).foregroundStyle(visible ? Color.accentColor : .secondary)
          Text(item.label).lineLimit(1).truncationMode(.middle)
            .fontWeight(visible ? .semibold : .regular).frame(maxWidth: labelWidth)
          if let session = item.session { Text(session).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(.leading, 9).padding(.trailing, 3).frame(height: 27).contentShape(Rectangle())
      }
      .help(item.label + "\n" + item.target + (visible ? "" : "\n⌥-click to open beside"))
      .accessibilityAddTraits(active ? .isSelected : [])
      if active {
        if item.kind == .file {
          action("folder", "Reveal in Finder") { space.fileAction("reveal", on: item) }
        }
        action("arrow.up.right.square", "Open in browser tab") { space.openInBrowser(item) }
      }
      action("xmark", "Close tab") { space.closeShowing(item) }
        .opacity(visible || hover ? 1 : 0)
        .allowsHitTesting(visible || hover)
    }
    .fixedSize().padding(.trailing, 3)
    .background {
      let shape = RoundedRectangle(cornerRadius: 6)
      shape.fill(active ? Color.accentColor.opacity(0.15) : Color.primary.opacity(visible || hover ? 0.08 : 0.035))
      if active { shape.strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1) }
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .contextMenu {
      Button("Open Beside") { space.show(item.id, in: space.opposite) }.disabled(visible)
      Button("Open in New Window") { openWindow(value: Pane(card.id, item.id)) }
      Button("Open in Browser Tab") { space.openInBrowser(item) }
      Divider()
      if item.kind == .file {
        Button("Reveal in Finder") { space.fileAction("reveal", on: item) }
        Button("Open in Editor") { space.fileAction("edit", on: item) }
      }
      Button(item.kind == .file ? "Copy Path" : "Copy Link") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.target, forType: .string)
      }
      Divider()
      Button("Close Tab") { space.closeShowing(item) }
    }
  }

  private func action(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      Image(systemName: symbol)
        .font(.system(size: symbol == "xmark" ? 10 : 12, weight: .medium))
        .frame(width: 22, height: 26).contentShape(Rectangle())
    }
    .help(label).accessibilityLabel(label + " · " + item.label)
  }
}
