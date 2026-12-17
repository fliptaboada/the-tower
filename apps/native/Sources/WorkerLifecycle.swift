import SwiftUI

/** Keep Carry on in the menus. Resume must never send a prompt. A stranded lead can offer both
 * Let go for itself and Send home for its running hires. */
extension Worker {
  var quickActions: [Action] {
    actions.filter { $0.id == "resume" || $0.id == "let-go" || $0.id == "send-home" }
  }

  var resumeAction: Action? { actions.first { $0.id == "resume" } }
  var letGoAction: Action? { actions.first { $0.id == "let-go" } }
}

extension Worker.Action {
  var symbol: String {
    switch id {
    case "carry-on": "arrow.uturn.forward"
    case "resume": "arrow.clockwise"
    case "let-go": "archivebox"
    case "send-home": "house"
    default: "ellipsis"
    }
  }

  var buttonTitle: String { label + (ask == nil ? "" : "…") }
  var buttonHelp: String {
    guard let confirm else { return hint }
    return confirm.question + "\n" + confirm.means
  }
}

/** What holds keyboard focus in a card: while any of them does, an unselected resumable card keeps its float open. */
enum WorkerFocus: Hashable {
  case card, resume, letGo, menu
}

/** Lobby's float (`lobby.css`, `.act.resumes`): Resume and Let go in a small toolbar over the status word and age of an
 * unselected resumable card, while it is pointed at or holds focus. Resume is filled as the way on, Let go quiet beside
 * it, and the card's ⋯ sits in the room at its end past a hairline, drawn above it by the row. It takes no height.
 * Labelled while the callsign keeps its room, icons with tooltips past that. */
struct WorkerFloat: View {
  let space: Workspace
  let card: Worker
  let resume: Worker.Action
  /** The identity's leading edge, lamp and callsign, which the float never covers. */
  let keep: CGFloat
  let focus: FocusState<WorkerFocus?>.Binding
  @Environment(\.colorScheme) private var scheme
  /** The room at the float's end that the card's ⋯ sits in. */
  static let menuRoom: CGFloat = 28
  static let height: CGFloat = 22

  var body: some View {
    ViewThatFits(in: .horizontal) {
      bar(labels: true)
      bar(labels: false)
    }
  }

  private func bar(labels: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7)
    return HStack(spacing: 2) {
      WorkerFloatButton(space: space, card: card, action: resume, label: labels)
        .focused(focus, equals: .resume)
      if let letGo = card.letGoAction {
        WorkerFloatButton(space: space, card: card, action: letGo, label: labels)
          .focused(focus, equals: .letGo)
      }
    }
    .padding(2).padding(.trailing, Self.menuRoom)
    .frame(height: Self.height)
    .overlay(alignment: .trailing) {
      Rectangle().fill(.primary.opacity(0.16)).frame(width: 1, height: 10).padding(.trailing, Self.menuRoom - 1)
    }
    .background(scheme.panel, in: shape)
    .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
    .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.16), radius: 1.5, y: 1)
    .fixedSize()
    .padding(.leading, keep)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Actions for \(card.callsign)")
  }
}

/** A worker verb on a button: sent with the live offer and its confirmation, named for VoiceOver and the tooltip. */
private struct WorkerVerb: ViewModifier {
  let space: Workspace
  let card: Worker
  let action: Worker.Action

  func body(content: Content) -> some View {
    content
      .disabled(!space.canManageWorkers)
      .opacity(space.canManageWorkers ? 1 : 0.5)
      .help(action.ask == nil ? "\(action.label) \(card.callsign). \(action.hint)" : action.buttonHelp)
      .accessibilityLabel(action.confirm?.question ?? "\(action.label) \(card.callsign)")
      .accessibilityHint(action.confirm?.means ?? action.hint)
  }
}

