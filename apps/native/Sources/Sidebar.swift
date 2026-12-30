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

// Native's colour roles: its own look, or the drawn theme's tokens in the role the page gives them.
extension ColorScheme {
  private var theme: ThemePalette { .shared }
  var sidebarBackdrop: Color { theme.color("wall", self) ?? Color(rgb: self == .dark ? 0x161618 : 0xe6e6eb) }
  var panel: Color { theme.color("panel", self) ?? Color(rgb: self == .dark ? 0x222225 : 0xffffff) }
  var muted: Color { theme.color("muted", self) ?? Color(rgb: self == .dark ? 0xb8b8bf : 0x48484f) }
  var accentWash: Color { theme.mix("accent", 0.16, over: "panel", self) ?? Color(rgb: self == .dark ? 0x1d3150 : 0xe3edfb) }
  var link: Color { theme.color("accent", self) ?? Color(rgb: self == .dark ? 0x8bbfff : 0x064ea6) }
  var danger: Color { theme.color("needsText", self) ?? Color(rgb: self == .dark ? 0xff817b : 0xb11710) }
  /** The lamp of what needs the user. */
  var needsLamp: Color { theme.color("needs", self) ?? Color(rgb: 0xff5a52) }
  var accent: Color { theme.color("accent", self) ?? Color(rgb: self == .dark ? 0x4c9bff : 0x0a62d0) }
  /** What marks the current choice in a control: the system's accent in native's own look. */
  var selection: Color { theme.color("accent", self) ?? .accentColor }
  /** Behind a pane's content. */
  var surface: Color { theme.color("panel", self) ?? Color(nsColor: .windowBackgroundColor) }
  /** Behind a terminal, and what is written there beside it. */
  var terminalSurface: Color { theme.color("enamel", self) ?? Color(nsColor: enamel) }
  var terminalNote: Color { theme.color("termFg", self)?.opacity(0.75) ?? Color(red: 0.68, green: 0.73, blue: 0.81) }
}

extension Color {
  var legibleInk: Color {
    let c = resolve(in: EnvironmentValues())
    let luminance = 0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue
    return luminance > 0.18 ? .black : .white
  }
}

private extension Worker {
  func tint(_ scheme: ColorScheme) -> Color {
    let dark = scheme == .dark
    if ["working", "needs", "ready", "broken"].contains(attention),
       let themed = ThemePalette.shared.color("\(attention)Text", scheme) { return themed }
    switch attention {
    case "working": return Color(rgb: dark ? 0xffb340 : 0x874b00)
    case "needs": return scheme.danger
    case "ready": return Color(rgb: dark ? 0x4cdb69 : 0x196632)
    case "broken": return Color(rgb: dark ? 0xff8a80 : 0x9b2a22)
    default: return .secondary
    }
  }

