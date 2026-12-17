import Observation
import SwiftUI
import WebKit

/** A tree view's render export: its module's URL at the tower, the export and the extension it is of. */
struct TreeSource: Decodable, Hashable {
  let module, export, cap: String
}

/** A part of a tree, as `/lib/view.js`'s Part describes it. */
indirect enum TreePart: Decodable, Equatable {
  case stack(axis: String?, gap: String?, align: String?, children: [TreePart])
  case box(children: [TreePart], pressable: Bool)
  case text(String, style: String?)
  case badge(String, tone: String?)
  case button(label: String, primary: Bool, disabled: Bool)
  case field(name: String, value: String, placeholder: String?)
  case toggle(label: String, on: Bool)
  case progress(Double, label: String?)
  case divider

  private enum Key: String, CodingKey {
    case t, axis, gap, align, act, children, text, style, tone, label, primary, disabled, name, value, placeholder, on
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    switch try c.decode(String.self, forKey: .t) {
    case "stack":
      self = .stack(axis: try c.decodeIfPresent(String.self, forKey: .axis), gap: try c.decodeIfPresent(String.self, forKey: .gap),
                    align: try c.decodeIfPresent(String.self, forKey: .align), children: try c.decode([TreePart].self, forKey: .children))
    case "box": self = .box(children: try c.decode([TreePart].self, forKey: .children), pressable: c.contains(.act))
    case "text": self = .text(try c.decode(String.self, forKey: .text), style: try c.decodeIfPresent(String.self, forKey: .style))
    case "badge": self = .badge(try c.decode(String.self, forKey: .text), tone: try c.decodeIfPresent(String.self, forKey: .tone))
    case "button":
      self = .button(label: try c.decode(String.self, forKey: .label), primary: try c.decode(Bool.self, forKey: .primary),
                     disabled: try c.decode(Bool.self, forKey: .disabled))
    case "field":
      self = .field(name: try c.decode(String.self, forKey: .name), value: try c.decode(String.self, forKey: .value),
                    placeholder: try c.decodeIfPresent(String.self, forKey: .placeholder))
    case "toggle": self = .toggle(label: try c.decode(String.self, forKey: .label), on: try c.decode(Bool.self, forKey: .on))
    case "progress": self = .progress(try c.decode(Double.self, forKey: .value), label: try c.decodeIfPresent(String.self, forKey: .label))
    case "divider": self = .divider
    case let t: throw DecodingError.dataCorruptedError(forKey: .t, in: c, debugDescription: "No part \(t): the tree runner checks every part")
    }
  }
}

/** What a tree view shows, as the host tells it (`TreeDrawn` in `/lib/view.js`). */
enum TreeDrawn: Equatable {
  case tree(TreePart, failed: String?)
  case problem(String)
  case gone
}

/** Tree views run in a hidden page at the tower's origin (`hostTrees`), which imports their modules and follows the
 * board; native draws the trees it is told, and hands it back what the viewer does. One per tower. */
@MainActor @Observable
final class TreeHost: NSObject {
  private static weak var shared: TreeHost?
  private let home: URL
  @ObservationIgnored private let page: WKWebView
  @ObservationIgnored private var ready = false
  @ObservationIgnored private var mounted: [String: (TreeSource, String)] = [:]
  private(set) var drawn: [String: TreeDrawn] = [:]
  /** Shows a subject a press asked for (a `display` act), by key: the window that draws the trees sets it. */
  @ObservationIgnored var display: (String) -> Void = { _ in }

  static func at(_ home: URL) -> TreeHost {
    if let shared, shared.home == home { return shared }
    let host = TreeHost(home)
    shared = host
    return host
  }

