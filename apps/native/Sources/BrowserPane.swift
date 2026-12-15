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
    .background(Color(nsColor: .windowBackgroundColor))
  }

  private func row(_ item: DockItem) -> some View {
    let tab = space.openTab(for: item)
    return HStack(spacing: 4) {
      Button { space.visitFromNewTab(item) } label: {
        HStack(spacing: 12) {
          Image(systemName: tab == nil ? "globe" : "rectangle.on.rectangle")
            .foregroundStyle(Color.accentColor).frame(width: 20)
          VStack(alignment: .leading, spacing: 3) {
            Text(item.label(on: space.board)).fontWeight(.medium).lineLimit(1)
            Text(item.host ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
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

struct BrowserBar: View {
  let space: Workspace
  let tab: TabInfo
  let page: BrowserTab

  var body: some View {
    HStack(spacing: 5) {
      SymbolButton(name: "rectangle.portrait.and.arrow.right", title: "Return to \(space.renderer ?? "workers")") {
        space.returnFromBrowser()
      }
      Divider().frame(height: 16)
      SymbolButton(name: "chevron.left", title: "Back  ⌘[", enabled: tab.canGoBack) { page.go("back") }
      SymbolButton(name: "chevron.right", title: "Forward  ⌘]", enabled: tab.canGoForward) { page.go("forward") }
      SymbolButton(name: tab.loading ? "xmark" : "arrow.clockwise", title: tab.loading ? "Stop loading" : "Reload  ⌘R") {
        page.go(tab.loading ? "stop" : "reload")
      }
      AddressField(page: page, address: tab.url, token: space.addressToken)
        .frame(height: 25).padding(.horizontal, 5)
      if let pin = space.pin(for: tab) {
        SymbolButton(name: "pin.fill", title: "Unpin \(pin.label)", enabled: !space.savingPins) {
          space.unpin(pin)
        }.foregroundStyle(.tint)
      } else {
        SymbolButton(name: "pin", title: space.board?.dock == nil ? "Pin tab for this window" : "Pin tab in Dock settings",
                     enabled: tab.pinnable && !space.savingPins) { space.pinTab(tab) }
      }
      SymbolButton(name: "safari", title: "Open in default browser", enabled: tab.pinnable) {
        if let url = URL(string: tab.url) { NSWorkspace.shared.open(url) }
      }
      Menu {
        ForEach(space.tabs, id: \.id) { other in
          Button { space.showBrowserTab(other.id) } label: {
            if tab.id == other.id { Label(other.label, systemImage: "checkmark") }
            else { Text(other.label) }
          }
        }
        Divider()
        Button("New Browser Tab") { space.browser.open(nil) }
      } label: {
        Label("\(space.tabs.count)", systemImage: "square.on.square")
      }
      .menuStyle(.borderlessButton).fixedSize().help("Open tabs")
      SymbolButton(name: "xmark", title: "Close browser tab  ⌘W") { _ = space.browser.close(tab.id) }
    }
    .padding(.leading, space.dockVisible ? 27 : 82).padding(.trailing, 10).frame(height: 44)
    .background(WindowDragArea())
    if let failure = tab.failure {
      Text(failure).textSelection(.enabled).foregroundStyle(.red).padding(10)
    }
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
    field.placeholderString = "Search or enter an address"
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
