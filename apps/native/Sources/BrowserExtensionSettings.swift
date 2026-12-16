import SwiftUI
import UniformTypeIdentifiers
import WebKit

@available(macOS 15.4, *)
struct BrowserExtensionSettings: View {
  let host: WebExtensions
  let space: Workspace
  private var address: String? { space.foregroundTab?.url }
  @State private var review: WebExtensions.Package?
  @State private var approved: WKWebExtension.MatchPattern?
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      if let review {
        permissions(review)
      } else if let request = host.pending {
        VStack(spacing: 15) {
          ProgressView().controlSize(.small)
          Text(progress(request)).font(.headline)
          Button("Cancel") { host.pending = nil }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: request) { await inspect(request) }
      } else {
        HStack {
          Text("Browser extensions").font(.title2.bold())
          Spacer()
          Button {
            space.settings = nil
            space.browser.open(ChromeListing.store)
          } label: {
            Label("Chrome Web Store", systemImage: "arrow.up.right")
          }
          Button { Task { await choose() } } label: {
            Label("From File…", systemImage: "folder")
          }
        }
        if host.packages.isEmpty {
          ContentUnavailableView {
            Label("No browser extensions", systemImage: "puzzlepiece.extension")
          } description: {
            Text("Visit the Chrome Web Store and choose **Add to Tower** in the browser toolbar. Or open a CRX, ZIP or extension folder.")
              .multilineTextAlignment(.center).frame(maxWidth: 365)
          }
        } else {
          ScrollView {
            VStack(spacing: 10) {
              ForEach(host.packages) { package in
                installed(package)
              }
            }
          }
        }
        Text("Extensions stay loaded until you close this window. Reload open pages with ⌘R after adding an extension, changing access or removing it.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if let error {
        Label(error, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.orange).lineLimit(3).help(error)
      }
    }
    .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .onDisappear { host.pending = nil }
  }

  private func choose() async {
    guard let sheet = space.window?.attachedSheet else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.allowedContentTypes = [.zip, .folder] + [UTType(filenameExtension: "crx")].compactMap { $0 }
    panel.message = "Choose a CRX, ZIP or WebExtension folder containing manifest.json."
    panel.prompt = "Review"
    guard await panel.beginSheetModal(for: sheet) == .OK, let source = panel.url else { return }
    host.pending = .file(source)
  }

  private func progress(_ source: WebExtensions.Source) -> String {
    switch source {
    case .listing: "Checking the Chrome Web Store package…"
    case .download: "Verifying the downloaded extension…"
    case .file: "Reading the extension…"
    }
  }

  private func inspect(_ source: WebExtensions.Source) async {
    error = nil
    do {
      let package = try await host.inspect(source)
      guard !Task.isCancelled, host.pending == source else { return }
      review = package
      approved = nil
    } catch {
      guard !Task.isCancelled, host.pending == source else { return }
      self.error = error.localizedDescription
    }
    host.pending = nil
  }

  private func details(_ package: WebExtensions.Package) -> some View {
    HStack(spacing: 10) {
      if let icon = package.manifest.icon(for: NSSize(width: 32, height: 32)) {
        Image(nsImage: icon).resizable().scaledToFit().frame(width: 32, height: 32)
      } else {
        Image(systemName: "puzzlepiece.extension").font(.title).frame(width: 32, height: 32)
      }
      VStack(alignment: .leading, spacing: 3) {
        HStack {
          Text(package.name).font(.headline).lineLimit(1)
          if let version = package.manifest.displayVersion ?? package.manifest.version {
            Text(version).font(.callout).foregroundStyle(.secondary).lineLimit(1)
          }
        }
        HStack(spacing: 5) {
          Text(package.source).lineLimit(1).truncationMode(.middle)
            .help(package.id.isFileURL ? package.id.path : package.id.absoluteString)
          if let id = package.chromeID {
            Text("·").accessibilityHidden(true)
            Text(id).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
              .textSelection(.enabled).help("Verified extension ID · " + id)
          }
        }.foregroundStyle(.secondary)
      }
    }
  }

  private func permissions(_ package: WebExtensions.Package) -> some View {
    let site = package.site(address)
    let matches = package.manifest.allRequestedMatchPatterns.map(\.string).sorted()
    return VStack(alignment: .leading, spacing: 12) {
      Text("Review browser extension").font(.title2.bold())
      details(package)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          Text("Only add extensions you trust. API permissions last until you close this window. Site access starts off.")
          let missing = package.unavailable
          if !missing.isEmpty {
            Label("Some features may not work. Tower doesn’t support " + missing.joined(separator: ", ") + ".", systemImage: "exclamationmark.triangle")
              .foregroundStyle(.orange)
          }
          Text("Permissions").font(.headline)
          Text(package.permissions.isEmpty ? "None" : package.permissions.joined(separator: ", "))
            .foregroundStyle(.secondary)
          if package.permissions.contains("activeTab") {
            Text("Running its toolbar action can give it temporary access to the current tab.")
          }
          if !matches.isEmpty {
            Text("Requested sites").font(.headline)
            Text(matches.joined(separator: ", ")).foregroundStyle(.secondary)
            if let site {
              Toggle(siteLabel(site), isOn: Binding(get: { approved == site }, set: { approved = $0 ? site : nil }))
            }
            Text(site == nil ? "Open a matching site and return here to allow access." : "You can change access here after loading.")
              .font(.callout).foregroundStyle(.secondary)
          }
          ForEach(package.manifest.errors.map(\.localizedDescription), id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle")
              .foregroundStyle(.orange)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
      }
      HStack {
        Spacer()
        Button("Cancel") { review = nil; error = nil }
        Button("Add to This Window") {
          do {
            try host.load(package, allowing: approved == site ? site : nil)
            review = nil
            error = nil
          } catch { self.error = error.localizedDescription }
        }.buttonStyle(.borderedProminent)
      }
    }
  }

  private func siteLabel(_ site: WKWebExtension.MatchPattern) -> String {
    "Allow on " + String(site.string.dropLast(2)) + " (all ports)"
  }

  private func installed(_ package: WebExtensions.Package) -> some View {
    let current = package.site(address)
    let sites = package.sites.union([current].compactMap { $0 }).sorted { $0.string < $1.string }
    return VStack(alignment: .leading, spacing: 11) {
      HStack {
        details(package)
        Spacer()
        if package.context.optionsPageURL != nil {
          Button("Options…") {
            do { try BrowserOptions.show(package.context, on: space.window?.attachedSheet) }
            catch { self.error = error.localizedDescription }
          }
        }
        Button("Remove") {
          do { try host.remove(package); error = nil }
          catch { self.error = error.localizedDescription }
        }
      }
      if !package.permissions.isEmpty {
        Text(package.permissions.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary)
      }
      if !package.manifest.allRequestedMatchPatterns.isEmpty {
        Divider()
        ForEach(sites, id: \.string) { site in
          Toggle(siteLabel(site), isOn: Binding(get: { package.sites.contains(site) },
                                                set: { host.setAccess($0, site: site, for: package) }))
        }
        if current == nil {
          Text("Visit a requested site to allow access here.").foregroundStyle(.secondary)
            .help(package.manifest.allRequestedMatchPatterns.map(\.string).sorted().joined(separator: ", "))
        }
      }
    }
    .padding(13)
    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
  }
}

