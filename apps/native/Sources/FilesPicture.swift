import ImageIO
import SwiftUI

/** Decode thumbnails from the exact bytes FilesDisk checked. The image viewer
 * never reopens a path or hands the checkout to a browser. */
enum FilesContent {
  case text(FilesText)
  case picture(FilesPicture)

  init(path: String, bytes: Data) throws {
    let ext = (path as NSString).pathExtension.lowercased()
    switch ext {
    case "jpg", "jpeg", "png", "webp", "heic", "avif", "tif", "tiff", "bmp", "gif":
      self = .picture(try FilesPicture(bytes))
    default: self = .text(try FilesText(bytes))
    }
  }

  var source: String {
    if case .text(let format) = self { return format.text }
    return ""
  }
}

struct FilesPicture {
  let image: CGImage
  let width, height: Int

  init(_ bytes: Data) throws {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 2400,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
          let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = metadata[kCGImagePropertyPixelWidth] as? Int,
          let h = metadata[kCGImagePropertyPixelHeight] as? Int,
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      throw FilesFailure("Can’t decode this image. Reveal it in Finder to inspect it.")
    }
    image = thumbnail
    width = w
    height = h
  }
}

struct FilesImageViewer: View {
  let document: FilesDocument
  let picture: FilesPicture
  @Environment(\.colorScheme) private var scheme
  @State private var zoom: CGFloat = 0
  private static let checkers = Image(nsImage: NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
    NSColor.gray.withAlphaComponent(0.14).setFill()
    NSRect(x: 0, y: 0, width: 10, height: 10).fill()
    NSRect(x: 10, y: 10, width: 10, height: 10).fill()
    return true
  })

  private var size: String {
    ByteCountFormatter.string(fromByteCount: Int64(document.snapshot.bytes.count), countStyle: .file)
  }

  var body: some View {
    GeometryReader { geometry in
      let w = CGFloat(picture.image.width), h = CGFloat(picture.image.height)
      let width = max(1, geometry.size.width), height = max(1, geometry.size.height - 28)
      let fit = max(0.01, min(1, (width - 48) / w, (height - 48) / h))
      let scale = zoom == 0 ? fit : zoom
      VStack(spacing: 0) {
        ScrollView([.vertical, .horizontal]) {
          Image(decorative: picture.image, scale: 1).resizable()
            .frame(width: w * scale, height: h * scale)
            .background {
              Rectangle().fill(ImagePaint(image: Self.checkers))
            }
            .overlay { Rectangle().strokeBorder(scheme.codeRule) }
            .onTapGesture(count: 2) { zoom = zoom == 0 ? 1 : 0 }
            .padding(24).frame(minWidth: width, minHeight: height)
        }
        SourceRule()
        HStack(spacing: 6) {
          Text("\(picture.width) × \(picture.height) px").lineLimit(1)
          if width > 400 { Text(size) }
          Spacer(minLength: 0)
          SourceButton(symbol: "minus", title: "Zoom out") { zoom = max(0.05, scale / 1.3) }
          Button(zoom == 0 ? "Fit" : "\(Int(scale * 100))%") { zoom = zoom == 0 ? 1 : 0 }
            .buttonStyle(.plain).frame(minWidth: 38).help("Toggle fit and actual preview size")
          SourceButton(symbol: "plus", title: "Zoom in") { zoom = min(4, scale * 1.3) }
        }.font(.system(size: 11)).foregroundStyle(scheme.muted).monospacedDigit()
          .padding(.horizontal, 10).frame(height: 27).background(scheme.codeBar)
      }
    }
  }
}
