import SwiftUI
import WebKit

/** WebKit owns each tab's page, history, scroll and forms. Only the page in front needs a view here. */
struct BrowserPage: NSViewRepresentable {
  let page: BrowserTab

  func makeNSView(context: Context) -> WKWebView { page.web }
  func updateNSView(_ view: WKWebView, context: Context) {}
}

extension BrowserTab {
  /** WebKit can give up focus when a new page arrives. Leave an address being edited alone. */
  func focusIfIdle() {
    DispatchQueue.main.async { [weak web] in
      guard let web, let window = web.window, window.attachedSheet == nil,
            window.firstResponder == nil || window.firstResponder === window else { return }
      window.makeFirstResponder(web)
    }
  }
}

/** The empty tab is native. It never fetches an icon or page for an unopened pin. */
struct NewTab: View {
  let space: Workspace

  var body: some View {
    let choices = space.destinations.filter { item in
      switch item {
      case .renderer: return false
      case .pin: return true
      case .tab(let tab): return tab.id != space.browserID && !tab.url.isEmpty
      }
    }
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        HStack {
          Label("New Tab", systemImage: "globe").font(.title.bold())
          Spacer()
          Button("Open Location  ⌘L", action: space.focusAddress)
        }
        if !choices.isEmpty {
          Text("Pinned and open tabs").font(.headline).foregroundStyle(.secondary)
          VStack(spacing: 0) {
            ForEach(choices) { item in
              row(item)
              if item.id != choices.last?.id { Divider().padding(.leading, 44) }
            }
          }
          .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
          .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.1)) }
        } else {
          Text("Search or enter an address in the toolbar. Pin a page to keep it in the dock.")
            .foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: 520).padding(.horizontal, 30).padding(.top, 80).padding(.bottom, 32)
      .frame(maxWidth: .infinity)
    }
    .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
  }

  private func row(_ item: DockItem) -> some View {
    let tab = space.openTab(for: item)
    return HStack(spacing: 4) {
      Button { space.visitFromNewTab(item) } label: {
        HStack(spacing: 12) {
          if let icon = space.tabIcons.icon(tab, pin: item.pin) {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: 20, height: 20)
          } else {
            Image(systemName: tab == nil ? "globe" : "rectangle.on.rectangle")
              .foregroundStyle(Color.accentColor).frame(width: 20)
          }
          VStack(alignment: .leading, spacing: 3) {
            Text(tab?.label ?? item.label(on: space.board)).fontWeight(.medium).lineLimit(1)
            Text(tab?.host ?? item.host ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer()
        }.padding(12).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if let pin = item.pin {
        SymbolButton(name: "pin.fill", title: "Unpin \(pin.label)", enabled: !space.savingPins) {
          space.unpin(pin)
        }.foregroundStyle(Color.accentColor)
      } else if let tab {
        SymbolButton(name: "pin", title: "Pin \(tab.label)", enabled: tab.pinnable && !space.savingPins && space.pin(for: tab) == nil) {
          space.pinTab(tab)
        }
      }
      SymbolButton(name: "xmark", title: "Close tab", enabled: tab != nil) {
        if let tab { _ = space.browser.close(tab.id) }
      }.opacity(tab == nil ? 0 : 1)
    }.padding(.trailing, 10)
  }
}

struct BrowserBar: ToolbarContent {
  let space: Workspace
  let tab: TabInfo
  let page: BrowserTab

  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      HStack(spacing: 5) {
        SymbolButton(name: "rectangle.portrait.and.arrow.right", title: "Return to \(space.renderer ?? "workers")",
                     action: space.returnFromBrowser)
        SymbolButton(name: "chevron.left", title: "Back  ⌘[", enabled: tab.canGoBack) { page.go("back") }
        SymbolButton(name: "chevron.right", title: "Forward  ⌘]", enabled: tab.canGoForward) { page.go("forward") }
        SymbolButton(name: tab.loading ? "xmark" : "arrow.clockwise", title: tab.loading ? "Stop loading" : "Reload  ⌘R") {
          page.go(tab.loading ? "stop" : "reload")
        }
      }.frame(height: 27).padding(.horizontal, 5).fixedSize()
    }.ungroupedTitle()
  }
}

/** Keep the address and controls in the title bar during a live resize. An AppKit toolbar
 * can move both into overflow before the address field learns the new width. */
struct BrowserHeader: View {
  let space: Workspace
  let tab: TabInfo
  let page: BrowserTab

