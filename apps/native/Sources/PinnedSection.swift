import SwiftUI

private extension SidebarPin {
  var unpinVerb: String { target == nil ? "pins/unpin" : "pins/unpin-shown" }
  var missing: Bool { target != nil && subject == nil }
}

extension Workspace {
  /** Pins also include archived workers, whose actions and showings are no longer on the board. */
  func openPin(_ pin: SidebarPin) {
    guard let latest = board?.pins.first(where: { $0.id == pin.id }), !latest.missing else { return }
    if let card = board?.worker(latest.worker) {
      select(card)
      if let subject = latest.subject { tab(subject) }
    } else if let page = latest.page {
      openPage(page)
    }
  }

  func unpin(_ pin: SidebarPin) {
    guard canRunExtension, let tower, board?.pins.contains(pin) == true else { return }
    runningExtension = true
    Task {
      defer { runningExtension = false }
      do {
        var fields = ["session": pin.session]
        fields["target"] = pin.target
        try await tower.post(pin.unpinVerb, fields)
      } catch { issue = error.localizedDescription }
    }
  }
}

private extension Workspace {
  /** A worker's pin is current while its worker shows no document; a document's while it is on screen. */
  func shows(_ pin: SidebarPin, card: Worker?) -> Bool {
    guard let pane, pane.workerID == pin.worker else { return false }
    return pin.target == nil ? card?.showing(pane.view) == nil : pane.view == pin.subject
  }
}

/**
 * One list in pin order, fixed above the floors as the page's section is. A shown document stands on its own even if
 * its worker isn't pinned. Past `limit` the rows scroll on their own, so many pins leave the floors their room.
 */
struct PinnedSection: View {
  let space: Workspace
  let cards: SidebarCards
  @Binding var expanded: Bool
  let limit: Int
  /** Changes when a new pin asks to see the top of the list. */
  let reveal: Int
  let willSelect: (String) -> Void
  /** A worker's card is as tall as its lines make it, so the list measures what it shows. */
  @State private var heights: [String: CGFloat] = [:]
  private static let rowHeight: CGFloat = 36
  /** A worker's card with no lines and its pin strip. */
  private static let cardHeight: CGFloat = 62
  private var workers: [String: Worker] { cards.byID }

  var body: some View {
    if let pins = space.board?.pins, !pins.isEmpty {
      VStack(spacing: 2) {
        Button { expanded.toggle() } label: {
          HStack(spacing: 6) {
            Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(.secondary)
            Text("Pinned").fontWeight(.semibold)
            Text(String(pins.count)).font(.caption.weight(.semibold)).monospacedDigit()
              .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 17)
              .background(.primary.opacity(0.09), in: Capsule())
            Spacer()
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
          }
          .padding(.horizontal, 9).frame(height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(expanded ? "Collapse Pinned" : "Expand Pinned")
        .accessibilityLabel("Pinned").accessibilityValue("\(pins.count) \(pins.count == 1 ? "item" : "items"), \(expanded ? "expanded" : "collapsed")")
        if expanded { rows(pins) }
      }
      .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, expanded ? 6 : 2)
      // The floors scroll under this line, as under the page's sections.
      Rectangle().fill(.primary.opacity(0.13)).frame(height: 1).padding(.horizontal, 12)
    }
  }

  /** As many whole pins, as tall as they are drawn, as fit in `limit` of the room a worker's card takes with its pin
   * strip, and never less than the first: a card is not cut short until the list is scrolled. */
  private func shown(_ pins: [SidebarPin]) -> CGFloat {
    let room = CGFloat(limit) * Self.cardHeight
    var total: CGFloat = 0
    for pin in pins {
      let height = heights[pin.id] ?? Self.rowHeight
      if total > 0, total + height > room { break }
      total += height
    }
    return total
  }

  @ViewBuilder private func row(_ pin: SidebarPin, selected: Bool) -> some View {
    if pin.target == nil, let card = workers[pin.worker] {
      cards.pinned(card, pin: pin, selected: selected) {
        if space.left?.workerID != card.id { willSelect(card.id) }
        space.openPin(pin)
      }
    } else {
      PinnedRow(space: space, pin: pin, card: workers[pin.worker], selected: selected, willSelect: willSelect)
        .frame(height: Self.rowHeight)
    }
  }

  private func rows(_ pins: [SidebarPin]) -> some View {
    let current = pins.first { space.shows($0, card: workers[$0.worker]) }?.id
    return ScrollViewReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          ForEach(pins) { pin in
            row(pin, selected: pin.id == current)
              .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[pin.id] = $0 }
          }
        }
      }
      .frame(height: shown(pins))
      .scrollBounceBehavior(.basedOnSize)
      .scrollIndicatorsFlash(trigger: pins.count)
      // Returning from search or reopening the section starts at the first pin. Only a new selection
      // should scroll it back down to a worker or document.
      .onChange(of: current) { _, id in
        if let id, pins.count > limit { proxy.scrollTo(id) }
      }
      .onChange(of: reveal) { _, _ in
        if let first = pins.first { proxy.scrollTo(first.id, anchor: .top) }
      }
    }
  }
}

