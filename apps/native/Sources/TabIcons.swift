import AppKit
import Observation
import WebKit

/** Read icons in the page's own WebKit process. Its URL resolution, cache, CSP and
 * cross-origin rules still apply. A pin that hasn't been visited makes no requests. */
@MainActor @Observable
final class TabIcons: NSObject, WKScriptMessageHandler {
  private weak var browser: Browser?
  private var images: [String: (page: String, image: NSImage)] = [:]
  private let visited = NSCache<NSString, NSImage>()

  init(_ browser: Browser) {
    self.browser = browser
    visited.countLimit = 64
  }

  func configure(_ configuration: WKWebViewConfiguration) {
    let content = configuration.userContentController
    content.add(self, contentWorld: .defaultClient, name: "tabIcon")
    content.addUserScript(WKUserScript(source: Self.readIcon, injectionTime: .atDocumentEnd,
                                       forMainFrameOnly: true, in: .defaultClient))
  }

  func changed(_ tabs: [TabInfo]) {
    guard !images.isEmpty else { return }
    for id in images.keys where !tabs.contains(where: { $0.id == id }) { images[id] = nil }
  }

  /** Section jumps can update WebKit's URL before or after the page reports its icon. */
  private func document(_ address: String) -> String {
    guard let hash = address.firstIndex(of: "#") else { return address }
    return String(address[..<hash])
  }

  func icon(_ tab: TabInfo?, pin: TabPin? = nil) -> NSImage? {
    if let tab {
      let key = document(tab.url)
      if let saved = images[tab.id], saved.page == key { return saved.image }
      return visited.object(forKey: key as NSString)
    }
    return pin.flatMap { visited.object(forKey: document($0.url) as NSString) }
  }

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.frameInfo.isMainFrame, let web = message.webView, let tab = browser?.tab(of: web),
          let current = web.url, current.host != nil,
          let body = message.body as? [String: String], let address = body["page"],
          let encoded = body["png"], encoded.utf8.count <= 32_768 else { return }
    let page = document(address)
    guard page == document(current.absoluteString) else { return }
    if encoded.isEmpty {
      images[tab.id] = nil
      visited.removeObject(forKey: page as NSString)
      return
    }
    guard let data = Data(base64Encoded: encoded), let image = NSImage(data: data) else { return }
    image.size = NSSize(width: 18, height: 18)
    images[tab.id] = (page, image)
    visited.setObject(image, forKey: page as NSString)
  }

  // All image formats WebKit can draw (including SVG and ICO) cross as a tiny PNG.
  // Sites can change their icon after load, for instance to display an unread dot.
  private static let readIcon = """
  (() => {
    if (!['http:', 'https:'].includes(location.protocol)) return
    let previous, generation = 0, timer, saved = '', page
    function publish(png) {
      page = location.href
      saved = png
      webkit.messageHandlers.tabIcon.postMessage({page, png})
    }
    async function read() {
      const links = [...document.querySelectorAll('link[rel~="icon" i], link[rel~="apple-touch-icon" i]')]
        .filter(link => link.href && (!link.media || matchMedia(link.media).matches))
        .sort((a, b) => Number(a.rel.includes('apple-touch')) - Number(b.rel.includes('apple-touch')))
      const urls = [...new Set(links.map(link => link.href))].slice(0, 5)
      urls.push(new URL('/favicon.ico', location.href).href)
      const signature = JSON.stringify(urls)
      if (previous === signature) {
        if (page !== location.href) publish(saved)
        return
      }
      previous = signature
      const revision = ++generation
      let png = ''
      for (const url of urls) {
        if (revision !== generation) return
        if (!/^(https?:|data:image[/]|blob:)/i.test(url)) continue
        try {
          const image = new Image()
          image.referrerPolicy = 'no-referrer'
          image.crossOrigin = 'anonymous'
          image.src = url
          await image.decode()
          const canvas = document.createElement('canvas')
          canvas.width = canvas.height = 48
          const scale = 48 / Math.max(image.naturalWidth, image.naturalHeight)
          const w = image.naturalWidth * scale, h = image.naturalHeight * scale
          canvas.getContext('2d').drawImage(image, (48-w)/2, (48-h)/2, w, h)
          png = canvas.toDataURL().split(',')[1]
          break
        } catch {}
      }
      if (revision === generation) publish(png)
    }
    read()
    // A page restored from WebKit's history cache skips document-end scripts.
    addEventListener('pageshow', event => { if (event.persisted) publish(saved) })
    addEventListener('popstate', read)
    window.navigation?.addEventListener('currententrychange', read)
    matchMedia('(prefers-color-scheme: dark)').addEventListener('change', read)
    if (document.head) new MutationObserver(() => {
      clearTimeout(timer)
      timer = setTimeout(read, 75)
    }).observe(document.head, {childList: true, subtree: true, attributeFilter: ['rel', 'href', 'media']})
  })()
  """
}
