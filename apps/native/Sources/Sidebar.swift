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

private extension ColorScheme {
  var panel: Color { Color(rgb: self == .dark ? 0x222225 : 0xffffff) }
  var muted: Color { Color(rgb: self == .dark ? 0xb8b8bf : 0x48484f) }
  var accentWash: Color { Color(rgb: self == .dark ? 0x1d3150 : 0xe3edfb) }
  var link: Color { Color(rgb: self == .dark ? 0x8bbfff : 0x064ea6) }
  var accent: Color { Color(rgb: self == .dark ? 0x4c9bff : 0x0a62d0) }
}

private extension Color {
  var legibleInk: Color {
    let c = resolve(in: EnvironmentValues())
    let luminance = 0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue
    return luminance > 0.18 ? .black : .white
  }
}

private extension Worker {
  func tint(_ scheme: ColorScheme) -> Color {
    let dark = scheme == .dark
    switch attention {
    case "working": return Color(rgb: dark ? 0xffb340 : 0x874b00)
    case "needs": return Color(rgb: dark ? 0xff817b : 0xb11710)
    case "ready": return Color(rgb: dark ? 0x4cdb69 : 0x196632)
    case "broken": return Color(rgb: dark ? 0xff8a80 : 0x9b2a22)
    default: return .secondary
    }
  }

