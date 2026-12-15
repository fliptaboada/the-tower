import Observation
import WebKit

/** Keep macOS 14's browser usable. Only ordinary browser tabs get a controller.
 * A renderer or a panel can talk to Tower and must never host an extension. */
@MainActor protocol BrowserExtensionHost: AnyObject {
  func configure(_ configuration: WKWebViewConfiguration)
  func update(_ browser: Browser, tabs: [TabInfo], selected: String?)
  func close()
}

@MainActor func browserExtensionHost() -> BrowserExtensionHost? {
  if #available(macOS 15.4, *) { return WebExtensions() }
  return nil
}

@available(macOS 15.4, *)
extension BrowserTab: WKWebExtensionTab {
  func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
    context.webExtensionController?.delegate as? WebExtensions
  }
  func webView(for context: WKWebExtensionContext) -> WKWebView? { web }
}

@available(macOS 15.4, *)
@MainActor @Observable
final class WebExtensions: NSObject, BrowserExtensionHost, WKWebExtensionControllerDelegate, WKWebExtensionWindow {
  enum Source: Equatable {
    case file(URL)
    case download(URL, from: String)
    case listing(ChromeListing)
  }

  @MainActor struct Package: Identifiable {
    let id: URL
    let context: WKWebExtensionContext
    let source: String
    let chromeID: String?
    var sites: Set<WKWebExtension.MatchPattern> = []
    var manifest: WKWebExtension { context.webExtension }
    var name: String { manifest.displayName ?? id.lastPathComponent }
    var grants: Set<WKWebExtension.Permission> { manifest.requestedPermissions.subtracting([.nativeMessaging]) }
    var permissions: [String] { grants.map(\.rawValue).sorted() }

    /** WebKit can ignore unfamiliar permissions. Keep these visible in the review. */
    var unavailable: [String] {
      let requested = manifest.manifest["permissions"] as? [String] ?? []
      let available = Set(permissions)
      return requested.filter { $0 != "<all_urls>" && !$0.contains("://") && !available.contains($0) }.sorted()
    }

    /** Match patterns cover every port. Offer only the exact scheme and host the user is visiting. */
    func site(_ address: String?) -> WKWebExtension.MatchPattern? {
      guard let address, ChromeListing(address) == nil, let url = URL(string: address), let scheme = url.scheme,
            ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
            manifest.allRequestedMatchPatterns.contains(where: { $0.matches(url) }) else { return nil }
      return try? WKWebExtension.MatchPattern(scheme: scheme, host: host, path: "/*")
    }
  }

  private let controller: WKWebExtensionController
  private(set) var packages: [Package] = []
  var pending: Source?
  @ObservationIgnored private var pages: [BrowserTab] = []
  @ObservationIgnored private var active: BrowserTab?
  @ObservationIgnored private var previous: [TabInfo] = []

  override init() {
    let configuration = WKWebExtensionController.Configuration.nonPersistent()
    configuration.defaultWebsiteDataStore = dataStore(profile: "default")
    controller = WKWebExtensionController(configuration: configuration)
    super.init()
    controller.delegate = self
  }

  func configure(_ configuration: WKWebViewConfiguration) {
    configuration.webExtensionController = controller
  }

  func installed(_ chromeID: String) -> Bool { packages.contains { $0.chromeID == chromeID } }

  func inspect(_ source: Source) async throws -> Package {
    switch source {
    case .listing(let listing):
      let package = try await listing.fetch()
      return try await inspectChrome(package, at: listing.url, from: "Chrome Web Store")
    case .download(let file, let domain):
      return try await inspectChrome(ChromePackage.read(file), at: file, from: domain)
    case .file(let file):
      let url = file.resolvingSymlinksInPath().standardizedFileURL
      guard url.isFileURL else { throw Problem("Choose a local WebExtension folder, ZIP or CRX file.") }
      guard !packages.contains(where: { $0.id == url }) else { throw Problem("Already loaded in this window.") }
      let type = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
      if type.isDirectory != true {
        guard type.isRegularFile == true else { throw Problem("Choose an extension folder, ZIP or CRX file.") }
        // WebKit also accepts CRX bytes renamed to .zip. Check the actual file type first.
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let magic = try handle.read(upToCount: 4)
        if url.pathExtension.lowercased() == "crx" || magic == Data("Cr24".utf8) {
          return try await inspectChrome(ChromePackage.read(url), at: url, from: url.lastPathComponent)
        }
      }
      let manifest = try await WKWebExtension(resourceBaseURL: url)
      return Package(id: url, context: WKWebExtensionContext(for: manifest), source: url.lastPathComponent, chromeID: nil)
    }
  }

