import SwiftUI
import UniformTypeIdentifiers
import WebKit

@available(macOS 15.4, *)
struct BrowserExtensionSettings: View {
  let host: WebExtensions
  let space: Workspace
  private var address: String? { space.foregroundTab?.url }
  @State private var reading = false
  @State private var review: WebExtensions.Package?
  @State private var approved: WKWebExtension.MatchPattern?
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      if let review {
        permissions(review)
      } else {
        HStack {
          Text("Browser extensions").font(.title2.bold())
          Spacer()
          if reading { ProgressView().controlSize(.small) }
          Button { Task { await choose() } } label: {
            Label("Add Extension…", systemImage: "plus")
          }.disabled(reading)
        }
        if host.packages.isEmpty {
          ContentUnavailableView {
            Label("No browser extensions", systemImage: "puzzlepiece.extension")
          } description: {
            Text("Choose a trusted WebExtension folder or ZIP. Review its permissions and choose which sites it can use.")
              .frame(maxWidth: 330)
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
  }

  private func choose() async {
    guard let sheet = space.window?.attachedSheet else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.allowedContentTypes = [.zip, .folder]
    panel.message = "Choose a WebExtension folder containing manifest.json or a ZIP."
    panel.prompt = "Review"
    guard await panel.beginSheetModal(for: sheet) == .OK, let source = panel.url else { return }
    reading = true
    defer { reading = false }
    error = nil
    do {
      review = try await host.inspect(source)
      approved = nil
    } catch { self.error = error.localizedDescription }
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
        Text(package.id.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
          .help(package.id.path)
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
          Text("Only load code you trust. Loading grants this extension the following permissions for this window.")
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
        Button("Load in This Window") {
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
