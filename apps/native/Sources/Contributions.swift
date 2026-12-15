import SwiftUI

struct ExtensionRequest {
  let key, title: String
  let action: Contributions.Action
}

extension Workspace {
  func openBadge(_ badge: Contributions.Badge) {
    guard let tower, let href = badge.href else { return }
    guard let url = URL(string: href, relativeTo: tower.home)?.absoluteURL,
          ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else {
      issue = "This badge needs a web address to open."
      return
    }
    if NSApp.currentEvent?.modifierFlags.contains(.command) == true { NSWorkspace.shared.open(url) }
    else { browser.open(url) }
  }

  func pin(_ id: String, to region: String, on: Bool) {
    guard let store else { return }
    Task {
      do { try await store.pin(id, to: region, on: on) }
      catch { issue = error.localizedDescription }
    }
  }

  var canRunExtension: Bool { online && !runningExtension && command == nil }

  func request(_ action: Contributions.Action, on extras: Contributions, title: String) {
    let request = ExtensionRequest(key: extras.key, title: title, action: action)
    if action.destructive == true { extensionConfirmation = request }
    else { run(request) }
  }

  func run(_ request: ExtensionRequest) {
    guard canRunExtension, let tower else { return }
    let action = request.action
    // The menu can outlive the offer. Never substitute another call with the same label or pin.
    guard board?.adds[request.key]?.actions.contains(action) == true else {
      issue = "The extension’s offer changed. Reopen the menu and try again."
      return
    }
    notice = nil
    if let verb = action.verb, let body = action.body {
      runningExtension = true
      Task {
        defer { runningExtension = false }
        do { try await tower.postJSON(verb, Data(body.utf8)) }
        catch { issue = error.localizedDescription }
      }
    } else if action.signature != nil {
      let host = CommandHost(space: self, tower: tower, request: request)
      command = host
      host.start()
    } else {
      issue = "This extension supplied no call for \(action.label)."
    }
  }
}

/** The same native group in the row's context menu, its ellipsis and the window menu.
 * The selected worker is immaterial. Each menu owns its subject until it closes. */
struct ExtensionMenu: View {
  let space: Workspace
  let key, title: String

  var body: some View {
    if let extras = space.board?.adds[key] {
      Section("Extensions") {
        if let host = space.command {
          Button("Stop Waiting for \(host.request.action.label)") { host.cancel() }
        }
        ForEach(extras.actions) { item in
          Button(role: item.destructive == true ? .destructive : nil) {
            space.request(item, on: extras, title: title)
          } label: {
            let label = item.label + (item.destructive == true ? "…" : "")
            if let glyph = item.glyph {
              Label { Text(label) } icon: { ExtensionIcon(glyph: glyph, home: space.tower?.home) }
            } else { Text(label) }
          }
          .help(item.hint ?? item.label).disabled(!space.canRunExtension)
        }
        BadgeMenu(space: space, extras: extras)
        if key.hasPrefix("card:") {
          if !extras.actions.isEmpty {
            Menu("Pin to Header") {
              ForEach(extras.actions.filter { a in extras.actions.first { $0.pin == a.pin }?.id == a.id }) { a in
                pin(a.label, id: a.pin, region: "card.head", checked: a.pinned)
              }
            }
          }
          if !extras.lines.isEmpty {
            Menu("Pin to Worker Rows") {
              ForEach(extras.lines.filter { l in extras.lines.first { $0.pin == l.pin }?.id == l.id }) { line in
                pin(space.board?.titles[line.pin] ?? line.pin, id: line.pin, region: "card.row", checked: line.pinned)
              }
            }
          }
        }
      }
    }
  }

  private func pin(_ label: String, id: String, region: String, checked: Bool) -> some View {
    Toggle(label, isOn: Binding(get: { checked }, set: { space.pin(id, to: region, on: $0) }))
      .disabled(space.store?.layout == nil)
  }
}

private struct BadgeMenu: View {
  let space: Workspace
  let extras: Contributions

  var body: some View {
    ForEach(extras.badges) { badge in
      if badge.href != nil {
        Button { space.openBadge(badge) } label: { Label(badge.label, systemImage: "arrow.up.right") }
          .help(badge.hint ?? badge.label)
      } else {
        Text(badge.label).help(badge.hint ?? badge.label)
      }
    }
    ForEach(extras.lines) { line in Text(line.text).help(line.text) }
  }
}

/** Core icons and the SVGs declared by extensions are monochrome templates. Only icons on
 * screen load an extension asset, always relative to the local Tower. */
private struct ExtensionIcon: View {
  let glyph: Contributions.Glyph
  let home: URL?
  private static let symbols: [String: NSImage] = {
    let icons = try! Core.make("glyphs").toDictionary() as! [String: String]
    return icons.compactMapValues { svg in
      let image = NSImage(data: Data(svg.replacingOccurrences(of: "<svg ", with: "<svg xmlns=\"http://www.w3.org/2000/svg\" ").utf8))
      image?.isTemplate = true
      return image
    }
  }()

  var body: some View {
    if let name = glyph.name, let image = Self.symbols[name] {
      Image(nsImage: image).resizable().frame(width: 14, height: 14)
    } else if let href = glyph.href, href.hasPrefix("/x/"), let home {
      AsyncImage(url: home.appending(path: String(href.dropFirst()))) { phase in
        if let image = phase.image { image.resizable().renderingMode(.template) }
        else { Image(systemName: "puzzlepiece.extension") }
      }
    } else {
      Image(systemName: "puzzlepiece.extension")
    }
  }
}

