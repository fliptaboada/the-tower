import SwiftUI

extension Color {
  init(floor: Floor) {
    guard let hex = floor.color?.dropFirst(), let number = UInt64(hex, radix: 16) else {
      self = .accentColor
      return
    }
    self.init(red: Double((number >> 16) & 255) / 255, green: Double((number >> 8) & 255) / 255, blue: Double(number & 255) / 255)
  }
}

struct Lamp: View {
  let card: Worker
  private var color: Color {
    switch card.attention {
    case "working": .blue
    case "needs": .red
    case "ready": .green
    case "broken": .orange
    default: .secondary
    }
  }

  var body: some View {
    Circle().fill(color)
      .overlay { if card.attention == "working" { Circle().stroke(color.opacity(0.35), lineWidth: 3) } }
      .frame(width: 7, height: 7)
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

struct Sidebar: View {
  @Bindable var space: Workspace
  @State private var collapsed = Set<String>()
  @State private var unfolded = Set<String>()
  @FocusState private var typing: Bool
  @Environment(\.openWindow) private var openWindow

  private var board: Board? { space.board }

  private func matches(_ card: Worker) -> Bool {
    let phrase = space.query.trimmingCharacters(in: .whitespacesAndNewlines)
    return phrase.isEmpty || [card.callsign, card.title, card.floor, card.branch, card.runtime, card.status]
      .contains(where: { $0.localizedCaseInsensitiveContains(phrase) })
  }

  private var results: [Worker] {
    guard let board else { return [] }
    return (space.inbox ? board.waiting.compactMap(board.worker) : board.workers).filter(matches)
  }

  var body: some View {
    let index = Dictionary(uniqueKeysWithValues: (board?.workers ?? []).map { ($0.id, $0) })
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Spacer()
        SymbolButton(name: "sidebar.left", title: "Hide sidebar") { space.sidebar = false }
        SymbolButton(name: "square.and.pencil", title: "New worker", enabled: space.online) { space.creating = true }
      }.padding(.horizontal, 12).frame(height: 54)
      VStack(spacing: 6) {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass")
          TextField("Search workers", text: $space.query)
            .textFieldStyle(.plain)
            .focused($typing)
            .onSubmit {
              if let first = results.first { space.select(first) }
            }
            .onExitCommand { space.query = ""; space.search = false }
          if space.query.isEmpty {
            Text("⌘K").font(.caption)
          } else {
            Button { space.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
          }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        .overlay { if typing { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 2) } }
        .onChange(of: typing) { _, focused in space.search = focused }
        .onChange(of: space.search, initial: true) { _, asked in typing = asked }

        Button {
          space.inbox.toggle()
        } label: {
          HStack(spacing: 9) {
            Image(systemName: "tray").foregroundStyle(.tint).frame(width: 17)
            Text("Waiting on you").fontWeight(.medium)
            Spacer()
            Text("\(board?.waiting.count ?? 0)").font(.caption.weight(.semibold))
              .foregroundStyle(.white).padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18)
              .background(.blue, in: Capsule())
          }
          .padding(.horizontal, 8).frame(height: 30)
          .background(.blue.opacity(space.inbox ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 7))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Show only workers waiting on you")
        RendererMenu(space: space) {
          HStack(spacing: 9) {
            Image(systemName: "square.3.layers.3d").foregroundStyle(.tint).frame(width: 17)
            Text("Renderers").fontWeight(.medium)
            Spacer()
            Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
          }.padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
        }
      }.padding(.horizontal, 12)
      HStack {
        Text(space.inbox ? "Waiting" : space.query.isEmpty ? "Floors" : "Results")
        Spacer()
        if space.inbox { Button("Show all") { space.inbox = false }.buttonStyle(.link) }
      }
      .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      .padding(.horizontal, 19).padding(.top, 17).padding(.bottom, 5)
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 2) {
            if space.inbox {
              ForEach(results) { card in row(card) }
            } else {
              ForEach(board?.floors ?? []) { floor in
                let cards = floor.cards.filter(matches)
                if !cards.isEmpty || space.query.isEmpty { section(floor, cards, index) }
              }
            }
            if board != nil, results.isEmpty || (!space.inbox && space.query.isEmpty && !results.contains(where: \.onDuty)) {
              Text(space.inbox ? "Nothing waiting" : space.query.isEmpty ? "No workers on duty" : "No matching workers")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 20)
            }
          }.padding(.horizontal, 9).padding(.bottom, 12)
        }
        .onChange(of: space.pane?.workerID) { _, id in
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
      Divider()
      HStack(spacing: 8) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
        VStack(alignment: .leading, spacing: 2) {
          Text("Tower").fontWeight(.semibold)
          Text(space.online ? "\(board?.workers.filter(\.onDuty).count ?? 0) on duty" : "Connecting…")
            .foregroundStyle(.secondary).font(.caption)
        }
        Spacer()
        if let tower = space.tower {
          SymbolButton(name: "safari", title: "Open Tower in the default browser") { NSWorkspace.shared.open(tower.home) }
        }
      }.padding(.horizontal, 14).frame(height: 53)
    }
    .frame(width: 238)
    .background(.regularMaterial)
  }

  private func section(_ floor: Floor, _ cards: [Worker], _ index: [String: Worker]) -> some View {
    let folded = collapsed.contains(floor.id) && space.query.isEmpty
    return VStack(spacing: 1) {
      Button {
        if folded { collapsed.remove(floor.id) } else { collapsed.insert(floor.id) }
      } label: {
        HStack(spacing: 7) {
          Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary).frame(width: 10)
          Image(systemName: "folder").foregroundStyle(Color(floor: floor))
          Text(floor.name).fontWeight(.medium).lineLimit(1)
          Spacer()
          Text(String(space.query.isEmpty ? cards.filter(\.onDuty).count : cards.count)).font(.caption).foregroundStyle(.secondary)
        }.padding(.leading, 6).padding(.trailing, 11).frame(height: 28).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if !folded {
        if space.query.isEmpty {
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
    WorkerRow(card: card, selected: space.pane?.workerID == card.id) {
      if NSEvent.modifierFlags.contains(.option), space.left != nil {
        space.show(Pane(card.id, card.initialView), in: .right)
      } else {
        space.select(card)
      }
    }
    .id(card.id)
    .contextMenu {
      Button("Open Terminal") { space.show(Pane(card.id, terminal), in: space.side) }
      ForEach(card.panels) { panel in
        Button("Open \(panel.label)") { space.show(Pane(card.id, panel.id), in: space.side) }
      }
      Divider()
      Button("Open Beside") { space.show(Pane(card.id, card.initialView), in: .right) }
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
    let step: CGFloat = 15
    content
      .padding(.leading, step * CGFloat(lines.count))
      .overlay {
        if !lines.isEmpty {
          Canvas { context, size in
            var path = Path()
            for (i, continues) in lines.enumerated() {
              let x = 22.5 + step * CGFloat(i)
              let y = min(16.5, size.height / 2)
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
  let card: Worker
  let selected: Bool
  let action: () -> Void
  @State private var hover = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Button(action: action) {
      HStack(alignment: .firstTextBaseline, spacing: 9) {
        Lamp(card: card).offset(y: -1)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 3) {
            Text(card.callsign).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 30)) { context in
              let mins = max(0, Int((context.date.timeIntervalSince1970 - card.enteredAt / 1000) / 60))
              Text(mins == 0 ? "now" : mins < 60 ? "\(mins)m" : mins < 1440 ? "\(mins / 60)h" : "\(mins / 1440)d")
                .font(.system(size: 10)).foregroundStyle(.secondary)
            }
          }
          Text(card.title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      .padding(.leading, 19).padding(.trailing, 10).frame(height: 45)
      .background(selected ? Color.accentColor.opacity(scheme == .dark ? 0.36 : 0.17) : .primary.opacity(hover ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 9))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).onHover { hover = $0 }
    .help("\(card.callsign) · \(card.status)\n\(card.title)\n\(card.cwd)")
  }
}