/** A button in a card's float: an action that asks first is quiet, the one that doesn't is filled. */
struct WorkerFloatButton: View {
  let space: Workspace
  let card: Worker
  let action: Worker.Action
  let label: Bool
  @State private var hovered = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let hot = hovered && space.canManageWorkers
    let filled = action.ask == nil
    let ink = filled ? scheme.accent.legibleInk : hot ? Color.primary : scheme.muted
    let wash = filled ? scheme.accent.opacity(hot ? 0.86 : 1) : Color.primary.opacity(hot ? 0.08 : 0)
    Button { space.request(action, on: card) } label: {
      HStack(spacing: 4) {
        Image(systemName: action.symbol).font(.system(size: 10, weight: .semibold))
        if label { Text(action.buttonTitle).lineLimit(1) }
      }
      .font(.system(size: 11, weight: .medium)).foregroundStyle(ink)
      .padding(.horizontal, label ? 7 : 0).frame(minWidth: 27, minHeight: WorkerFloat.height - 4)
      .background(wash, in: RoundedRectangle(cornerRadius: 5))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).fixedSize()
    .onHover { hovered = $0 }
    .modifier(WorkerVerb(space: space, card: card, action: action))
  }
}

/** The selected worker's header buttons. All paths use the same live offer and confirmation. */
struct WorkerActionButton: View {
  let space: Workspace
  let card: Worker
  let action: Worker.Action
  let label: Bool
  @State private var hovered = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let hot = hovered && space.canManageWorkers
    let ink = action.ask == nil ? scheme.link : hot ? scheme.danger : scheme.muted
    let wash = action.ask == nil ? scheme.link.opacity(hot ? 0.20 : 0.12)
      : hot ? scheme.danger.opacity(0.12) : Color.primary.opacity(0.065)
    Button { space.request(action, on: card) } label: {
      HStack(spacing: 4) {
        Image(systemName: action.symbol).font(.system(size: 12, weight: .semibold))
        if label { Text(action.buttonTitle).lineLimit(1) }
      }
      .font(.system(size: 11.5, weight: .medium)).foregroundStyle(ink)
      .padding(.horizontal, label ? 7 : 0).frame(minWidth: 27, minHeight: 26)
      .background(wash, in: RoundedRectangle(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).fixedSize()
    .onHover { hovered = $0 }
    .modifier(WorkerVerb(space: space, card: card, action: action))
  }
}

/** The card's ⋯ at the trailing end of its top row, where the float leaves it room. It stays still as the pointer
 * crosses and as the float opens. */
struct WorkerMenuButton: View {
  let space: Workspace
  let card: Worker
  let hover: Bool
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Menu { WorkerMenu(space: space, card: card) } label: {
      Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold))
        .foregroundStyle(hover ? Color.primary : scheme.muted)
        .frame(width: 21, height: 19).background(.primary.opacity(hover ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 6))
        .frame(width: 27, height: 20).contentShape(Rectangle())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .help("Actions for \(card.callsign)").accessibilityLabel("Actions for \(card.callsign)")
  }
}

/** Every verb a worker offers, as actions on its row for VoiceOver, sent the way its buttons send them. */
struct WorkerAccessibilityActions: ViewModifier {
  let space: Workspace
  let card: Worker

  func body(content: Content) -> some View {
    content.accessibilityActions {
      if space.canManageWorkers {
        ForEach(card.actions) { action in
          Button(action.buttonTitle) { space.request(action, on: card) }
        }
      }
    }
  }
}

/** The selected worker's actions stay available when the sidebar is hidden. */
struct WorkerHeaderActions: View {
  let space: Workspace
  let card: Worker
  let actions: [Worker.Action]
  let width: CGFloat

  var body: some View {
    // Keep room for the title, callsign and pin as the labels give way to icons.
    let labels = width >= 204 + 90 * CGFloat(actions.count)
    HStack(spacing: 5) {
      ForEach(actions) { action in
        WorkerActionButton(space: space, card: card, action: action, label: labels)
      }
    }
    .fixedSize()
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Actions for \(card.callsign)")
  }
}