  var body: some View {
    HStack(spacing: 12) {
      AddressField(page: page, address: tab.url, token: space.addressToken)
        .id(tab.id).frame(height: 26).frame(maxWidth: 920)
        .frame(maxWidth: .infinity)
      if #available(macOS 15.4, *), let host = space.webExtensions as? WebExtensions,
         let listing = ChromeListing(tab.url) {
        if host.installed(listing.id) {
          Button("Manage Extension") { space.settings = .browser }.fixedSize()
        } else {
          Button("Add to Tower") {
            guard page.web.url?.absoluteString == tab.url else { return }
            host.pending = .listing(listing)
            space.settings = .browser
          }
          .buttonStyle(.borderedProminent).fixedSize()
          .help("Download and review this Chrome extension before adding it")
        }
      }
      BrowserControls(space: space, tab: tab)
    }
  }
}

private struct BrowserControls: View {
  let space: Workspace
  let tab: TabInfo

  var body: some View {
    HStack(spacing: 5) {
      if let pin = space.pin(for: tab) {
        SymbolButton(name: "pin.fill", title: "Unpin \(pin.label)", enabled: !space.savingPins) {
          space.unpin(pin)
        }.foregroundStyle(Color.accentColor)
      } else {
        SymbolButton(name: "pin", title: space.board?.dock == nil ? "Pin tab for this window" : "Pin tab in Dock settings",
                     enabled: tab.pinnable && !space.savingPins) { space.pinTab(tab) }
      }
      SymbolButton(name: "safari", title: "Open in default browser", enabled: tab.pinnable) {
        if let url = URL(string: tab.url) { space.openExternal(url) }
      }
      if #available(macOS 15.4, *), let host = space.webExtensions as? WebExtensions,
         let page = space.browser.tabs[tab.id] {
        BrowserExtensionButton(host: host, page: page) { space.settings = .browser }
      }
      Divider().frame(height: 16)
      Menu {
        ForEach(space.tabs, id: \.id) { other in
          Button { space.visit(.tab(other)) } label: {
            if tab.id == other.id { Label(other.label, systemImage: "checkmark") }
            else if let icon = space.tabIcons.icon(other) {
              Label { Text(other.label) } icon: { Image(nsImage: icon) }
            }
            else { Text(other.label) }
          }
        }
        Divider()
        Button("New Browser Tab") { space.browser.open(nil) }
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "square.on.square").font(.system(size: 14, weight: .medium))
          Text("\(space.tabs.count)").monospacedDigit()
          Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
        }.frame(height: 27).contentShape(Rectangle())
      }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Open tabs").help("Open tabs")
      SymbolButton(name: "xmark", title: "Close browser tab  ⌘W") { _ = space.browser.close(tab.id) }
    }
    .frame(height: 27).padding(.horizontal, 5).fixedSize()
  }
}

/** Never replace an address the user is still typing when an in-flight navigation changes the URL. */
private struct AddressField: NSViewRepresentable {
  let page: BrowserTab
  let address: String
  let token: Int

  final class Field: NSTextField {
    var token: Int?
    weak var page: BrowserTab?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil, page?.web.url == nil, page?.web.isLoading == false { editAddress() }
    }

    func editAddress() {
      DispatchQueue.main.async { [weak self] in
        guard let self, let window, window.attachedSheet == nil else { return }
        window.makeFirstResponder(self)
        selectText(nil)
      }
    }

    @objc func submit() {
      let typed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !typed.isEmpty else { return }
      page?.navigate(typed)
    }

    override func textDidEndEditing(_ notification: Notification) {
      super.textDidEndEditing(notification)
      stringValue = page?.info.url ?? ""
    }

    override func cancelOperation(_ sender: Any?) {
      stringValue = page?.info.url ?? ""
      window?.makeFirstResponder(page?.web)
    }
  }

  func makeNSView(context: Context) -> Field {
    let field = Field()
    field.page = page
    field.placeholderString = "Search or enter URL"
    field.setAccessibilityLabel("Address")
    field.font = .systemFont(ofSize: 13)
    field.bezelStyle = .roundedBezel
    field.usesSingleLineMode = true
    field.lineBreakMode = .byTruncatingMiddle
    field.isAutomaticTextCompletionEnabled = false
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.target = field
    field.action = #selector(Field.submit)
    return field
  }

  func updateNSView(_ field: Field, context: Context) {
    if field.currentEditor() == nil { field.stringValue = address }
    if let previous = field.token, previous != token { field.editAddress() }
    field.token = token
  }
}