/** A pin with no card on the board to draw (a worker sent home and archived), and a shown document. */
private struct PinnedRow: View {
  let space: Workspace
  let pin: SidebarPin
  let card: Worker?
  let selected: Bool
  let willSelect: (String) -> Void
  @State private var hover = false
  @Environment(\.openWindow) private var openWindow

  private var item: Showing? { card?.showing(pin.subject) }

  private var unpinOffered: Bool {
    guard let key = pin.target == nil ? card?.subject : item?.id else { return false }
    return space.board?.adds[key]?.actions.contains { $0.verb == pin.unpinVerb } == true
  }

  private var detail: String? {
    if pin.target != nil { return [pin.callsign, pin.note].compactMap { $0 }.joined(separator: " · ") }
    return pin.note ?? card?.title
  }

  private var hint: String {
    if pin.missing { return "This document is no longer available.\n" + pin.title }
    return [pin.title + " · " + pin.floor, detail, pin.target].compactMap { $0 }.joined(separator: "\n")
  }

  private func open() {
    if let card, space.left?.workerID != card.id { willSelect(card.id) }
    space.openPin(pin)
  }

  var body: some View {
    HStack(spacing: 0) {
      Button(action: open) {
        HStack(spacing: 6) {
          Image(systemName: item?.symbol ?? (pin.target == nil ? "archivebox" : "doc")).foregroundStyle(.secondary)
            .frame(width: 14)
          VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
              Text(pin.title).font(.system(size: 12, weight: .semibold)).truncationMode(.middle).layoutPriority(1)
              Text(pin.floor).foregroundStyle(.secondary)
              Spacer(minLength: 0)
              Age(since: pin.at).foregroundStyle(.secondary).fixedSize()
            }
            if let detail { Text(detail).foregroundStyle(.secondary) }
          }.lineLimit(1)
        }
        .padding(.leading, 6).padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .help(hint)
      .disabled(pin.missing)
      .accessibilityAddTraits(selected ? .isSelected : [])
      Button { space.unpin(pin) } label: {
        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
          .foregroundStyle(hover ? Color.primary : .secondary)
          .frame(width: 26, height: 26).contentShape(Rectangle())
      }
      .disabled(!space.canRunExtension)
      .help("Unpin from sidebar").accessibilityLabel("Unpin \(pin.title) from sidebar")
    }
    .font(.system(size: 11)).buttonStyle(.plain)
    .background(selected ? Color.accentColor.opacity(0.2) : Color.primary.opacity(hover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6))
    .contentShape(Rectangle())
    .onHover { hover = $0 }
    .contextMenu {
      if let item {
        Button("Open Document", action: open)
        Button("Open in New Window") { openWindow(value: Pane(pin.worker, item.id)) }
        Button("Open in Browser Tab") { space.openInBrowser(item) }
        if item.kind == .file { Button("Reveal in Finder") { space.fileAction("reveal", on: item) } }
        ExtensionMenu(space: space, key: item.id, title: item.label)
      } else if pin.page != nil {
        Button("Open in Tower Page", action: open)
      }
      // Archived entries and showings from an extension-disabled floor have no menu offer.
      if !unpinOffered {
        Button("Unpin from Sidebar") { space.unpin(pin) }.disabled(!space.canRunExtension)
      }
    }
  }
}

/**
 * What a pin adds to its worker's card in Pinned, as the page's pinned row says it: why it was pinned and since when,
 * and the × that unpins it. The rest of the card is the floors' own.
 */
struct PinStrip: View {
  let space: Workspace
  let pin: SidebarPin
  let select: RowSelect
  @State private var hover = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    HStack(spacing: 4) {
      Button(action: select.run) {
        HStack(spacing: 5) {
          Image(systemName: "pin.fill").font(.system(size: 9, weight: .semibold)).foregroundStyle(scheme.link)
          Text(pin.note ?? "Pinned").lineLimit(1).truncationMode(.tail)
          Spacer(minLength: 4)
          Age(since: pin.at).fixedSize()
        }
        .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help([pin.note.map { "Pinned: " + $0 } ?? "Pinned to the sidebar", pin.callsign + " · " + pin.floor].joined(separator: "\n"))
      .accessibilityLabel(pin.note.map { "Pinned: " + $0 } ?? "Pinned")
      Button { space.unpin(pin) } label: {
        Image(systemName: "xmark").font(.system(size: 9.5, weight: .semibold))
          .foregroundStyle(hover ? Color.primary : scheme.muted)
          .frame(width: 19, height: 19).background(.primary.opacity(hover ? 0.12 : 0), in: Circle())
          .frame(width: 27, height: 20).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!space.canRunExtension)
      .onHover { hover = $0 }
      .help("Unpin from sidebar").accessibilityLabel("Unpin \(pin.title) from sidebar")
    }
    .font(.system(size: 10.5)).foregroundStyle(scheme.muted)
    .padding(.leading, 22).padding(.trailing, 1).padding(.bottom, 4)
  }
}
