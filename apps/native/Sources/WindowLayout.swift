import SwiftUI

/**
 * The window as a layout (decision `window-layouts`): the layouts extension's `native` setting names an item of the
 * `layouts` collection, and the window draws its tree in place of its own frame. The core checks the file as every
 * renderer does and resolves each pane on the board; this draws what it answers. A file that fails keeps the last good
 * one drawn, its problem said above it; with none drawn yet, the window keeps its own frame.
 */
struct WindowLayoutState: Equatable {
  /** The file as read last, and which item and save it is. */
  var read: Read?
  /** The last layout that passed its check, as drawn for the board and the worker shown now. */
  var drawn: DrawnLayout.Drawn?
  /** What is wrong with the layout named now, said above the window. */
  var problem: String?
  /** Where the drawn sidebar ends, from the window's left, while it stands at the window's left: the header lines up
   * with it as it does with the window's own sidebar. */
  var sidebarEdge: CGFloat?

  struct Read: Equatable {
    let id: String
    let modifiedAt: Double
    let text: String
  }
}

/** What the core answers for a layout: the tree as native draws it, or what is wrong with the file. */
struct DrawnLayout: Decodable, Equatable {
  let problem: String?
  let title: String?
  let root: LayoutNode?

  struct Drawn: Equatable {
    let title: String
    let root: LayoutNode
  }
}

/** A node of a drawn layout: a row or a column sharing its room by weights, a stack of tabs, or a pane. */
indirect enum LayoutNode: Decodable, Equatable {
  case line(Axis, sizes: [Double], children: [LayoutNode])
  case stack(open: Int, children: [LayoutNode])
  case part(String)
  case pane(LayoutPane)

  private enum Keys: String, CodingKey { case t, sizes, children, open, id }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .t) {
    case "row": self = .line(.horizontal, sizes: try c.decode([Double].self, forKey: .sizes), children: try c.decode([LayoutNode].self, forKey: .children))
    case "column": self = .line(.vertical, sizes: try c.decode([Double].self, forKey: .sizes), children: try c.decode([LayoutNode].self, forKey: .children))
    case "stack": self = .stack(open: try c.decode(Int.self, forKey: .open), children: try c.decode([LayoutNode].self, forKey: .children))
    case "part": self = .part(try c.decode(String.self, forKey: .id))
    default: self = .pane(try LayoutPane(from: decoder))
    }
  }

  var label: String {
    switch self {
    case .part(let id): id == "main" ? "Main" : id == "sidebar" ? "Sidebar" : id
    case .pane(let pane): pane.label
    case .line, .stack: ""
    }
  }
}

/** A view pane: a tree view on `subject`, a worker's view the Tower page draws, or why it shows nothing. */
struct LayoutPane: Decodable, Equatable {
  let label: String
  let subject: String?
  let tree: TreeSource?
  let worker: String?
  let view: String?
  let why: String?
}

/** What the window's layout task follows: the named layout, the board its panes are resolved on, and the worker shown. */
struct LayoutWatch: Equatable {
  let named: Board.NamedLayout?
  let board: Board?
  let worker: String?
}

extension Workspace {
  /**
   * Reads the named layout's file again when the setting or the file changes, then draws it on the board and the worker
   * shown now: the window's task, keyed on all of them.
   */
  func followWindowLayout() async {
    guard let named = board?.windowLayout else {
      if windowLayout != WindowLayoutState() { windowLayout = WindowLayoutState() }
      return
    }
    guard let modifiedAt = named.modifiedAt else {
      windowLayout.problem = "No layout \(named.id) in the layouts collection: the layouts extension’s native setting names one of its items."
      return
    }
    do {
      if windowLayout.read.map({ $0.id != named.id || $0.modifiedAt != modifiedAt }) ?? true, let tower {
        let text = try await tower.text("collection/_tower/layouts/\(named.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? named.id)")
        windowLayout.read = .init(id: named.id, modifiedAt: modifiedAt, text: text)
      }
      guard let read = windowLayout.read else { return }
      let answer = try await drawnLayout(read.id, read.text)
      if let title = answer.title, let root = answer.root {
        windowLayout.drawn = .init(title: title, root: root)
        windowLayout.problem = nil
      } else {
        windowLayout.problem = answer.problem
      }
    } catch is CancellationError {
    } catch {
      windowLayout.problem = "The layout \(named.id): \(error.localizedDescription)"
    }
  }
}

