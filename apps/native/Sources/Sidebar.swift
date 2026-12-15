import SwiftUI

extension Color {
  init(rgb: UInt32) {
    self.init(red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
  }

  init?(hex: String?) {
    guard let hex, hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    self.init(rgb: value)
  }
}

private extension Worker {
  func tint(_ scheme: ColorScheme) -> Color {
    let dark = scheme == .dark
    switch attention {
    case "working": return Color(rgb: dark ? 0xffbc4a : 0x8a4a00)
    case "needs": return Color(rgb: dark ? 0xff8e84 : 0xb11c1c)
    case "ready": return Color(rgb: dark ? 0x71dd91 : 0x116632)
    case "broken": return Color(rgb: dark ? 0xe9a1fc : 0x853995)
    default: return .secondary
    }
  }

  var lamp: Color {
    switch attention {
    case "working": Color(rgb: 0xf9aa2e)
    case "needs": Color(rgb: 0xfb584e)
    case "ready": Color(rgb: 0x2ec665)
    case "broken": Color(rgb: 0xc77ee5)
    default: .secondary
    }
  }
}

struct Lamp: View {
  let card: Worker
  var body: some View {
    Circle().fill(card.lamp).frame(width: 8, height: 8)
      .help(card.status).accessibilityLabel(card.status)
  }
}

struct SymbolButton: View {
  let name, title: String
  var enabled = true
  let action: () -> Void
  @State private var hovered = false
  var body: some View {
    Button(action: action) {
      Image(systemName: name)
        .font(.system(size: 14, weight: .medium))
        .frame(width: 27, height: 27)
        .background(.primary.opacity(hovered && enabled ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .onHover { hovered = $0 }
    .help(title)
    .accessibilityLabel(title)
  }
}

/** The sidebar stays a fixed width. The split keeps its proportion. Both drag in window coordinates. */
struct ResizeHandle: NSViewRepresentable {
  let width: CGFloat
  let reset: CGFloat
  let resize: (CGFloat) -> Void

  final class Handle: NSView {
    var resize: ((CGFloat) -> Void)?
    var width: CGFloat = 0
    var reset: CGFloat = 0
    private var offset: CGFloat = 0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) {
      offset = event.locationInWindow.x - width
      if event.clickCount == 2 { resize?(reset) }
    }
    override func mouseDragged(with event: NSEvent) {
      resize?((event.locationInWindow.x - offset).rounded())
    }
    override func draw(_ dirtyRect: NSRect) {
      NSColor.separatorColor.setFill()
      NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
    }
  }

  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ handle: Handle, context: Context) {
    handle.width = width
    handle.reset = reset
    handle.resize = resize
  }
}

struct Sidebar: View {
  @Bindable var space: Workspace
  @State private var collapsed = Set<String>()
  @State private var unfolded = Set<String>()
  @FocusState private var typing: Bool
  @Environment(\.openWindow) private var openWindow