  func lamp(_ scheme: ColorScheme) -> Color {
    if ["working", "needs", "ready", "broken"].contains(attention),
       let themed = ThemePalette.shared.color(attention, scheme) { return themed }
    return switch attention {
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
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    Circle().fill(card.lamp(scheme)).frame(width: 8, height: 8)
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

/** Each item is one lazy row, even when every worker is on the same floor. The crew
 * projection already distinguishes a worker from a link to it and its fold control. */
private enum SidebarItem: Identifiable {
  case heading(Floor, count: Int)
  case crew(CrewRow)
  case match(String)

  var id: String {
    switch self {
    case .heading(let floor, _): "floor/" + floor.id
    case .crew(let row): row.id
    case .match(let id): "worker/" + id
    }
  }
}

/** Index the board once. Hovering a row or scrolling it on screen costs no scan of
 * the waiting list, and a row only sees the values it needs from each board update. */
@MainActor
struct SidebarCards {
  let space: Workspace
  let byID: [String: Worker]
  let waits: [String: Board.Wait]
  let quiet: Set<String>
  let selected: String?
  let adds: [String: Contributions]

  init(_ space: Workspace) {
    self.space = space
    let workers = (space.board?.floors ?? []).lazy.flatMap(\.cards)
    byID = Dictionary(uniqueKeysWithValues: workers.map { ($0.id, $0) })
    // A stranded worker can hold an unseen answer too: the first, what needs the user, is the card's.
    waits = Dictionary((space.board?.waiting ?? []).lazy.filter { $0.words == nil }.compactMap { wait in wait.worker.map { ($0, wait) } },
                       uniquingKeysWith: { first, _ in first })
    quiet = space.board?.quiet ?? []
    selected = space.left?.workerID
    adds = space.board?.adds ?? [:]
  }

  func row(_ card: Worker) -> some View {
    let wait = waits[card.id]
    return WorkerRow(space: space, card: card, compact: false, selected: selected == card.id,
                    wait: wait, muted: wait == nil && quiet.contains(card.id),
                    extras: adds[card.subject], select: RowSelect(card.id) { space.select(card) })
  }

  /** One row of Waiting on you: the worker's, or an ask's or a message's own words. */
  @ViewBuilder func waiting(_ wait: Board.Wait) -> some View {
    if let words = wait.words {
      WordsRow(space: space, wait: wait, words: words)
    } else if let card = wait.worker.flatMap({ byID[$0] }) {
      WorkerRow(space: space, card: card, compact: true, selected: selected == card.id,
                wait: wait, muted: false, extras: nil, select: RowSelect(card.id) { space.select(card) })
    }
  }

  /** A pinned worker's card is the floors' card: its lines, badges, returns, hires and actions, laid out
   * by the same `card.row` budgets. Only what the pin adds differs: its floor, its note and its ×. */
  func pinned(_ card: Worker, pin: SidebarPin, selected: Bool, open: @escaping () -> Void) -> some View {
    let wait = waits[card.id]
    return WorkerRow(space: space, card: card, compact: false, selected: selected,
                    wait: wait, muted: wait == nil && quiet.contains(card.id),
                    extras: adds[card.subject], select: RowSelect(pin.id, open), pin: pin)
  }
}

/** What a click on a card does. Equal by what it opens, so a card's identity is drawn again only when that changes. */
struct RowSelect: Equatable {
  let opens: String
  let run: () -> Void

  init(_ opens: String, _ run: @escaping () -> Void) {
    self.opens = opens
    self.run = run
  }

  static func == (a: RowSelect, b: RowSelect) -> Bool { a.opens == b.opens }
}

struct Sidebar: View {
  @Bindable var space: Workspace
  @State private var collapsed = Set<String>()
  @State private var unfolded = Set<String>()
  @FocusState private var typing: Bool
  @State private var selectingPin: String?
  @State private var pinsExpanded = true
  @State private var pinsReveal = 0
  @State private var height: CGFloat = 600

  @Environment(\.colorScheme) private var scheme
  private var board: Board? { space.board }
  private var query: String { space.query.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func matches(_ card: Worker, _ phrase: String, adds: [String: Contributions]) -> Bool {
    let labels = [card.callsign, card.title, card.floor, card.branch, card.runtime, card.status, card.gist?.text ?? ""]
    if labels.contains(where: { $0.localizedCaseInsensitiveContains(phrase) }) { return true }
    guard let extras = adds[card.subject] else { return false }
    return extras.badges.contains { $0.label.localizedCaseInsensitiveContains(phrase) }
      || extras.lines.contains { $0.text.localizedCaseInsensitiveContains(phrase) }
  }

  private func items(matching phrase: String) -> [SidebarItem] {
    guard let board else { return [] }
    var result: [SidebarItem] = []
    for floor in board.floors {
      if phrase.isEmpty {
        result.append(.heading(floor, count: floor.cards.lazy.filter(\.onDuty).count))
        if !collapsed.contains(floor.id) {
          for row in floor.rows where row.foldedBy.map(unfolded.contains) ?? true {
            result.append(.crew(row))
          }
        }
      } else {
        let matches = floor.cards.filter { self.matches($0, phrase, adds: board.adds) }
        if !matches.isEmpty {
          result.append(.heading(floor, count: matches.count))
          for card in matches { result.append(.match(card.id)) }
        }
      }
    }
    return result
  }

  var body: some View {
    let cards = SidebarCards(space)
    let phrase = query
    let items = items(matching: phrase)
    ScrollViewReader { proxy in
      VStack(spacing: 0) {
        search(phrase)
        if phrase.isEmpty {
          let waiting = board?.waiting ?? []
          if !waiting.isEmpty { tray(waiting, cards: cards) }
          // Fixed above the floors, as the page's sections are: the floors scroll on their own below.
          PinnedSection(space: space, cards: cards, expanded: $pinsExpanded, limit: pinsLimit(waiting.count),
                        reveal: pinsReveal) { selectingPin = $0 }
        } else {
          Text("Results").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 17).padding(.top, 12)
        }
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(items) { item in
              VStack(spacing: 0) {
                switch item {
                case .heading(let floor, let count):
                  FloorHeader(space: space, floor: floor, count: count, canFold: phrase.isEmpty,
                              folded: phrase.isEmpty && collapsed.contains(floor.id),
                              badge: cards.adds["floor:" + floor.id]?.badges.first) {
                    if collapsed.remove(floor.id) == nil { collapsed.insert(floor.id) }
                  }
                case .crew(let entry):
                  if let card = cards.byID[entry.worker] {
                    branch(entry, card, cards: cards).modifier(CrewGuides(lines: entry.guides))
                  }
                case .match(let id):
                  if let card = cards.byID[id] { cards.row(card) }
                }
              }
            }
            if board != nil, phrase.isEmpty ? !cards.byID.values.contains(where: \.onDuty) : items.isEmpty {
              Text(phrase.isEmpty ? "No workers on duty" : "No matching workers")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 20)
            }
          }.padding(.horizontal, 10).padding(.vertical, 6)
        }
        .onChange(of: cards.selected) { _, id in
          defer { selectingPin = nil }
          if let id, id != selectingPin, let selected = cards.byID[id] {
            collapsed.remove(selected.project)
            if let floor = board?.floors.first(where: { $0.id == selected.project }),
               let owner = floor.rows.first(where: { $0.worker == id && $0.kind == .worker })?.foldedBy {
              unfolded.insert(owner)
            }
            DispatchQueue.main.async { proxy.scrollTo("worker/" + id) }
          }
        }
        SidebarFooter(space: space)
      }
    }
    .background(scheme.sidebarBackdrop, ignoresSafeAreaEdges: [])
    .onChange(of: board?.pins.count ?? 0) { before, after in
      if after > before { showPins() }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
  }

  private var trayLimit: Int { min(6, max(3, Int(height / 140))) }
  private static let finishedHeight: CGFloat = 20

  /** Five full rows fit under the page's 12.5rem cap. In short windows give pins roughly a quarter
   * of the space left by open waits, keeping the floors reachable below both lists. */
  private func pinsLimit(_ waiting: Int) -> Int {
    let waits = space.inbox ? min(trayLimit, waiting) : 0
    let available = height - CGFloat(waits) * WorkerRow.inboxHeight
    return min(5, max(2, Int(available / 140)))
  }

  private func showPins() {
    pinsExpanded = true
    pinsReveal += 1
  }

  private func search(_ phrase: String) -> some View {
    HStack(spacing: 6) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search workers", text: $space.query)
          .textFieldStyle(.plain)
          .focused($typing)
          .onSubmit {
            guard let board else { return }
            let workers = board.floors.lazy.flatMap(\.cards)
            if let first = workers.first(where: { phrase.isEmpty || matches($0, phrase, adds: board.adds) }) {
              space.select(first)
            }
          }
          .onExitCommand { space.query = ""; space.search = false }
        if space.query.isEmpty {
          Text(space.keyLabels["palette"] ?? "").font(.caption).foregroundStyle(.secondary)
        } else {
          Button { space.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 9).frame(height: 30)
      .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
      .overlay { if typing { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 2) } }
      .onChange(of: typing) { _, focused in space.search = focused }
      .onChange(of: space.search, initial: true) { _, asked in typing = asked }
    }
    .padding(.horizontal, 12).padding(.top, 9)
  }

