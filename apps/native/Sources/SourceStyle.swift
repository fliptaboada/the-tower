import SwiftUI

// One surface for the diff and the editor. Keep the outlines and the two sets
// of controls at the same scale when the views are placed next to each other.
extension ColorScheme {
  private var theme: ThemePalette { .shared }
  var codeCanvas: Color { theme.color("panel", self) ?? Color(rgb: self == .dark ? 0x17191e : 0xffffff) }
  var codeBar: Color { theme.color("panel2", self) ?? Color(rgb: self == .dark ? 0x1d1f24 : 0xf7f8fa) }
  var codeTree: Color { theme.color("sunk", self) ?? Color(rgb: self == .dark ? 0x191b20 : 0xeff1f5) }
  var codeRule: Color { theme.color("line", self) ?? Color.primary.opacity(self == .dark ? 0.085 : 0.12) }
  var addedInk: Color { theme.color("added", self) ?? Color(rgb: self == .dark ? 0x72dba2 : 0x137648) }
  var deletedInk: Color { theme.color("removed", self) ?? Color(rgb: self == .dark ? 0xff918c : 0xb63136) }
  var modifiedInk: Color { theme.color("workingText", self) ?? Color(rgb: self == .dark ? 0xf3bc70 : 0x905309) }
  func markInk(_ mark: String) -> Color {
    switch mark {
    case "A", "U": addedInk
    case "D", "C": deletedInk
    case "R": link
    default: modifiedInk
    }
  }
}

struct SourceIcon: View {
  let path: String
  @Environment(\.colorScheme) private var scheme
  private var ext: String { (path as NSString).pathExtension.lowercased() }
  private var style: (String, UInt32, UInt32) {
    switch ext {
    case "ts", "tsx": ("TS", 0x77b8ff, 0x1767bb)
    case "js", "mjs", "cjs", "jsx": ("JS", 0xf6d376, 0x886210)
    case "swift": ("swift", 0xff9264, 0xaf3a13)
    case "py": ("Py", 0x89c4f6, 0x216499)
    case "rs": ("Rs", 0xf4aa86, 0x944a23)
    case "go": ("Go", 0x68d6e0, 0x026c78)
    case "md", "mdx", "markdown": ("doc.text", 0x8eb5eb, 0x4a699e)
    case "html", "htm", "xml", "vue": ("chevron.left.forwardslash.chevron.right", 0xf79473, 0xb54322)
    case "css", "scss", "less": ("number", 0xc6a5ff, 0x6844b1)
    case "png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "heic": ("photo", 0xd6a3fa, 0x79419e)
    case "json", "jsonc", "yml", "yaml", "toml", "plist": ("curlybraces", 0xedd378, 0x816200)
    case "sh", "zsh", "bash": ("terminal", 0x80d5b6, 0x186950)
    case "rb": ("diamond.fill", 0xfb8586, 0xb22d3b)
    case "c", "cpp", "h", "hpp", "m", "mm", "java", "kt": ("chevron.left.forwardslash.chevron.right", 0x8db8ff, 0x2263b1)
    default: ((path as NSString).lastPathComponent.hasPrefix(".git") ? "arrow.triangle.branch" : "doc", 0xabb1bc, 0x5b6474)
    }
  }
  var body: some View {
    let (icon, dark, light) = style
    Group {
      if icon.count == 2 { Text(icon).font(.system(size: 10, weight: .heavy, design: .rounded)) }
      else { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
    }.frame(width: 16, height: 16).foregroundStyle(Color(rgb: scheme == .dark ? dark : light))
      .accessibilityHidden(true)
  }
}

struct SourceButton: View {
  let symbol: String
  let title: String
  var selected = false
  var action: () -> Void
  @State private var hover = false
  @Environment(\.colorScheme) private var scheme
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 12, weight: .medium))
        .foregroundStyle(selected ? scheme.link : hover ? .primary : scheme.muted)
        .frame(width: 26, height: 25)
        .background(selected ? scheme.accentWash : Color.primary.opacity(hover ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).opacity(enabled ? 1 : 0.42)
      .onHover { hover = $0 }.help(title).accessibilityLabel(title)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct SourceSelection: ViewModifier {
  let selected: Bool
  @Environment(\.colorScheme) private var scheme
  @State private var hovered = false
  func body(content: Content) -> some View {
    content
      .background(selected ? scheme.accentWash : Color.primary.opacity(hovered ? 0.064 : 0),
                  in: RoundedRectangle(cornerRadius: 5))
      .contentShape(Rectangle()).onHover { hovered = $0 }
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct SourceSearch: View {
  @Binding var query: String
  let label: String
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(label, text: $query).textFieldStyle(.plain)
        .onExitCommand { query = "" }.accessibilityLabel(label)
      if !query.isEmpty {
        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
          .buttonStyle(.plain).accessibilityLabel("Clear search")
      }
    }.font(.system(size: 12)).padding(.horizontal, 8).frame(height: 26)
      .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
  }
}

struct SourceEmpty: View {
  let symbol: String
  let title: String
  let detail: String
  var body: some View {
    VStack(spacing: 9) {
      Image(systemName: symbol).font(.system(size: 27, weight: .light)).foregroundStyle(.secondary)
      Text(title).font(.system(size: 14, weight: .semibold))
      Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        .multilineTextAlignment(.center).lineSpacing(2).frame(maxWidth: 285)
    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct SourceRule: View {
  @Environment(\.colorScheme) private var scheme
  var body: some View { Rectangle().fill(scheme.codeRule).frame(height: 1) }
}

struct SourceTotals: View {
  let added, removed: Int
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    HStack(spacing: 6) {
      Text("+\(added)").foregroundStyle(scheme.addedInk)
      Text("−\(removed)").foregroundStyle(scheme.deletedInk)
    }.font(.system(size: 11.5, weight: .medium, design: .monospaced)).fixedSize()
      .accessibilityElement(children: .ignore).accessibilityLabel("\(added) added, \(removed) removed")
  }
}

enum SourceClipboard {
  static func copy(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
  }
}

struct SourceFolderLabel: View {
  let name: String
  let expanded: Bool
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: expanded ? "chevron.down" : "chevron.right")
        .font(.system(size: 9, weight: .semibold)).foregroundStyle(scheme.muted).frame(width: 11)
      Image(systemName: "folder.fill").font(.system(size: 13)).foregroundStyle(scheme.link).frame(width: 16)
      Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
    }
  }
}