  @Environment(\.colorScheme) private var scheme
  private var board: Board? { space.board }
  private var query: String { space.query.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func matches(_ card: Worker) -> Bool {
    let phrase = query
    return phrase.isEmpty || [card.callsign, card.title, card.floor, card.branch, card.runtime, card.status, card.gist?.text ?? ""]
      .contains(where: { $0.localizedCaseInsensitiveContains(phrase) })
  }

  var body: some View {
    let workers = board?.workers ?? []
    let index = Dictionary(uniqueKeysWithValues: workers.map { ($0.id, $0) })
    let waiting = board?.inbox.compactMap { index[$0] } ?? []
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search workers", text: $space.query)
          .textFieldStyle(.plain)
          .focused($typing)
          .onSubmit { if let first = workers.first(where: matches) { space.select(first) } }
          .onExitCommand { space.query = ""; space.search = false }
        if space.query.isEmpty {
          Text("⌘K").font(.caption).foregroundStyle(.secondary)
        } else {
          Button { space.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 9).frame(height: 30)
      .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
      .overlay { if typing { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 2) } }
      .padding(.horizontal, 12).padding(.top, 9)
      .onChange(of: typing) { _, focused in space.search = focused }
      .onChange(of: space.search, initial: true) { _, asked in typing = asked }

      if query.isEmpty {
        if !waiting.isEmpty { tray(waiting) }
      } else {
        Text("Results").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 17).padding(.top, 12)
      }
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 4) {
            ForEach(board?.floors ?? []) { floor in
              let cards = floor.cards.filter(matches)
              if !cards.isEmpty || query.isEmpty { section(floor, cards, index) }
            }
            if board != nil, !workers.contains(where: { query.isEmpty ? $0.onDuty : matches($0) }) {
              Text(query.isEmpty ? "No workers on duty" : "No matching workers")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 20)
            }
          }.padding(.horizontal, 10).padding(.vertical, 6)
        }
        .onChange(of: space.left?.workerID) { _, id in
          if let id, let selected = index[id] {
            collapsed.remove(selected.project)
            if let floor = board?.floors.first(where: { $0.id == selected.project }),
               let owner = floor.rows.first(where: { $0.worker == id && $0.kind == .worker })?.foldedBy {
              unfolded.insert(owner)
            }
            DispatchQueue.main.async { proxy.scrollTo(id) }
          }
        }
      }
      if !space.dockVisible {
        Divider()
        HStack(spacing: 6) {
          Button { space.dockVisible = true } label: {
            Label("Show Dock", systemImage: "rectangle.leftthird.inset.filled")
          }.buttonStyle(.plain).help("Show dock  ⇧⌘D")
          Spacer()
          Menu { RendererChoices(space: space) } label: {
            Label("Renderers", systemImage: "square.3.layers.3d")
          }
          .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).disabled(!space.online)
        }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 36)
      }
    }
    .background(Color(rgb: scheme == .dark ? 0x19191c : 0xf0f1f4), ignoresSafeAreaEdges: [])
  }

  private func tray(_ waiting: [Worker]) -> some View {
    VStack(spacing: 0) {
      Button { space.inbox.toggle() } label: {
        HStack(spacing: 7) {
          Text("Waiting on you").fontWeight(.semibold)
          Text("\(waiting.count)").font(.system(size: 11, weight: .bold))
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 17)
            .background((waiting.first { $0.attention == "needs" } ?? waiting.first)?.lamp.opacity(0.26) ?? .clear, in: Capsule())
          Spacer()
          Image(systemName: space.inbox ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        }.padding(.horizontal, 10).frame(height: 29).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if space.inbox {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(waiting) { card in
              WorkerRow(space: space, card: card, compact: true)
            }
          }
        }
        .frame(height: WorkerRow.inboxHeight * CGFloat(min(4, waiting.count))).padding(.bottom, 4)
      }
    }
    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
    .padding(.horizontal, 10).padding(.top, 8)
  }

  private func section(_ floor: Floor, _ cards: [Worker], _ index: [String: Worker]) -> some View {
    let folded = collapsed.contains(floor.id) && query.isEmpty
    let color = Color(hex: floor.color) ?? Color.accentColor
    return VStack(spacing: 0) {
      Button {
        if folded { collapsed.remove(floor.id) } else { collapsed.insert(floor.id) }
      } label: {
        HStack(spacing: 7) {
          Text(String(format: "%02d", floor.number)).font(.system(size: 11, weight: .bold, design: .rounded))
            .frame(minWidth: 23, minHeight: 19)
            .background(color.opacity(0.42), in: RoundedRectangle(cornerRadius: 5))
          Text(floor.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
          Spacer()
          Text(String(query.isEmpty ? cards.filter(\.onDuty).count : cards.count)).font(.callout).foregroundStyle(.secondary)
        }.padding(.leading, 4).padding(.trailing, 9).frame(height: 27).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if !folded {
        if query.isEmpty {
          ForEach(floor.rows) { entry in
            if let card = index[entry.worker], entry.foldedBy.map(unfolded.contains) ?? true {
              branch(entry, card).modifier(CrewGuides(lines: entry.guides))
            }
          }
        } else {
          ForEach(cards) { card in row(card) }
        }
      }
    }.padding(.bottom, 3)
  }

  @ViewBuilder private func branch(_ entry: CrewRow, _ card: Worker) -> some View {
    switch entry.kind {
    case .worker:
      VStack(alignment: .leading, spacing: 0) {
        row(card)
        ForEach(Array(card.agents.enumerated()), id: \.offset) { _, description in
          Label(description, systemImage: "arrow.triangle.branch")
            .font(.caption).foregroundStyle(.secondary).lineLimit(1).help(description)
            .padding(.leading, 34).padding(.bottom, 4)
        }
      }
    case .away:
      Button { space.select(card) } label: {
        HStack(spacing: 6) {
          Image(systemName: "arrow.up.right")
          Text(card.callsign).fontWeight(.medium)
          Text(card.floor).foregroundStyle(.secondary)
        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).frame(height: 26).contentShape(Rectangle())
      }
      .buttonStyle(.plain).font(.caption).padding(.leading, 18)
      .help("Go to \(card.callsign) on \(card.floor)")
    case .fold:
      let open = unfolded.contains(card.id)
      Button {
        if open { unfolded.remove(card.id) } else { unfolded.insert(card.id) }
      } label: {
        Label(entry.label!, systemImage: open ? "chevron.down" : "chevron.right")
          .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24).contentShape(Rectangle())
      }
      .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).padding(.leading, 18)
    }
  }

  private func row(_ card: Worker) -> some View {
    WorkerRow(space: space, card: card, compact: false)
    .id(card.id)
    .contextMenu {
      ForEach(card.views) { panel in
        Button("Open \(panel.label)") { space.select(card); space.tab(panel.id) }
      }
      Divider()
      Button("Open in New Window") { openWindow(value: Pane(card.id, card.initialView)) }
      Divider()
      Button("Copy Callsign") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(card.callsign, forType: .string)
      }
      Button("Reveal in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: card.cwd) }
    }
  }
}

