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

/** One list in pin order. A shown document stands on its own even if its worker isn't pinned. */
struct PinnedSection: View {
  let space: Workspace
  let workers: [String: Worker]
  @Binding var expanded: Bool
  let willSelect: (String) -> Void

  var body: some View {
    if let pins = space.board?.pins, !pins.isEmpty {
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
      if expanded {
        ForEach(pins) { pin in
          PinnedRow(space: space, pin: pin, card: workers[pin.worker], willSelect: willSelect)
        }
      }
    }
  }
}

private struct PinnedRow: View {
  let space: Workspace
  let pin: SidebarPin
  let card: Worker?
  let willSelect: (String) -> Void
  @State private var hover = false
  @Environment(\.openWindow) private var openWindow

  private var item: Showing? { card?.showing(pin.subject) }
  private var selected: Bool {
    guard let pane = space.pane, pane.workerID == pin.worker else { return false }
    return pin.target == nil ? card?.showing(pane.view) == nil : pane.view == pin.subject
  }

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
          Group {
            if let card, pin.target == nil { Lamp(card: card) }
            else { Image(systemName: item?.symbol ?? (pin.target == nil ? "archivebox" : "doc")).foregroundStyle(.secondary) }
          }.frame(width: 14)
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
      if let card, pin.target == nil {
        WorkerMenu(space: space, card: card)
      } else if let item {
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
