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
  /** Where each tab of the strip sits, as its layout last placed it. */
  @State private var frames: [String: CGRect] = [:]
  private var visible: [Showing] { card.shown.filter { !space.closedShowings.contains($0.id) } }

  /** The strip's tabs in order: shown files newest first, then the worker's browser tabs in the order they opened. */
  private var order: [String] { visible.map(\.id) + space.workerTabs(card).map { browserView + $0.id } }

  /**
   * The strip tab to keep in view: the focused pane's, else the other pane's, once it is in the strip. A new or
   * re-shown file is newest, so it enters at the leading edge beside Shown; a new browser tab enters last, beside +.
   * Either way it becomes the open tab, and revealing the open tab is what brings it into view. A browser tab opens
   * in its pane before the strip lists it, so it counts only once it is there.
   */
  private var kept: String? {
    let views = space.side == .left ? [space.left?.view, space.right?.view] : [space.right?.view, space.left?.view]
    let order = order
    return views.compactMap { $0 }.first { order.contains($0) }
  }

  var body: some View {
    HStack(spacing: 9) {
      overview
      Divider().frame(height: 16)
      tabs
      // Outside the scrolled tabs, so a new browser tab is always one click away and appears right beside it.
      SymbolButton(name: "plus", title: "New browser tab for \(card.callsign)") {
        space.openWorkerTab(nil, for: card.id)
      }.scaleEffect(0.85).padding(.leading, -6)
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
      ScrollView(.horizontal) {
        HStack(spacing: 4) {
          ForEach(visible) { item in
            ShownTab(space: space, card: card, item: item, width: size.size.width).placed(item.id) { frames[$0] = $1 }
          }
          let browsing = space.workerTabs(card)
          if !browsing.isEmpty {
            if !visible.isEmpty { Divider().frame(height: 16).padding(.horizontal, 3) }
            ForEach(browsing, id: \.id) { tab in
              WorkerBrowserTab(space: space, card: card, tab: tab, width: size.size.width).placed(browserView + tab.id) { frames[$0] = $1 }
            }
          }
        }
        .frame(height: 36)
        .coordinateSpace(.named(stripSpace))
        .background(StripScroller(kept: kept, frame: kept.flatMap { frames[$0] }))
      }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: 36)
      .onChange(of: kept) { _, id in
        if id != nil, id == fresh { fresh = nil }
      }
      // A showing that arrives without opening (its worker isn't in front) only lights the count: the strip stays put.
      .onChange(of: card.shown.first?.id) { _, id in
        guard let id else { return }
        fresh = space.left?.view == id || space.right?.view == id ? nil : id
      }
    }
  }
}

private let stripSpace = "shown-strip"

private extension View {
  func placed(_ id: String, _ place: @escaping (String, CGRect?) -> Void) -> some View {
    onGeometryChange(for: CGRect.self) { $0.frame(in: .named(stripSpace)) } action: { place(id, $0) }
      .onDisappear { place(id, nil) }
  }
}

/** Where the strip's visible part starts so that all of `frame` shows, moving the least from `visible`. */
private func revealing(_ frame: CGRect, in visible: CGRect) -> CGFloat {
  let margin: CGFloat = 6
  var x = visible.minX
  if frame.maxX + margin > x + visible.width { x = frame.maxX + margin - visible.width }
  if frame.minX - margin < x { x = frame.minX - margin }
  return x
}

/**
 * The strip's scroll view, as AppKit has it, keeping the open tab in view. Opening a tab moves the strip the least
 * that shows all of it, and it stays shown as the layout changes under it (a tab joining, the open file's actions
 * appearing, a resize) until you scroll the strip yourself. Each move waits for the frames the layout actually gave:
 * the tab's own, and the scroll view's content, which takes a new width only after the SwiftUI pass that changed it.
 *
 * It only moves sideways. The scroll view is taller than the strip (SwiftUI pads it by the title bar's safe area), so
 * a wheel or swipe over it loses its vertical movement: a mostly vertical one moves the strip sideways instead, the
 * way a mouse wheel reaches tabs past the edge.
 */
private struct StripScroller: NSViewRepresentable {
  let kept: String?
  let frame: CGRect?

  final class Watch: NSView {
    private weak var strip: NSScrollView?
    private var kept: String?
    /** Where the kept tab sits in the strip's content. */
    private var place: CGRect?
    private var keeping = false
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    func keep(_ id: String?, at frame: CGRect?) {
      if id != kept { keeping = id != nil }
      kept = id
      place = frame
      reveal()
    }

    private func reveal() {
      guard keeping, let place, let strip, let content = strip.documentView,
            content.frame.width + 1 >= place.maxX else { return }
      move(strip, to: revealing(place, in: strip.contentView.bounds))
    }

    private func move(_ strip: NSScrollView, to offset: CGFloat) {
      guard let content = strip.documentView else { return }
      let clip = strip.contentView
      let x = min(max(0, offset), max(0, content.frame.width - clip.bounds.width))
      guard x != clip.bounds.minX || clip.bounds.minY != 0 else { return }
      clip.setBoundsOrigin(NSPoint(x: x, y: 0))
      strip.reflectScrolledClipView(clip)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
      observers.forEach(NotificationCenter.default.removeObserver)
      observers = []
      strip = nil
      guard window != nil, let strip = enclosingScrollView, let content = strip.documentView else { return }
      self.strip = strip
      // Moving the strip into the split header can measure the selected tab before AppKit attaches it.
      reveal()
      // The content taking its new width, or the strip its own (a resize keeps the open tab in view again).
      for (view, resize) in [(content, false), (strip.contentView, true)] {
        view.postsFrameChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self else { return }
            if resize { self.keeping = self.kept != nil }
            self.reveal()
          }
        })
      }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        // Only over this strip, as hit testing finds it: a hidden strip under a renderer or the dock's page passes.
        guard let self, let strip = self.strip, event.window === window,
              let hit = window?.contentView?.superview?.hitTest(event.locationInWindow), hit.isDescendant(of: strip)
        else { return event }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        guard dx != 0 || dy != 0 else { return event }
        keeping = false
        // Leave horizontal gestures with AppKit. A vertical wheel event can have only one axis,
        // so rewriting its second axis can lose the entire delta. Move the clip directly instead.
        guard dy != 0 else { return event }
        let delta = abs(dy) > abs(dx) ? dy : dx
        let distance = event.hasPreciseScrollingDeltas ? delta : delta * strip.horizontalLineScroll
        move(strip, to: strip.contentView.bounds.minX - distance)
        return nil
      }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Watch { Watch() }
  func updateNSView(_ view: Watch, context: Context) { view.keep(kept, at: frame) }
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