private struct CrewGuides: ViewModifier {
  let lines: [Bool]

  func body(content: Content) -> some View {
    let step: CGFloat = 17
    content
      .padding(.leading, step * CGFloat(lines.count))
      .overlay {
        if !lines.isEmpty {
          Canvas { context, size in
            var path = Path()
            for (i, continues) in lines.enumerated() {
              let x = 9.5 + step * CGFloat(i)
              let y = min(13.5, size.height / 2)
              if continues {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
              }
              if i == lines.count - 1 {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: y - 4))
                path.addQuadCurve(to: CGPoint(x: x + 4, y: y), control: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + 8, y: y))
              }
            }
            context.stroke(path, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
          }
          .allowsHitTesting(false)
        }
      }
  }
}

private struct WorkerRow: View {
  let space: Workspace
  let card: Worker
  let compact: Bool
  private var selected: Bool { space.left?.workerID == card.id }
  @State private var hover = false
  @Environment(\.colorScheme) private var scheme

  private var tint: Color {
    if selected { return .accentColor }
    if !compact && card.waiting { return card.lamp }
    return .primary
  }

  private var foreground: Color { Color(rgb: scheme == .dark ? 0xc2c3cb : 0x494b54) }

  static let inboxHeight: CGFloat = 36

  var body: some View {
    Button { space.select(card) } label: {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 5) {
          Lamp(card: card)
          Text(card.callsign).font(.system(size: 12, weight: .semibold)).layoutPriority(2)
          if compact { Text(card.floor).foregroundStyle(foreground) }
          Spacer(minLength: 0)
          Text(card.word).fontWeight(.medium).foregroundStyle(card.tint(scheme)).layoutPriority(1)
          Age(since: card.enteredAt).foregroundStyle(foreground)
        }
        .lineLimit(1).font(.system(size: 11))
        detail.font(.system(size: 11.5)).foregroundStyle(foreground)
          .lineLimit(1).padding(.leading, 13).padding(.trailing, card.shown.isEmpty ? 0 : 34)
      }
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: compact ? Self.inboxHeight : 39)
      .background {
        let shape = RoundedRectangle(cornerRadius: 7)
        if !compact && card.onDuty {
          shape.fill(Color(rgb: scheme == .dark ? 0x27272b : 0xffffff))
        }
        shape.fill(tint.opacity(selected ? 0.18 : !compact && card.waiting ? 0.10 : hover ? 0.06 : 0))
        if selected { shape.strokeBorder(Color.accentColor.opacity(0.78), lineWidth: 1) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help([card.callsign + " · " + card.status, card.title, card.gist?.text, card.worktree.isEmpty ? nil : card.worktree, card.cwd]
      .compactMap { $0 }.joined(separator: "\n"))
    .overlay(alignment: .bottomTrailing) {
      if let file = card.shown.first {
        Button { space.openLatest(card) } label: {
          HStack(spacing: 2) {
            Image(systemName: "paperclip")
            Text(String(card.shown.count)).monospacedDigit()
          }
          .font(.system(size: 10.5, weight: .medium)).foregroundStyle(foreground)
          .padding(.horizontal, 6).frame(height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.trailing, 2).padding(.bottom, compact ? 1 : 3)
        .accessibilityLabel("Open latest file from \(card.callsign)")
        .help("Open \(file.label)  ·  \(card.shown.count) shown")
      }
    }
    .onHover { hover = $0 }
    .padding(.vertical, compact ? 0 : 1)
  }

  @ViewBuilder private var detail: some View {
    if let gist = card.gist {
      switch gist.kind {
      case "asks", "runs":
        let tool = gist.text.prefix { !$0.isWhitespace }
        (Text(String(tool)).fontWeight(.semibold) + Text(String(gist.text.dropFirst(tool.count))))
          .foregroundStyle(.primary)
      case "answer": Text("↳ " + gist.text)
      case "prompt": Text("› " + gist.text)
      default: Text(gist.text)
      }
    } else {
      Text("No prompt yet").italic()
    }
  }
}

private struct Age: View {
  let since: Double

  var body: some View {
    let start = Date(timeIntervalSince1970: since / 1000)
    TimelineView(.periodic(from: .now, by: 15)) { tick in
      let seconds = max(0, Int(tick.date.timeIntervalSince(start)))
      Text(seconds < 60 ? "\(seconds)s" : seconds < 3600 ? "\(seconds / 60)m" :
        seconds < 86400 ? "\(seconds / 3600)h" : "\(seconds / 86400)d")
        .monospacedDigit()
    }
    .help(start.formatted())
  }
}