  private func inspectChrome(_ package: ChromePackage, at url: URL, from source: String) async throws -> Package {
    guard !installed(package.id) else { throw Problem("Already loaded in this window.") }
    try Task.checkCancellation()
    // Pass exactly the signed bytes to WebKit, which extracts the ZIP into its own directory.
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: folder) }
    let archive = folder.appending(path: "extension.zip")
    try package.archive.write(to: archive)
    let manifest = try await WKWebExtension(resourceBaseURL: archive)
    guard manifest.manifest["theme"] == nil, manifest.manifest["app"] == nil else {
      throw Problem("Choose a browser extension. Chrome themes and apps can’t run in Tower.")
    }
    let context = WKWebExtensionContext(for: manifest)
    context.uniqueIdentifier = package.id
    return Package(id: url, context: context, source: source, chromeID: package.id)
  }

  func load(_ candidate: Package, allowing site: WKWebExtension.MatchPattern?) throws {
    var package = candidate
    let context = package.context
    context.grantedPermissions = Dictionary(uniqueKeysWithValues:
      package.grants.map { ($0, Date.distantFuture) })
    package.sites = Set([site].compactMap { $0 })
    context.grantedPermissionMatchPatterns = grants(package)
    try controller.load(context)
    packages.append(package)
  }

  private func grants(_ package: Package) -> [WKWebExtension.MatchPattern: Date] {
    Dictionary(uniqueKeysWithValues: package.sites.map { ($0, .distantFuture) })
  }

  func setAccess(_ allowed: Bool, site: WKWebExtension.MatchPattern, for package: Package) {
    guard let index = packages.firstIndex(where: { $0.id == package.id }) else { return }
    let context = packages[index].context
    if allowed { packages[index].sites.insert(site) }
    else {
      packages[index].sites.remove(site)
      for page in pages { context.clearUserGesture(in: page) }
    }
    context.grantedPermissionMatchPatterns = grants(packages[index])
  }

  func remove(_ package: Package) throws {
    try controller.unload(package.context)
    packages.removeAll { $0.id == package.id }
  }

  func close() {
    for package in packages { try? controller.unload(package.context) }
    packages = []
    controller.delegate = nil
  }

  /** WebKit uses the views for URL, title, loading state and script injection.
   * Mirror the tab events for extensions listening on browser.tabs. */
  func update(_ browser: Browser, tabs: [TabInfo], selected: String?) {
    let last = pages
    if last.count != tabs.count {
      pages = tabs.compactMap { browser.tabs[$0.id] }
      for page in last where browser.tabs[page.id] == nil { controller.didCloseTab(page) }
      for page in pages where !last.contains(page) { controller.didOpenTab(page) }
    }
    let next = selected.flatMap { browser.tabs[$0] }
    if active !== next {
      let old = active
      active = next
      if let next { controller.didActivateTab(next, previousActiveTab: old) }
    }
    defer { previous = tabs }
    guard !packages.isEmpty else { return }
    for (before, now) in zip(previous, tabs) where before.id == now.id {
      guard let tab = browser.tabs[now.id] else { continue }
      var changes: WKWebExtension.TabChangedProperties = []
      if before.url != now.url { changes.insert(.URL) }
      if before.title != now.title { changes.insert(.title) }
      if before.loading != now.loading { changes.insert(.loading) }
      if !changes.isEmpty { controller.didChangeTabProperties(changes, for: tab) }
    }
  }

  func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { pages }
  func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { active }
  func webExtensionController(_ controller: WKWebExtensionController,
                              openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }
  func webExtensionController(_ controller: WKWebExtensionController,
                              focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }

  func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext,
                              completionHandler: @escaping (Error?) -> Void) {
    do {
      try BrowserOptions.show(context, on: active?.web.window)
      completionHandler(nil)
    } catch { completionHandler(error) }
  }

  func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                              for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
    guard let web = active?.web, web.window != nil, let popup = action.popupPopover else {
      return completionHandler(Problem("Open a page to use this extension."))
    }
    popup.behavior = .transient
    popup.show(relativeTo: NSRect(x: max(0, web.bounds.maxX - 115), y: 0, width: 1, height: 1),
               of: web, preferredEdge: .maxY)
    completionHandler(nil)
  }
}