struct ExtensionBadge: View {
  let space: Workspace
  let badge: Contributions.Badge
  @State private var hovered = false
  @Environment(\.colorScheme) private var scheme

  private var tint: Color {
    let dark = scheme == .dark
    switch badge.tone {
    case "broken", "needs": return Color(rgb: dark ? 0xffa59f : 0x981b18)
    case "working": return Color(rgb: dark ? 0xffbf62 : 0x774200)
    case "ready": return Color(rgb: dark ? 0x74e296 : 0x146133)
    case "offered": return Color(rgb: dark ? 0x97c5ff : 0x084d9d)
    default: return Color(rgb: dark ? 0xcdcdd4 : 0x404046)
    }
  }

  var body: some View {
    Group {
      if badge.href != nil {
        Button { space.openBadge(badge) } label: { chip }
          .buttonStyle(.plain).onHover { hovered = $0 }
          .accessibilityHint("Open in a browser tab")
      } else { chip }
    }
    .help(badge.hint ?? badge.label)
    .accessibilityLabel(badge.label)
  }

  private var chip: some View {
    HStack(spacing: 3) {
      if let glyph = badge.glyph { ExtensionIcon(glyph: glyph, home: space.tower?.home).frame(width: 11, height: 11) }
      Text(badge.label).lineLimit(1)
    }
    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(tint)
    .padding(.horizontal, 6).frame(height: 17)
    .background(tint.opacity(hovered ? (scheme == .dark ? 0.12 : 0.16) : 0.1), in: RoundedRectangle(cornerRadius: 5))
    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(tint.opacity(hovered ? 0.76 : 0.22), lineWidth: 0.6) }
    .contentShape(Rectangle())
  }
}

struct RowContributions: View {
  let space: Workspace
  let extras: Contributions

  private var remaining: Int { extras.lines.count - extras.rowLines + extras.badges.count - extras.rowBadges }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      if extras.rowLines == 1, extras.rowBadges > 0 {
        HStack(spacing: 6) { labels; badges }.fixedSize()
      }
      VStack(alignment: .leading, spacing: 3) { labels; badges }
    }
  }

  private var labels: some View {
    ForEach(extras.lines.prefix(extras.rowLines)) { line in
      Text(line.text).font(.system(size: 11.5, weight: .medium)).lineLimit(1).help(line.text)
    }
  }

  @ViewBuilder private var badges: some View {
    if extras.rowBadges > 0 || remaining > 0 {
      HStack(spacing: 4) {
        ForEach(extras.badges.prefix(extras.rowBadges)) { badge in
          ExtensionBadge(space: space, badge: badge).layoutPriority(badge.exempt ? 1 : 0)
        }
        if remaining > 0 {
          Menu { BadgeMenu(space: space, extras: extras) } label: {
            Text("+\(remaining)").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 2)
          }
          .fixedSize().menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
          .help("Show all badges and notes").accessibilityLabel("Show \(remaining) more items")
        }
      }
    }
  }
}

/** Keep a prefix of Tower's ranked items in the room left by the task and view switcher.
 * Full labels and every action stay in the menu, regardless of the window width. */
struct HeaderContributions: View {
  let space: Workspace
  let card: Worker
  let extras: Contributions
  let width: CGFloat

  var body: some View {
    HStack(spacing: 5) {
      ForEach(visible, id: \.self) { id in
        if let badge = extras.badges.first(where: { $0.id == id }) {
          ExtensionBadge(space: space, badge: badge).frame(maxWidth: 162).fixedSize(horizontal: false, vertical: true)
        } else if let action = extras.actions.first(where: { $0.id == id }) {
          HeaderAction(space: space, card: card, extras: extras, action: action)
        }
      }
    }.fixedSize()
  }

  private var visible: [String] {
    var room = width
    var result: [String] = []
    for id in extras.header {
      let size: CGFloat
      if let badge = extras.badges.first(where: { $0.id == id }) {
        size = min(162, measured(badge.label, at: 10.5) + (badge.glyph == nil ? 13 : 28))
      } else if let action = extras.actions.first(where: { $0.id == id }) {
        size = action.glyph == nil ? min(125, measured(action.label, at: 11.5) + 17) : 27
      } else { continue }
      guard size <= room else { break }
      result.append(id)
      room -= size + 5
    }
    return result
  }

  private func measured(_ text: String, at size: CGFloat) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium)]).width)
  }
}

private struct HeaderAction: View {
  let space: Workspace
  let card: Worker
  let extras: Contributions
  let action: Contributions.Action
  @State private var hover = false

  var body: some View {
    Button { space.request(action, on: extras, title: card.callsign) } label: {
      Group {
        if let glyph = action.glyph {
          ExtensionIcon(glyph: glyph, home: space.tower?.home).frame(width: 15, height: 15)
            .frame(width: 27)
        } else {
          Text(action.label).font(.system(size: 11.5, weight: .medium))
            .lineLimit(1).padding(.horizontal, 8).frame(maxWidth: 125)
        }
      }
      .frame(height: 26)
      .background(.primary.opacity(hover ? 0.14 : 0.065), in: RoundedRectangle(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).disabled(!space.canRunExtension)
    .help([action.label, action.hint].compactMap { $0 }.joined(separator: "\n"))
    .accessibilityLabel(action.label).onHover { hover = $0 }
    .contextMenu {
      Button(action.pinned ? "Unpin from Header" : "Pin to Header") {
        space.pin(action.pin, to: "card.head", on: !action.pinned)
      }.disabled(space.store?.layout == nil)
    }
  }
}