/** The window's frame drawn from a layout: each node in turn, the parts given by the window. */
struct LayoutFrame<Sidebar: View, Main: View>: View {
  let space: Workspace
  let tower: Tower
  let node: LayoutNode
  var path = ""
  @ViewBuilder let sidebar: () -> Sidebar
  @ViewBuilder let main: () -> Main
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    switch node {
    case .line(let axis, let sizes, let children):
      GeometryReader { size in
        let total = sizes.reduce(0, +)
        let room = (axis == .horizontal ? size.size.width : size.size.height) - CGFloat(children.count - 1)
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
          ForEach(Array(children.enumerated()), id: \.offset) { n, child in
            let share = room * CGFloat(sizes[n] / total)
            frame(child, n)
              .frame(width: axis == .horizontal ? share : nil, height: axis == .vertical ? share : nil)
            if n < children.count - 1 { Divider() }
          }
        }
      }
    case .stack(let open, let children):
      LayoutStack(space: space, tower: tower, open: open, children: children, path: path, sidebar: sidebar, main: main)
    case .part(let id):
      switch id {
      case "sidebar":
        sidebar().background {
          // The header lines up with a sidebar at the window's left edge, past the dock.
          GeometryReader { g in
            let frame = g.frame(in: .global)
            Color.clear.preference(key: LayoutSidebarEdge.self, value: frame.minX <= space.dockWidth + 1 ? frame.maxX : nil)
          }
        }
      case "main": main()
      default: unavailable(id, "Tower Native has no part \(id): its parts are sidebar and main.")
      }
    case .pane(let pane):
      if let tree = pane.tree, let subject = pane.subject {
        TreeView(host: TreeHost.at(tower.home), id: "layout/\(path)", source: tree, subject: subject)
          .background(scheme.panel, ignoresSafeAreaEdges: [])
      } else if let worker = pane.worker, let view = pane.view {
        WebPane(space: space, tower: tower, page: .worker(Pane(worker, view), excluding: []), focused: false, token: space.focusToken)
      } else {
        unavailable(pane.label, pane.why ?? "")
      }
    }
  }

  private func frame(_ child: LayoutNode, _ n: Int) -> LayoutFrame {
    LayoutFrame(space: space, tower: tower, node: child, path: path.isEmpty ? "\(n)" : "\(path).\(n)", sidebar: sidebar, main: main)
  }

  private func unavailable(_ label: String, _ why: String) -> some View {
    ContentUnavailableView(label, systemImage: "rectangle.dashed", description: Text(why))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/** The right edge of the drawn sidebar standing at the window's left, from the window's left edge. */
struct LayoutSidebarEdge: PreferenceKey {
  static let defaultValue: CGFloat? = nil
  static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() }
}

/** A stack: its panes' labels as tabs over the one shown, as the viewer picks it. */
private struct LayoutStack<Sidebar: View, Main: View>: View {
  let space: Workspace
  let tower: Tower
  let open: Int
  let children: [LayoutNode]
  let path: String
  let sidebar: () -> Sidebar
  let main: () -> Main
  @State private var picked: Int?
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let shown = min(picked ?? open, children.count - 1)
    VStack(spacing: 0) {
      HStack(spacing: 2) {
        ForEach(Array(children.enumerated()), id: \.offset) { n, child in
          Button { picked = n } label: {
            Text(child.label).lineLimit(1).padding(.horizontal, 9).padding(.vertical, 4)
              .background(n == shown ? scheme.panel : .clear, in: RoundedRectangle(cornerRadius: 6))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain).foregroundStyle(n == shown ? .primary : .secondary)
        }
        Spacer(minLength: 0)
      }
      .font(.system(size: 12, weight: .medium))
      .padding(.horizontal, 8).frame(height: 34)
      .background(scheme.surface, ignoresSafeAreaEdges: [])
      .overlay(alignment: .bottom) { Divider() }
      LayoutFrame(space: space, tower: tower, node: children[shown], path: path.isEmpty ? "\(shown)" : "\(path).\(shown)", sidebar: sidebar, main: main)
        .id(shown)
    }
  }
}

/** What is wrong with the layout named now: above the last good one, or above the window's own frame. */
struct LayoutProblem: View {
  let problem: String
  let showing: String?

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
      Text(showing.map { "\(problem). Showing \($0), the last good one." } ?? "\(problem). Showing the window’s own frame.")
        .lineLimit(3).textSelection(.enabled)
      Spacer(minLength: 0)
    }
    .font(.callout).padding(.vertical, 7).padding(.horizontal, 14).background(.orange.opacity(0.08))
    .overlay(alignment: .bottom) { Divider() }
  }
}
