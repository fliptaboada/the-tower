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
  var compact = false
  @State private var fresh: String?
  private var visible: [Showing] { card.shown.filter { !space.closedShowings.contains($0.id) } }

  var body: some View {
    HStack(spacing: 9) {
      overview
      Divider().frame(height: 16)
      tabs
    }
    .font(.system(size: 12))
    .frame(height: 36)
  }

  private var overview: some View {
    HStack(spacing: 1) {
      Button { space.tab(gallery) } label: {
        HStack(spacing: 5) {
          if space.right == nil {
            Image(systemName: "square.grid.2x2")
          } else {
            Image(systemName: space.tabSide == .left ? "rectangle.lefthalf.inset.filled" : "rectangle.righthalf.inset.filled")
          }
          if !compact { Text("Shown").fontWeight(.medium) }
          Text(String(card.shown.count)).font(.system(size: 10, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
            .background(fresh == nil ? Color.primary.opacity(0.08) : Color.accentColor.opacity(0.25), in: Capsule())
        }.frame(height: 27).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(space.pane?.view == gallery ? Color.accentColor : .secondary)
      .help(space.right == nil ? "Browse all shown files and links" :
        space.tabSide == .left ? "Open shown files on the left" : "Open shown files on the right")
      .accessibilityLabel("Shown · \(card.shown.count)")
      Menu {
        ForEach(card.shown) { item in
          Button { space.tab(item.id) } label: {
            Label(item.label, systemImage: item.id == space.pane?.view ? "checkmark" : item.symbol)
          }
        }
      } label: {
        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
          .frame(width: 20, height: 27).contentShape(Rectangle())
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
            let browsing = space.workerTabs(card)
            if !browsing.isEmpty {
              if !visible.isEmpty { Divider().frame(height: 16).padding(.horizontal, 3) }
              ForEach(browsing, id: \.id) { tab in
                WorkerBrowserTab(space: space, card: card, tab: tab, width: size.size.width).id(browserView + tab.id)
              }
            }
            SymbolButton(name: "plus", title: "New browser tab for \(card.callsign)") {
              space.openWorkerTab(nil, for: card.id)
            }.scaleEffect(0.85)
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
        .onChange(of: space.paneTab?.id) { _, id in
          if let id { proxy.scrollTo(browserView + id) }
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

  private var hint: String {
    if visible { return "" }
    if space.right == nil { return "\n⌥-click to open beside" }
    return space.tabSide == .left ? "\nOpen on the left" : "\nOpen on the right"
  }

  var body: some View {
    // Reserve a complete row of actions, even if this tab becomes active in a narrow split.
    let labelWidth = min(168, max(56, width - (item.session == nil ? 107 : 141)))
    HStack(spacing: 0) {
      Button {
        if space.commandClick { space.openInBrowser(item) }
        else if NSApp.currentEvent?.modifierFlags.contains(.option) == true { space.show(item.id, in: space.opposite) }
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
      .help(item.label + "\n" + item.target + hint + "\n⌘-click to open in the default browser")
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
      if space.right == nil {
        Button("Open Beside") { space.show(item.id, in: .right) }.disabled(visible)
      } else if !visible {
        Button("Open on Left") { space.show(item.id, in: .left) }
        Button("Open on Right") { space.show(item.id, in: .right) }
      }
      Button("Open in New Window") { openWindow(value: Pane(card.id, item.id)) }
      Button("Open in Browser Tab") { space.openInBrowser(item) }
      Divider()
      if item.kind == .file {
        if card.root(containing: item.target) != nil {
          Button("Open in Files") { space.openInFiles(item.target) }
        }
        Button("Reveal in Finder") { space.fileAction("reveal", on: item) }
        Button("Open in Editor") { space.fileAction("edit", on: item) }
      }
      Button(item.kind == .file ? "Copy Path" : "Copy Link") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.target, forType: .string)
      }
      ExtensionMenu(space: space, key: item.id, title: item.label)
      Divider()
      Button("Close Tab") { space.closeShowing(item) }
    }
  }

  private func action(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      Image(systemName: symbol)
        .font(.system(size: symbol == "xmark" ? 10 : 12, weight: .medium))
        .frame(width: 22, height: 27).contentShape(Rectangle())
    }
    .help(label).accessibilityLabel(label + " · " + item.label)
  }
}
