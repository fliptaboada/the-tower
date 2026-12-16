import SwiftUI

/** The settings' pages: the Tower page's dialog's tabs, by its names (`SETTINGS_TABS`), then native's own. */
enum SettingsPage: String, Hashable, CaseIterable {
  case appearance, access, alerts, layout, extensions, tower, browser

  var title: String {
    switch self {
    case .appearance: "Appearance"
    case .access: "Access"
    case .alerts: "Alerts"
    case .layout: "Layout"
    case .extensions: "Extensions"
    case .tower: "Local Tower"
    case .browser: "Browser Extensions"
    }
  }

  var symbol: String {
    switch self {
    case .appearance: "paintpalette"
    case .access: "accessibility"
    case .alerts: "bell"
    case .layout: "rectangle.3.group"
    case .extensions: "puzzlepiece.extension"
    case .tower: "building.2"
    case .browser: "globe"
    }
  }
}

struct InstalledExtension: Decodable, Identifiable, Equatable {
  let id, title, version, provides, hint, hash: String
  let bundled: Bool
  let state: State
  let problems: Int
  /** What its settings schema offers the settings dialog (`x-settings`), while it runs. */
  let settings: [OfferedSetting]

  enum State: String, Decodable {
    case started, refused, failed, skipped, off, restarting

    var label: String {
      switch self {
      case .started: "Running"
      case .failed: "Failed"
      case .refused: "Refused"
      case .off: "Off"
      case .skipped: "Skipped"
      case .restarting: "Restarting"
      }
    }

    var color: Color {
      switch self {
      case .started: .green
      case .refused, .failed: .red
      case .skipped, .restarting: .orange
      case .off: .secondary
      }
    }
  }
}

struct SidebarFooter: View {
  let space: Workspace
  var body: some View {
    let list = space.board?.extensions ?? []
    let failures = list.filter { $0.state == .failed || $0.state == .refused }.count
    Divider()
    HStack(spacing: 8) {
      if !space.dockVisible {
        SymbolButton(name: "rectangle.leftthird.inset.filled", title: ["Show dock", space.keyLabels["dock"]].compactMap { $0 }.joined(separator: "  ")) {
          space.dockVisible = true
        }
        Menu { RendererChoices(space: space) } label: {
          Image(systemName: "square.3.layers.3d").frame(width: 22, height: 27).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
          .accessibilityLabel("Renderers").help("Renderers").disabled(!space.online)
      }
      Button { space.settings = .extensions } label: {
        HStack(spacing: 5) {
          Image(systemName: "puzzlepiece.extension")
          Text("Extensions").fixedSize()
          if let board = space.board {
            Text("\(board.extensions.count)").monospacedDigit().font(.caption.bold())
              .padding(.horizontal, 5).frame(height: 16)
              .background(.primary.opacity(0.09), in: Capsule())
          }
          if failures > 0 {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
              .accessibilityLabel("\(failures) failed")
          }
        }
      }.help("Installed extensions, versions and status").layoutPriority(1)
      Spacer(minLength: 0)
      Button { space.settings = .appearance } label: {
        if space.dockVisible || space.sidebarWidth >= 314 {
          Label("Settings", systemImage: "gearshape").fixedSize()
        } else {
          Image(systemName: "gearshape")
        }
      }.help(["Settings", space.keyLabels["settings"]].compactMap { $0 }.joined(separator: "  ")).accessibilityLabel("Settings")
    }
    .buttonStyle(FooterStyle()).font(.system(size: 12, weight: .medium))
    .padding(.horizontal, 10).frame(height: 41)
  }

  private struct FooterStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      LabelView(configuration: configuration)
    }
    private struct LabelView: View {
      let configuration: ButtonStyle.Configuration
      @State private var hover = false
      var body: some View {
        configuration.label
          .foregroundStyle(hover ? .primary : .secondary)
          .padding(.horizontal, 6).frame(height: 27)
          .background(.primary.opacity(configuration.isPressed ? 0.15 : hover ? 0.08 : 0),
                      in: RoundedRectangle(cornerRadius: 6))
          .contentShape(Rectangle()).onHover { hover = $0 }
      }
    }
  }
}

struct SettingsDialogs: ViewModifier {
  @Bindable var space: Workspace

  func body(content: Content) -> some View {
    content
      .preferredColorScheme(space.prefs.colorScheme)
      // Motion set to Reduce, or the system's while it is System: changes land without animating.
      .transaction { if space.prefs.reducesMotion { $0.disablesAnimations = true } }
      .environment(\.keyLabels, space.keyLabels)
      .sheet(isPresented: Binding(get: { space.settings != nil }, set: { if !$0 { space.settings = nil } }),
             onDismiss: { space.focusToken += 1 }) {
        SettingsPanel(space: space)
          .preferredColorScheme(space.prefs.colorScheme)
      }
      .sheet(item: $space.floorReview) { FloorReviewSheet(space: space, review: $0) }
      .task(id: space.board?.floors.map(\.menu.directories)) {
        guard let tower = space.tower, space.board != nil else { return }
        do {
          let links = try await tower.origins()
          if !Task.isCancelled { space.origins = links }
        } catch { if !Task.isCancelled { space.issue = error.localizedDescription } }
      }
  }
}

private struct SettingsPanel: View {
  @Bindable var space: Workspace

  private var pages: [SettingsPage] {
    SettingsPage.allCases.filter { $0 != .browser || space.webExtensions != nil }
  }