  private final class Listener: NSObject, WKScriptMessageHandler {
    weak var host: TreeHost?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
      guard let json = message.body as? String else { return }
      host?.heard(json)
    }
  }

  private init(_ home: URL) {
    self.home = home
    let config = WKWebViewConfiguration()
    config.preferences.inactiveSchedulingPolicy = .none
    let listener = Listener()
    config.userContentController.add(listener, name: "trees")
    page = WKWebView(frame: .zero, configuration: config)
    super.init()
    listener.host = self
    load()
  }

  private func load() {
    ready = false
    page.loadHTMLString("""
      <!doctype html><meta charset="utf-8">
      <script src="/tower.js"></script>
      <script type="module">
        const post = value => webkit.messageHandlers.trees.postMessage(JSON.stringify(value))
        const { hostTrees } = await import('/lib/view.js')
        const trees = hostTrees(tower, (id, drawn) => post({ id, drawn }), subject => post({ display: subject }))
        window.treeMount = (id, tree) => trees.mount(id, tree)
        window.treeEvent = (id, path, event) => trees.event(id, path, event)
        window.treeClose = id => trees.close(id)
        post({ ready: true })
      </script>
      """, baseURL: home)
  }

  private struct Heard: Decodable {
    let ready: Bool?
    let display: String?
    let id: String?
    let drawn: Drawn?
    struct Drawn: Decodable {
      let tree: TreePart?
      let failed, problem: String?
      let gone: Bool?
    }
  }

  private func heard(_ json: String) {
    let message = try! JSONDecoder().decode(Heard.self, from: Data(json.utf8))
    if message.ready == true {
      ready = true
      for (id, (source, subject)) in mounted { send(id, source, subject) }
      return
    }
    if let key = message.display { return display(key) }
    guard let id = message.id, let d = message.drawn, mounted[id] != nil else { return }
    if let tree = d.tree { drawn[id] = .tree(tree, failed: d.failed) }
    else if let problem = d.problem { drawn[id] = .problem(problem) }
    else { drawn[id] = .gone }
  }

  /** Runs `script` in the page; what it throws (a module that fails to load) is the view's problem. */
  private func run(_ id: String, _ script: String, _ arguments: [String: Any]) {
    Task {
      do { _ = try await page.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page) }
      catch { if mounted[id] != nil { drawn[id] = .problem(error.localizedDescription) } }
    }
  }

  private func send(_ id: String, _ source: TreeSource, _ subject: String) {
    run(id, "return await treeMount(id, tree)", [
      "id": id, "tree": ["module": source.module, "export": source.export, "cap": source.cap, "subject": subject],
    ])
  }

  /** Runs `source` on `subject` (a key) under `id`, until `close`. */
  func mount(_ id: String, _ source: TreeSource, subject: String) {
    guard mounted[id].map({ $0 != source || $1 != subject }) ?? true else { return }
    mounted[id] = (source, subject)
    if ready { send(id, source, subject) }
  }

  func close(_ id: String) {
    mounted[id] = nil
    drawn[id] = nil
    if ready { run(id, "treeClose(id)", ["id": id]) }
  }

  /** What the viewer did to the part at `path`: `{ t: 'press' }`, `{ t: 'type', text }`, `{ t: 'submit' }` or `{ t: 'flip' }`. */
  func event(_ id: String, _ path: String, _ event: [String: String]) {
    run(id, "return await treeEvent(id, path, event)", ["id": id, "path": path, "event": event])
  }
}

/** A tree view drawn with native controls. */
struct TreeView: View {
  let host: TreeHost
  let id: String
  let source: TreeSource
  let subject: String

  var body: some View {
    ScrollView {
      TreeContent(host: host, id: id, source: source, subject: subject, spacing: 10, loading: true)
        .padding(18)
    }
  }
}

/** A tree view in a row (`card.widget`): small controls, no scroll and nothing while it loads, so the row doesn't jump.
 * A press on a control acts; one on its text or gaps reaches the row around it. */
struct TreeRow: View {
  let host: TreeHost
  let id: String
  let source: TreeSource
  let subject: String

  var body: some View {
    TreeContent(host: host, id: id, source: source, subject: subject, spacing: 4, loading: false)
      .font(.system(size: 11))
      .controlSize(.small)
  }
}

/** What a tree view shows, mounted while it is on screen: its tree, a failed call above it, or why it can't draw. */
private struct TreeContent: View {
  let host: TreeHost
  let id: String
  let source: TreeSource
  let subject: String
  let spacing: CGFloat
  let loading: Bool