/** An options page belongs to the extension's origin. Its configuration has access to
 * the extension's APIs and storage, so it must never be reused for a browsing tab. */
@available(macOS 15.4, *)
struct BrowserOptions: NSViewRepresentable {
  let url: URL
  let configuration: WKWebViewConfiguration

  func makeNSView(context: Context) -> WKWebView {
    let web = WKWebView(frame: .zero, configuration: configuration)
    web.load(URLRequest(url: url))
    return web
  }

  func updateNSView(_ view: WKWebView, context: Context) {}

  static func show(_ context: WKWebExtensionContext, on parent: NSWindow?) throws {
    guard let parent, parent.attachedSheet == nil else { throw Problem("Close the current dialog before opening extension options.") }
    guard let url = context.optionsPageURL, let configuration = context.webViewConfiguration else {
      throw Problem("This extension has no options page.")
    }
    let area = (parent.sheetParent ?? parent).contentLayoutRect
    let sheet = NSPanel()
    sheet.contentViewController = NSHostingController(rootView:
      VStack(spacing: 0) {
        HStack {
          Text(context.webExtension.displayName ?? "Extension options").font(.headline).lineLimit(1)
          Spacer()
          Button("Done") { [weak parent, weak sheet] in
            if let sheet { parent?.endSheet(sheet) }
          }.keyboardShortcut(.cancelAction)
        }.padding(14)
        Divider()
        BrowserOptions(url: url, configuration: configuration)
      }
      .frame(width: min(820, area.width - 60), height: min(610, area.height - 60)))
    parent.beginSheet(sheet)
  }
}

@available(macOS 15.4, *)
struct BrowserExtensionButton: View {
  let host: WebExtensions
  let page: BrowserTab
  let manage: () -> Void

  var body: some View {
    if host.packages.isEmpty {
      SymbolButton(name: "puzzlepiece.extension", title: "Browser extensions", action: manage)
    } else {
      Menu {
        ForEach(host.packages) { package in
          if let action = package.context.action(for: page) {
            Button(action.label.isEmpty ? package.name : action.label) { package.context.performAction(for: page) }
              .disabled(!action.isEnabled || page.web.url == nil)
          }
        }
        Divider()
        Button("Manage Browser Extensions…", action: manage)
      } label: {
        Image(systemName: "puzzlepiece.extension.fill").font(.system(size: 14, weight: .medium))
          .frame(width: 27, height: 27).contentShape(Rectangle())
      }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
      .accessibilityLabel("Browser extensions").help("Browser extensions")
    }
  }
}