  var body: some View {
    let page = space.settings ?? .appearance
    HStack(spacing: 0) {
      List(selection: Binding(get: { page }, set: { space.settings = $0 })) {
          Section("Settings") {
            ForEach(pages.filter { ![.tower, .browser].contains($0) }, id: \.self) { item in
              Label(item.title, systemImage: item.symbol).tag(item)
            }
          }
          Section("Tower Native") {
            ForEach(pages.filter { [.tower, .browser].contains($0) }, id: \.self) { item in
              Label(item.title, systemImage: item.symbol).tag(item)
            }
          }
      }
      .listStyle(.sidebar)
      .safeAreaInset(edge: .bottom) {
        Button("Done") { space.settings = nil }.keyboardShortcut(.cancelAction)
          .padding(12).frame(maxWidth: .infinity, alignment: .trailing)
      }
      .frame(width: 190)
      Divider()
      Group {
        switch page {
        case .extensions: ExtensionList(space: space)
        case .browser:
          if #available(macOS 15.4, *), let host = space.webExtensions as? WebExtensions {
            BrowserExtensionSettings(host: host, space: space)
          }
        case .tower: tower
        default: SettingsTab(space: space, page: page)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(width: 740, height: 520)
  }

  private var tower: some View {
    let path = space.board?.config ?? Tower.config
    return Form {
      Section("Local Tower") {
        LabeledContent("Connection") {
          Circle().fill(space.online ? .green : .orange).frame(width: 7, height: 7)
          Text(space.online ? space.tower?.origin ?? "" : "Disconnected").textSelection(.enabled)
        }
        HStack(spacing: 9) {
          Image(systemName: "doc.text").font(.title2).foregroundStyle(.secondary)
          VStack(alignment: .leading, spacing: 3) {
            Text(URL(fileURLWithPath: path).lastPathComponent).fontWeight(.medium)
            Text(path).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
              .textSelection(.enabled).help(path)
          }
          Spacer()
          Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            .help("Reveal the config file in Finder")
          Button("Edit") {
            space.settings = nil
            space.openPath("edit", path: path)
          }.disabled(!space.online).help("Open the config file in your editor")
        }
      }
    }.formStyle(.grouped)
  }
}

private struct ExtensionList: View {
  let space: Workspace
  @State private var query = ""
  /** The extension whose settings are open, by id: it follows the board, so a change written lands in the form. */
  @State private var editing: String?

  private var entries: [InstalledExtension] { space.board?.extensions ?? [] }
  private var results: [InstalledExtension] {
    let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if phrase.isEmpty { return entries }
    return entries.filter { item in
      [item.id, item.title, item.provides, item.state.label, item.version, item.bundled ? "Bundled" : "Local"]
        .contains { $0.localizedCaseInsensitiveContains(phrase) }
    }
  }

  var body: some View {
    if let editing, let item = entries.first(where: { $0.id == editing }), !item.settings.isEmpty {
      ExtensionSettingsForm(space: space, item: item) { self.editing = nil }
    } else {
      list
    }
  }

  private var list: some View {
    let filtered = results
    return VStack(spacing: 0) {
      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search extensions", text: $query).textFieldStyle(.plain)
        if !query.isEmpty {
          Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
            .buttonStyle(.plain).help("Clear search")
        }
        Text("\(entries.filter { $0.state == .started }.count) of \(entries.count) running")
          .font(.callout).foregroundStyle(.secondary).monospacedDigit()
      }.padding(.horizontal, 21).frame(height: 42)
      Divider()
      if space.board == nil {
        ContentUnavailableView("Waiting for Tower", systemImage: "network.slash")
      } else if filtered.isEmpty {
        ContentUnavailableView(query.isEmpty ? "No installed extensions" : "No matching extensions", systemImage: "puzzlepiece.extension")
      } else {
        ScrollView {
          LazyVStack(spacing: 1) {
            ForEach(filtered) { item in
              ExtensionRow(space: space, item: item) { editing = item.id }
            }
          }.padding(9)
        }
      }
    }
  }
}

private struct ExtensionRow: View {
  let space: Workspace
  let item: InstalledExtension
  let openSettings: () -> Void
  @State private var hover = false

  var body: some View {
    Button {
      if !item.settings.isEmpty { return openSettings() }
      space.settings = nil
      space.openPage(item.hash)
    } label: {
      HStack(spacing: 11) {
        Image(systemName: item.bundled ? "shippingbox" : "puzzlepiece.extension")
          .frame(width: 26, height: 26).foregroundStyle(.secondary)
          .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        VStack(alignment: .leading, spacing: 2) {
          Text(item.title).fontWeight(.medium)
          Text("\(item.id)  ·  \(item.bundled ? "Bundled" : "Local")")
            .font(.caption).foregroundStyle(.secondary)
        }.lineLimit(1)
        Spacer()
        Text(item.version.isEmpty ? "Unknown" : "v\(item.version)")
          .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
        HStack(spacing: 6) {
          Circle().fill(item.state.color).frame(width: 7, height: 7)
          Text(item.state.label).font(.callout)
          if item.problems > 0 { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
        }.frame(width: 112, alignment: .leading)
        Image(systemName: item.settings.isEmpty ? "chevron.right" : "slider.horizontal.3")
          .font(.caption).foregroundStyle(.tertiary).frame(width: 14)
      }
      .padding(.horizontal, 12).frame(height: 48)
      .background(.primary.opacity(hover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8))
      .contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { hover = $0 }.help(item.hint)
      .accessibilityHint(item.settings.isEmpty ? "Show full extension details" : "Show its settings")
  }
}