  var body: some View {
    Group {
      switch host.drawn[id] {
      case .tree(let tree, let failed)?:
        VStack(alignment: .leading, spacing: spacing) {
          if let failed { Text(failed).foregroundStyle(.red).font(.callout.monospaced()).lineLimit(3) }
          TreePartView(part: tree, path: "", emit: { path, e in host.event(id, path, e) })
        }
      case .problem(let problem)?:
        Text("This view’s render failed: \(problem)").foregroundStyle(.red).font(.callout.monospaced()).textSelection(.enabled)
      case .gone?: Text("This worker left the board.").foregroundStyle(.secondary)
      // Something stays on screen while it loads, else nothing is there to run the mount below.
      case nil: if loading { ProgressView().controlSize(.small) } else { Color.clear.frame(height: 0) }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .task(id: "\(id) \(source.module) \(subject)") { host.mount(id, source, subject: subject) }
    .onDisappear { host.close(id) }
  }
}

private struct TreePartView: View {
  let part: TreePart
  let path: String
  let emit: (String, [String: String]) -> Void
  @Environment(\.colorScheme) private var scheme

  private func child(_ n: Int) -> String { path.isEmpty ? String(n) : "\(path).\(n)" }

  var body: some View {
    switch part {
    case .stack(let axis, let gap, let align, let children):
      let space: CGFloat = gap == "s" ? 4 : gap == "l" ? 18 : 10
      if axis == "h" {
        HStack(alignment: align == "start" ? .top : align == "end" ? .bottom : .center, spacing: space) {
          ForEach(Array(children.enumerated()), id: \.offset) { n, c in TreePartView(part: c, path: child(n), emit: emit) }
        }
      } else {
        VStack(alignment: align == "center" ? .center : align == "end" ? .trailing : .leading, spacing: space) {
          ForEach(Array(children.enumerated()), id: \.offset) { n, c in TreePartView(part: c, path: child(n), emit: emit) }
        }
      }
    case .box(let children, let pressable):
      TreeBox(pressable: pressable, press: { emit(path, ["t": "press"]) }) {
        ForEach(Array(children.enumerated()), id: \.offset) { n, c in TreePartView(part: c, path: child(n), emit: emit) }
      }
    case .text(let text, let style):
      switch style {
      case "heading": Text(text).font(.title3.weight(.semibold))
      case "muted": Text(text).foregroundStyle(scheme.muted).textSelection(.enabled)
      case "mono": Text(text).font(.callout.monospaced()).textSelection(.enabled)
      default: Text(text)
      }
    case .badge(let text, let tone):
      Text(text).font(.caption.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 2)
        .foregroundStyle(tone.map { _ in Color.white } ?? Color.primary)
        .background(toneColor(tone), in: Capsule())
    case .button(let label, let primary, let disabled):
      if primary {
        Button(label) { emit(path, ["t": "press"]) }.buttonStyle(.borderedProminent).disabled(disabled)
      } else {
        Button(label) { emit(path, ["t": "press"]) }.disabled(disabled)
      }
    case .field(_, let value, let placeholder):
      TreeField(value: value, placeholder: placeholder ?? "",
                typed: { emit(path, ["t": "type", "text": $0]) }, submit: { emit(path, ["t": "submit"]) })
    case .toggle(let label, let on):
      Toggle(label, isOn: Binding(get: { on }, set: { _ in emit(path, ["t": "flip"]) }))
    case .progress(let value, let label):
      VStack(alignment: .leading, spacing: 3) {
        if let label { Text(label).font(.caption).foregroundStyle(scheme.muted) }
        ProgressView(value: value).tint(scheme.accent)
      }
    case .divider:
      Divider()
    }
  }

  private func toneColor(_ tone: String?) -> Color {
    if let tone, tone != "neutral", let themed = ThemePalette.shared.color(tone, scheme) { return themed }
    return switch tone {
    case "needs": Color(rgb: 0xd4413b)
    case "offered": scheme.accent
    case "working": Color(rgb: 0xc77b0e)
    case "ready": Color(rgb: 0x3d8b57)
    case "broken": Color(rgb: 0x9b2a22)
    default: Color.primary.opacity(0.1)
    }
  }
}

/** A framed panel holding its parts down; with acts, a press on it (not on a control inside) acts. */
private struct TreeBox<Content: View>: View {
  let pressable: Bool
  let press: () -> Void
  @ViewBuilder let content: () -> Content
  @State private var hovered = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let fill = ThemePalette.shared.color("panel2", scheme) ?? Color.primary.opacity(0.05)
    let box = VStack(alignment: .leading, spacing: 4, content: content)
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(fill, in: RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(pressable && hovered ? 0.22 : 0.09))
      }
    if pressable {
      box.contentShape(RoundedRectangle(cornerRadius: 8))
        .onTapGesture(perform: press)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press() }
    } else {
      box
    }
  }
}

/** A field kept as typed while its tree draws again: the tree's value takes over only when it differs from what was typed
 * (an act that cleared it). */
private struct TreeField: View {
  let value: String
  let placeholder: String
  let typed: (String) -> Void
  let submit: () -> Void
  @State private var text = ""

  var body: some View {
    TextField(placeholder, text: $text)
      .textFieldStyle(.roundedBorder).frame(minWidth: 180)
      .onAppear { text = value }
      .onChange(of: value) { _, next in if next != text { text = next } }
      .onChange(of: text) { _, next in if next != value { typed(next) } }
      .onSubmit(submit)
  }
}