  var lamp: Color {
    switch attention {
    case "working": Color(rgb: 0xffa926)
    case "needs": Color(rgb: 0xff5a52)
    case "ready": Color(rgb: 0x32d74b)
    case "broken": Color(rgb: 0xd36358)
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
  @State private var hoverFloor: String?
  @State private var trayLimit = 4

  @Environment(\.colorScheme) private var scheme
  private var board: Board? { space.board }
  private var query: String { space.query.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func matches(_ card: Worker) -> Bool {
    let phrase = query
    if phrase.isEmpty { return true }
    let extras = board?.adds[card.subject]
    let labels = [card.callsign, card.title, card.floor, card.branch, card.runtime, card.status, card.gist?.text ?? ""]
    return (labels + (extras?.badges.map(\.label) ?? []) + (extras?.lines.map(\.text) ?? []))
      .contains { $0.localizedCaseInsensitiveContains(phrase) }
  }

  var body: some View {
    let workers = board?.workers ?? []
    let index = Dictionary(uniqueKeysWithValues: workers.map { ($0.id, $0) })
    let waiting = space.inboxWorkers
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
    .background(Color(rgb: scheme == .dark ? 0x161618 : 0xe6e6eb), ignoresSafeAreaEdges: [])
    .onGeometryChange(for: Int.self) { size in
      min(6, max(3, Int(size.size.height / 140)))
    } action: { trayLimit = $0 }
  }

  private func tray(_ waiting: [Worker]) -> some View {
    VStack(spacing: 0) {
      Button { space.inbox.toggle() } label: {
        HStack(spacing: 7) {
          Text("Waiting on you").fontWeight(.semibold)
          Text("\(waiting.count)").font(.system(size: 11, weight: .bold))
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 17)
            .foregroundStyle(Color(rgb: 0x111113))
            .background((waiting.first { $0.attention == "needs" } ?? waiting.first)?.lamp ?? .clear, in: Capsule())
          if space.inbox, waiting.count > trayLimit {
            Image(systemName: "arrow.up.arrow.down").font(.caption2).foregroundStyle(.secondary)
              .help("Scroll to see all \(waiting.count) waits")
          }
          Spacer()
          Image(systemName: space.inbox ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        }.padding(.horizontal, 10).frame(height: 29).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if space.inbox {
        let rows = CGFloat(min(trayLimit, waiting.count))
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(waiting) { card in
                WorkerRow(space: space, card: card, compact: true).id(card.id)
              }
            }.scrollTargetLayout()
          }
          .scrollTargetBehavior(.viewAligned)
          .scrollIndicatorsFlash(trigger: waiting.count)
          .onChange(of: space.left?.workerID) { _, id in
            if let id, waiting.contains(where: { $0.id == id }) { proxy.scrollTo(id) }
          }
        }
        .frame(height: WorkerRow.inboxHeight * rows).padding(.bottom, 4)
      }
    }
    .padding(.horizontal, 3)
    .background(scheme.panel, in: RoundedRectangle(cornerRadius: 9))
    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.065), lineWidth: 0.5) }
    .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.05), radius: 1.6, y: 1)
    .padding(.horizontal, 10).padding(.top, 8)
  }

  private func section(_ floor: Floor, _ cards: [Worker], _ index: [String: Worker]) -> some View {
    let folded = collapsed.contains(floor.id) && query.isEmpty
    let color = Color(hex: floor.color) ?? Color.accentColor
    let badge = board?.adds["floor:" + floor.id]?.badges.first
    return VStack(spacing: 0) {
      Button {
        if folded { collapsed.remove(floor.id) } else { collapsed.insert(floor.id) }
      } label: {
        HStack(spacing: 7) {
          Text(String(format: "%02d", floor.number)).font(.system(size: 11, weight: .bold, design: .rounded))
            .frame(minWidth: 23, minHeight: 19)
            .foregroundStyle(color.legibleInk)
            .background(color, in: RoundedRectangle(cornerRadius: 5))
          Text(floor.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
          Spacer(minLength: badge == nil ? 6 : 102)
          Text(String(query.isEmpty ? cards.filter(\.onDuty).count : cards.count)).font(.callout).foregroundStyle(.secondary)
            .opacity(hoverFloor == floor.id && floor.spawn ? 0 : 1)
        }.padding(.leading, 4).padding(.trailing, 9).frame(height: 27).contentShape(Rectangle())
      }.buttonStyle(.plain)
      .background(.primary.opacity(hoverFloor == floor.id ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 7))
      .overlay(alignment: .trailing) {
        if let badge {
          ExtensionBadge(space: space, badge: badge).frame(maxWidth: 95, alignment: .trailing).padding(.trailing, 34)
        }
        if floor.spawn {
          SymbolButton(name: "plus", title: "New worker on \(floor.name)", enabled: space.online) {
            space.newWorkerFloor = floor.id
            space.creating = true
          }.opacity(hoverFloor == floor.id ? 1 : 0)
        }
      }
      .onHover { over in
        if over { hoverFloor = floor.id } else if hoverFloor == floor.id { hoverFloor = nil }
      }
      .contextMenu {
        if floor.spawn {
          Button("New Worker on \(floor.name)…") {
            space.newWorkerFloor = floor.id
            space.creating = true
          }.disabled(!space.online)
          Divider()
        }
        Button(folded ? "Expand Floor" : "Collapse Floor") {
          if folded { collapsed.remove(floor.id) } else { collapsed.insert(floor.id) }
        }.disabled(!query.isEmpty)
        ExtensionMenu(space: space, key: "floor:" + floor.id, title: floor.name)
      }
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
      .contextMenu { WorkerMenu(space: space, card: card) }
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
    WorkerRow(space: space, card: card, compact: false).id(card.id)
  }
}

private struct CrewGuides: ViewModifier {
  let lines: [Bool]

  func body(content: Content) -> some View {
    let step: CGFloat = 18
    content
      .padding(.leading, step * CGFloat(lines.count))
      .overlay {
        if !lines.isEmpty {
          Canvas { context, size in
            var path = Path()
            for (i, continues) in lines.enumerated() {
              let x = 11.5 + step * CGFloat(i)
              let y = min(14.5, size.height / 2)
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

  @State private var dismissHover = false
  private var wait: Board.Wait? { space.board?.waiting.first { $0.id == card.id } }
  private var muted: Bool { wait.map { space.store?.dismissed?.contains($0.key) == true } ?? false }
  private var tinted: Bool { wait != nil && !muted }
  private var raised: Bool { !compact && card.onDuty }
  private var inset: CGFloat { compact ? 25 : 22 }
  static let inboxHeight: CGFloat = 38

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      identity
      if !compact, let extras = space.board?.adds[card.subject], !extras.lines.isEmpty || !extras.badges.isEmpty {
        RowContributions(space: space, extras: extras)
          .padding(.leading, 22).padding(.trailing, 9).padding(.bottom, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background { Color.clear.contentShape(Rectangle()).onTapGesture { space.select(card) } }
      }
    }
    .background { face }
    .contentShape(Rectangle())
    .contextMenu { WorkerMenu(space: space, card: card) }
    .onHover { hover = $0 }
    .padding(.vertical, compact ? 0 : 2)
  }

  private var identity: some View {
    Button { space.select(card) } label: {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Lamp(card: card).saturation(muted ? 0 : 1).opacity(muted ? 0.65 : 1)
          Text(card.callsign).font(.system(size: 12.5, weight: .semibold)).layoutPriority(2)
          if compact { Text(card.floor).foregroundStyle(scheme.muted) }
          Spacer(minLength: 0)
          Text(card.word).fontWeight(.medium)
            .foregroundStyle(muted ? scheme.muted : card.tint(scheme)).layoutPriority(1)
          Age(since: card.enteredAt).foregroundStyle(scheme.muted)
        }
        .lineLimit(1).font(.system(size: 11))
        detail.font(.system(size: 11.5)).foregroundStyle(scheme.muted)
          .lineLimit(1).padding(.leading, 14).padding(.trailing, card.shown.isEmpty ? 0 : 31)
      }
      .padding(.horizontal, 8).padding(.trailing, inset)
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: compact ? Self.inboxHeight : 40)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .help([card.callsign + " · " + card.status, card.title, card.gist?.text, card.worktree.isEmpty ? nil : card.worktree, card.cwd]
      .compactMap { $0 }.joined(separator: "\n"))
    .overlay(alignment: .bottomTrailing) { fileButton.padding(.trailing, inset) }
    .overlay(alignment: .trailing) {
      if compact, let wait {
        dismiss(wait)
      } else if !compact {
        Menu { WorkerMenu(space: space, card: card) } label: {
          Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold))
            .foregroundStyle(hover ? Color.primary : scheme.muted)
            .frame(width: 21, height: 21).background(.primary.opacity(hover ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 6))
            .frame(width: 27, height: 36).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .padding(.trailing, 1)
        .help("Actions for \(card.callsign)").accessibilityLabel("Actions for \(card.callsign)")
      }
    }
  }

  private var face: some View {
    let shape = RoundedRectangle(cornerRadius: compact ? 6 : 8)
    let dark = scheme == .dark
    let shadow: Double = dark ? 0.38 : 0.07
    let border = selected ? scheme.accent.opacity(0.62) : Color.primary.opacity(raised ? (hover ? 0.13 : 0.075) : 0)
    return ZStack {
      shape.fill(selected ? scheme.accentWash : raised ? scheme.panel : .clear)
        .shadow(color: .black.opacity(raised ? shadow : 0), radius: hover ? 4 : 1.4, y: hover ? 2 : 1)
      if raised && tinted && !selected { shape.fill(card.lamp.opacity(dark ? 0.1 : 0.12)) }
      if hover { shape.fill(Color.primary.opacity(dark ? 0.052 : 0.035)) }
      shape.strokeBorder(border, lineWidth: selected ? 1 : 0.5)
    }
  }

  private func dismiss(_ wait: Board.Wait) -> some View {
    Button { space.setWait(wait, dismissed: true) } label: {
      Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
        .foregroundStyle(dismissHover ? Color.primary : scheme.muted)
        .frame(width: 19, height: 19).background(.primary.opacity(dismissHover ? 0.14 : 0.045), in: Circle())
        .frame(width: 28, height: Self.inboxHeight).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(space.store?.dismissed == nil)
    .onHover { dismissHover = $0 }
    .accessibilityLabel("Dismiss this wait for \(card.callsign)")
    .help("Dismiss this wait. \(card.callsign) stays on duty and its next wait will appear.")
  }

  @ViewBuilder private var fileButton: some View {
    if let file = card.shown.first {
      Button { space.openLatest(card) } label: {
        HStack(spacing: 2) {
          Image(systemName: "paperclip")
          Text(String(card.shown.count)).monospacedDigit()
        }
        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(hover ? scheme.link : scheme.muted)
        .padding(.horizontal, 6).frame(height: 18).contentShape(Rectangle())
      }
      .buttonStyle(.plain).padding(.trailing, 2).padding(.bottom, 2)
      .accessibilityLabel("Open latest file from \(card.callsign)")
      .help("Open \(file.label)  ·  \(card.shown.count) shown")
    }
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
