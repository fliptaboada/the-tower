import Foundation

/** Only recognize a public detail page. A tab can suggest a package, never install it.
 * No update request is sent until the user clicks the native Add to Tower button. */
struct ChromeListing: Equatable {
  static let store = URL(string: "https://chromewebstore.google.com/")!
  let id: String
  var url: URL { Self.store.appending(path: "detail/" + id) }

  init?(_ address: String) {
    guard let page = URLComponents(string: address), page.scheme?.lowercased() == "https",
          page.user == nil, page.password == nil, page.port == nil || page.port == 443 else { return nil }
    let path = page.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
    let prefix: [Substring]
    switch page.percentEncodedHost?.lowercased() {
    case "chromewebstore.google.com": prefix = ["", "detail"]
    case "chrome.google.com": prefix = ["", "webstore", "detail"]
    default: return nil
    }
    let parts = path.dropLast(path.last == "" ? 1 : 0)
    guard parts.starts(with: prefix), (1...2).contains(parts.count - prefix.count),
          !parts[prefix.count].isEmpty, let tail = parts.last,
          tail.utf8.count == 32, tail.utf8.allSatisfy({ (97...112).contains($0) }) else { return nil }
    id = String(tail)
  }

  func fetch() async throws -> ChromePackage {
    // The Store update endpoint uses prodversion to select a CRX build. WebKit
    // compatibility is assessed separately, using the manifest after verification.
    let request = URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0.0.0&acceptformat=crx3&x=id%3D\(id)%26installsource%3Dondemand%26uc")!
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 60
    let session = URLSession(configuration: config, delegate: StoreTransfer(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (file, response) = try await session.download(from: request)
    defer { try? FileManager.default.removeItem(at: file) }
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw Problem("The Chrome Web Store didn’t offer a download for this extension. Try a CRX file from its publisher.")
    }
    let package = try ChromePackage.read(file)
    guard package.storeSigned, package.id == id else {
      throw Problem("The extension signature doesn’t match this Chrome Web Store listing.")
    }
    return package
  }
}

private final class StoreTransfer: NSObject, URLSessionDownloadDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    guard let url = request.url, url.scheme == "https", url.user == nil, url.password == nil,
          url.port == nil || url.port == 443,
          ["clients2.googleusercontent.com", "clients2.google.com"].contains(url.host) else {
      return completionHandler(nil)
    }
    completionHandler(request)
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                  totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    if max(totalBytesWritten, totalBytesExpectedToWrite) > ChromePackage.limit { downloadTask.cancel() }
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