struct SourcePath: View {
  let path: String
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    let parent = (path as NSString).deletingLastPathComponent
    HStack(spacing: 6) {
      if !parent.isEmpty {
        Text(parent.replacingOccurrences(of: "/", with: "  ›  ")).foregroundStyle(scheme.muted)
          .truncationMode(.head)
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
      }
      SourceIcon(path: path)
      Text((path as NSString).lastPathComponent).fontWeight(.semibold).truncationMode(.middle).layoutPriority(1)
    }.lineLimit(1).font(.system(size: 12)).help(path)
  }
}

struct SourceMessage: View {
  let message: String
  let actionName: String
  let action: () -> Void
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      Text(message).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      Button(actionName, action: action).controlSize(.small)
    }.padding(.horizontal, 12).padding(.vertical, 7).background(Color.orange.opacity(0.085))
  }
}

struct SourcePanel<Sidebar: View, Detail: View>: View {
  @Binding var width: CGFloat
  let visible: Bool
  let available: CGFloat
  @ViewBuilder let sidebar: () -> Sidebar
  @ViewBuilder let detail: () -> Detail
  var body: some View {
    let maxWidth = min(400, available * 0.48)
    let actual = min(width, maxWidth)
    HStack(spacing: 0) {
      if visible {
        sidebar().frame(width: actual).clipped()
        ResizeHandle(width: actual, reset: 242) { width = min(maxWidth, max(178, $0)) }
          .frame(width: 7).padding(.horizontal, -3).zIndex(1)
      }
      detail().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
    }
  }
}

struct SourceAction: View {
  let title: String
  let symbol: String
  var selected = false
  var action: () -> Void
  @Environment(\.colorScheme) private var scheme
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: symbol).font(.system(size: 12))
        Text(title).lineLimit(1).font(.system(size: 11.5, weight: .medium))
      }.fixedSize().padding(.horizontal, 8).frame(height: 24)
        .foregroundStyle(selected ? scheme.addedInk : scheme.muted)
        .background((selected ? scheme.addedInk : Color.primary).opacity(hover ? 0.14 : selected ? 0.09 : 0.05),
                    in: RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { hover = $0 }
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