  /** What needs the user, counted, then under Finished the answers they haven't seen, as the Tower page's section. */
  private func tray(_ waiting: [Board.Wait], cards: SidebarCards) -> some View {
    let needs = waiting.filter(\.needs)
    let finished = waiting.filter { !$0.needs }
    return VStack(spacing: 0) {
      Button { space.inbox.toggle() } label: {
        HStack(spacing: 7) {
          Text("Waiting on you").fontWeight(.semibold)
          if let count = space.board?.needs, count > 0 {
            Text("\(count)").font(.system(size: 11, weight: .bold))
              .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 17)
              .foregroundStyle(Color(rgb: 0x111113))
              .background(scheme.needsLamp, in: Capsule())
          }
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
              ForEach(needs) { cards.waiting($0) }
              if !finished.isEmpty {
                Text("Finished").font(.system(size: 11)).foregroundStyle(scheme.muted)
                  .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8).frame(height: Self.finishedHeight)
                  .accessibilityAddTraits(.isHeader)
                ForEach(finished) { cards.waiting($0) }
              }
            }
          }
          .scrollIndicatorsFlash(trigger: waiting.count)
          .onChange(of: space.left?.workerID) { _, id in
            if let id, let wait = cards.waits[id] { proxy.scrollTo(wait.id) }
          }
        }
        .frame(height: WorkerRow.inboxHeight * rows + (finished.isEmpty ? 0 : Self.finishedHeight)).padding(.bottom, 4)
      }
    }
    .padding(.horizontal, 3)
    .background(scheme.panel, in: RoundedRectangle(cornerRadius: 9))
    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.065), lineWidth: 0.5) }
    .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.05), radius: 1.6, y: 1)
    .padding(.horizontal, 10).padding(.top, 8)
  }

  @ViewBuilder private func branch(_ entry: CrewRow, _ card: Worker, cards: SidebarCards) -> some View {
    switch entry.kind {
    case .worker:
      cards.row(card)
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
}

/** Keep hover local. Crossing a floor boundary while scrolling shouldn't invalidate
 * the crew list. The visible ellipsis and a right-click share the same menu. */
private struct FloorHeader: View {
  let space: Workspace
  let floor: Floor
  let count: Int
  let canFold, folded: Bool
  let badge: Contributions.Badge?
  let toggle: () -> Void
  @State private var hovered = false

  var body: some View {
    let color = Color(hex: floor.color) ?? Color.accentColor
    HStack(spacing: 0) {
      Button { if canFold { toggle() } } label: {
        HStack(spacing: 7) {
          Text(String(format: "%02d", floor.number)).font(.system(size: 11, weight: .bold, design: .rounded))
            .frame(minWidth: 23, minHeight: 19)
            .foregroundStyle(color.legibleInk)
            .background(color, in: RoundedRectangle(cornerRadius: 5))
          Text(floor.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          if canFold {
            Image(systemName: folded ? "chevron.right" : "chevron.down")
              .font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
          }
          Spacer(minLength: 4)
        }.padding(.leading, 4).frame(height: 27).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(floor.name)
      if let badge {
        ExtensionBadge(space: space, badge: badge).frame(maxWidth: 86, alignment: .trailing)
      }
      Text(String(count)).font(.callout).foregroundStyle(.secondary)
        .frame(minWidth: 27, minHeight: 27)
        .opacity(hovered && floor.spawn ? 0 : 1)
        .overlay {
          if floor.spawn {
            SymbolButton(name: "plus", title: "New worker on \(floor.name)", enabled: space.online) {
              space.newWorkerFloor = floor.id
              space.creating = true
            }.opacity(hovered ? 1 : 0)
          }
        }
      Menu { menu } label: {
        Image(systemName: "ellipsis")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(hovered ? Color.primary : Color.secondary)
          .frame(width: 27, height: 27).contentShape(Rectangle())
      }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
      .accessibilityLabel("Actions for \(floor.name)").help("Actions for \(floor.name)")
    }
    .contentShape(Rectangle())
    .background(.primary.opacity(hovered ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 7))
    .onHover { hovered = $0 }
    .contextMenu { menu }
    .padding(.top, 6)
  }

  private var menu: some View {
    FloorMenu(space: space, floor: floor, folded: folded, canFold: canFold) { toggle() }
  }
}

/** A click that brings the window forward still selects, as the card's buttons do: SwiftUI otherwise drops a tap
 * gesture's window-activating click, so a card's lines would miss while the window is in the background. */
private struct ActivatingClicks: ViewModifier {
  func body(content: Content) -> some View {
    if #available(macOS 15, *) { content.allowsWindowActivationEvents(true) } else { content }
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

/** A row's act in Waiting on you: dismissed, seen or acknowledged on every device. */
private struct WaitDismiss: View {
  let space: Workspace
  let wait: Board.Wait
  let about: String
  @State private var hover = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Button { space.dismiss(wait) } label: {
      Image(systemName: wait.needs ? "xmark" : "checkmark").font(.system(size: 10, weight: .semibold))
        .foregroundStyle(hover ? Color.primary : scheme.muted)
        .frame(width: 19, height: 19).background(.primary.opacity(hover ? 0.14 : 0.045), in: Circle())
        .frame(width: 28, height: WorkerRow.inboxHeight).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!space.online)
    .onHover { hover = $0 }
    .accessibilityLabel("\(wait.act.label): \(about)")
    .help(wait.act.tip)
  }
}

/** An extension's ask or a message pending for the user, as tall as a worker's row beside it. */
private struct WordsRow: View {
  let space: Workspace
  let wait: Board.Wait
  let words: Board.Wait.Words
  @State private var hover = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Button { space.go(worker: wait.worker, hash: wait.hash) } label: {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Circle().fill(scheme.needsLamp).frame(width: 8, height: 8).accessibilityHidden(true)
          Text(words.title).font(.system(size: 12.5, weight: .semibold))
          Spacer(minLength: 0)
          Age(since: wait.since).foregroundStyle(scheme.muted)
        }.font(.system(size: 11))
        Text(words.detail).font(.system(size: 11.5)).foregroundStyle(scheme.muted).padding(.leading, 14)
      }
      .lineLimit(1).padding(.leading, 8).padding(.trailing, 33)
      .frame(maxWidth: .infinity, alignment: .leading).frame(height: WorkerRow.inboxHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).allowsHitTesting(wait.opens)
    .help(words.title + "\n" + words.detail)
    .background(.primary.opacity(hover ? (scheme == .dark ? 0.052 : 0.035) : 0), in: RoundedRectangle(cornerRadius: 6))
    .overlay(alignment: .trailing) { WaitDismiss(space: space, wait: wait, about: words.title) }
    .onHover { hover = $0 }
  }
}

struct WorkerRow: View {
  let space: Workspace
  let card: Worker
  let compact: Bool
  let selected: Bool
  let wait: Board.Wait?
  let muted: Bool
  let extras: Contributions?
  let select: RowSelect
  /** The pin this card stands for in Pinned, which names its floor and ends the card with the pin's note and ×. */
  var pin: SidebarPin? = nil
  @State private var hover = false
  @FocusState private var focus: WorkerFocus?
  @Environment(\.colorScheme) private var scheme

  private var tinted: Bool { wait != nil && !muted }
  private var raised: Bool { !compact && card.onDuty }
  private var inset: CGFloat { compact ? 25 : 22 }
  static let inboxHeight: CGFloat = 38

  /** Resume and Let go follow the card highlight in every window. Keyboard focus also keeps them visible.
   * The selected worker's header has its actions. */
  private var floating: Worker.Action? {
    guard !compact, !selected, hover || focus != nil else { return nil }
    return card.resumeAction
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      identity
      if let extras {
        let chips = extras.rowChips
        if !chips.isEmpty || !extras.lines.isEmpty {
          RowContributions(space: space, extras: extras, chips: chips)
            .padding(.leading, 22).padding(.trailing, 9).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      if !compact, !card.agents.isEmpty {
        Button(action: select.run) {
          VStack(alignment: .leading, spacing: 5) {
            ForEach(card.agents.indices, id: \.self) { index in
              HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 10))
                Text(card.agents[index]).lineLimit(1).help(card.agents[index])
              }
            }
          }
          .font(.system(size: 11)).foregroundStyle(scheme.muted)
          .padding(.leading, 22).padding(.trailing, 9).padding(.bottom, 7)
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      if let pin { PinStrip(space: space, pin: pin, select: select) }
    }
    .background { face }
    .contentShape(Rectangle())
    // Any click on the card selects it: its lines, badges without a link, the pin's note and the room between them.
    // A control inside the card (a button, a linked badge, a menu) takes its own click first.
    .onTapGesture(perform: select.run)
    .modifier(ActivatingClicks())
    .contextMenu { WorkerMenu(space: space, card: card) }
    .onHover { hover = $0 }
    .padding(.vertical, compact ? 0 : 2)
  }

  private var identity: some View {
    // In Pinned the strip below says the card is pinned, so the mark beside the callsign gives way to the floor.
    let mark = pin == nil ? extras?.pinBadge : nil
    let float = floating
    return WorkerIdentity(space: space, card: card, compact: compact, muted: muted,
                          selected: selected, covered: float != nil, scheme: scheme, inset: inset, pin: mark,
                          floor: compact || pin != nil, select: select)
      .equatable()
      .focused($focus, equals: .card)
      .modifier(WorkerAccessibilityActions(space: space, card: card))
      .overlay(alignment: .bottomTrailing) { fileButton.padding(.trailing, inset) }
      .overlay(alignment: .topTrailing) {
        if let float {
          WorkerFloat(space: space, card: card, resume: float, keep: callsignRoom(marked: mark != nil), focus: $focus)
            .padding(.top, 2).padding(.trailing, 3)
        }
      }
      .overlay(alignment: compact ? .trailing : .topTrailing) {
        if compact, let wait {
          WaitDismiss(space: space, wait: wait, about: card.callsign)
        } else if !compact {
          WorkerMenuButton(space: space, card: card, hover: hover || float != nil)
            .focused($focus, equals: .menu)
            .padding(.top, 3).padding(.trailing, 1)
        }
      }
  }

  /** The leading padding, lamp, callsign and pin mark the float leaves in view, with a gap before it. */
  private func callsignRoom(marked: Bool) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    let callsign = (card.callsign as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    return 8 + 8 + 6 + callsign + (marked ? 16 : 0) + 8
  }

  private var face: some View {
    let shape = RoundedRectangle(cornerRadius: compact ? 6 : 8)
    let dark = scheme == .dark
    let border = selected ? scheme.accent.opacity(0.62) : Color.primary.opacity(raised ? (hover ? 0.13 : 0.075) : 0)
    return ZStack {
      if raised { shape.fill(.black.opacity(dark ? 0.32 : 0.07)).offset(y: 1) }
      shape.fill(selected ? scheme.accentWash : raised ? scheme.panel : .clear)
      if raised && tinted && !selected { shape.fill(card.lamp(scheme).opacity(dark ? 0.1 : 0.12)) }
      if hover { shape.fill(Color.primary.opacity(dark ? 0.052 : 0.035)) }
      shape.strokeBorder(border, lineWidth: selected ? 1 : 0.5)
    }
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
}

/** The button’s text, tooltip and timeline stay put as the pointer crosses each row. */
private struct WorkerIdentity: View, Equatable {
  let space: Workspace
  let card: Worker
  let compact, muted, selected: Bool
  /** The float lies over the status word and age, so they give way under it. */
  let covered: Bool
  let scheme: ColorScheme
  let inset: CGFloat
  let pin: Contributions.Badge?
  /** Waiting on You and Pinned mix floors, so their cards name the worker's. */
  let floor: Bool
  let select: RowSelect

  var body: some View {
    Button(action: select.run) {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Lamp(card: card).saturation(muted ? 0 : 1).opacity(muted ? 0.65 : 1)
          Text(card.callsign).font(.system(size: 12.5, weight: .semibold)).layoutPriority(2)
          if pin != nil {
            Image(systemName: "pin.fill").font(.system(size: 10, weight: .semibold))
              .foregroundStyle(scheme.link).accessibilityLabel("Pinned to sidebar")
          }
          if floor { Text(card.floor).foregroundStyle(scheme.muted) }
          Spacer(minLength: 0)
          Text(card.word).fontWeight(.medium)
            .foregroundStyle(muted ? scheme.muted : card.tint(scheme)).layoutPriority(1)
            .opacity(covered ? 0 : 1)
          Age(since: card.enteredAt).foregroundStyle(scheme.muted).opacity(covered ? 0 : 1)
        }
        .lineLimit(1).font(.system(size: 11))
        detail.font(.system(size: 11.5)).foregroundStyle(scheme.muted)
          .lineLimit(1).padding(.leading, 14).padding(.trailing, card.shown.isEmpty ? 0 : 31)
      }
      .padding(.horizontal, 8).padding(.trailing, inset)
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: compact ? WorkerRow.inboxHeight : 40)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .help([card.callsign + " · " + card.status, pin?.hint, card.title, card.gist?.text, card.worktree.isEmpty ? nil : card.worktree, card.cwd]
      .compactMap { $0 }.joined(separator: "\n"))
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

struct Age: View {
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
