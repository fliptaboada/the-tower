import AppKit
import Carbon.HIToolbox
import JavaScriptCore
import SwiftUI

/** Named editing keys and physical letter/digit keys, as Tower's shared keymap identifies them. */
private let physical: [Int: String] = {
  var codes = [
    kVK_Return: "Enter", kVK_Escape: "Escape", kVK_Tab: "Tab", kVK_Space: "Space",
    kVK_Delete: "Backspace", kVK_ForwardDelete: "Delete", kVK_Home: "Home", kVK_End: "End",
    kVK_LeftArrow: "ArrowLeft", kVK_RightArrow: "ArrowRight", kVK_DownArrow: "ArrowDown", kVK_UpArrow: "ArrowUp",
    kVK_PageUp: "PageUp", kVK_PageDown: "PageDown", kVK_ANSI_Grave: "Backquote", kVK_ANSI_Slash: "Slash",
    kVK_ANSI_Minus: "Minus", kVK_ANSI_Equal: "Equal", kVK_ANSI_LeftBracket: "BracketLeft", kVK_ANSI_RightBracket: "BracketRight",
    kVK_ANSI_Backslash: "Backslash", kVK_ANSI_Semicolon: "Semicolon", kVK_ANSI_Quote: "Quote",
    kVK_ANSI_Comma: "Comma", kVK_ANSI_Period: "Period", kVK_Help: "Insert",
  ]
  for (i, key) in [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12].enumerated() {
    codes[key] = "F\(i + 1)"
  }
  for (i, key) in [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                   kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9].enumerated() {
    codes[key] = "Digit\(i)"
  }
  for (letter, key) in zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ", [
    kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
    kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P,
    kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
    kVK_ANSI_Y, kVK_ANSI_Z,
  ]) { codes[key] = "Key\(letter)" }
  return codes
}()

enum KeyAction { case send(String), handled, pass }

extension Workspace {
  /** A WebKit page and the terminal both handle keys before the menu bar gets them.
   * Resolve these against the current window, including ⌘W before macOS closes it. */
  func navigate(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.control, .command, .shift, .option])
    guard let code = physical[Int(event.keyCode)] else { return false }
    if flags == [.command, .shift], code == "KeyD" {
      if !event.isARepeat { dockVisible.toggle() }
      return true
    }
    if flags == .control, code.hasPrefix("Digit"), let digit = Int(code.suffix(1)) {
      if digit == 0 { backToWorkers(); return true }
      let items = destinations
      if items.indices.contains(digit - 1) { visit(items[digit - 1]); return true }
    }
    if code == "Tab", flags == .control || flags == [.control, .shift] {
      if browserID != nil { cycleTab(flags == .control ? 1 : -1); return true }
      if showingWorkers, right != nil { focusOtherPane(); return true }
    }
    if let files = filePicker {
      if (code == "Escape" && flags.isEmpty) || (code == "KeyW" && flags == .command) {
        closeFilePicker()
        return true
      }
      if flags.isEmpty, code == "ArrowUp" || code == "ArrowDown" {
        files.quickStep += code == "ArrowUp" ? -1 : 1
        return true
      }
      // Leave Return and text editing to the picker, never to a diff behind it.
      if flags.isEmpty || code == "Enter" { return false }
      if flags == .command, ["KeyR", "KeyF", "KeyS", "KeyP"].contains(code) { return true }
    } else if let files = currentFiles {
      if (code == "Escape" && flags.isEmpty) || (code == "KeyW" && flags == .command),
         files.goToLine || files.sidebarOverlay {
        files.goToLine = false
        files.sidebarOverlay = false
        files.refocus += 1
        return true
      }
      if code == "KeyV", flags == [.command, .shift], files.selected?.isMarkdown == true {
        if !event.isARepeat { files.togglePreview() }
        return true
      }
      if code == "KeyF", flags == .command, let editor = files.selected?.visibleEditor {
        editor.showCodeFindBar()
        return true
      }
      if code == "KeyG", flags == .control, files.selected?.isText == true {
        files.goToLine = true
        return true
      }
      if flags == [.command, .option] {
        if code == "ArrowLeft" { files.cycle(-1); return true }
        if code == "ArrowRight" { files.cycle(1); return true }
      }
    }
    if showingWorkers, !shellFocused, !webChanges, filePicker == nil, pane?.view == changes, let worker {
      let review = editors.review(worker.id)
      if flags == .command, code == "KeyF" { review.navigation.find(); return true }
      if flags == .command, code == "Enter" { if !event.isARepeat { review.advance += 1 }; return true }
      if code == "ArrowDown" || code == "ArrowUp" {
        let step = code == "ArrowDown" ? 1 : -1
        if flags == [.command, .option] { review.steps += step; return true }
        if flags == .option { review.navigation.move(step); return true }
      }
    }
    if showingWorkers, flags == [.command, .shift] {
      switch code {
      case "BracketRight": nextWait()
      case "KeyN" where online: creating = true
      default: return false
      }
      return true
    }
    guard flags == .command else { return false }
    if event.isARepeat, ["KeyT", "KeyW", "KeyR"].contains(code) { return true }
    switch code {
    case "Comma": settings = .config; return true
    case "KeyT": browser.open(nil); return true
    case "KeyL": focusAddress(); return true
    case "KeyR": reloadCurrent(); return true
    default: break
    }
    if let id = browserID {
      switch code {
      case "KeyW": _ = browser.close(id)
      case "BracketLeft": browser.tabs[id]?.go("back")
      case "BracketRight": browser.tabs[id]?.go("forward")
      default: return false
      }
      return true
    }
    if code == "BracketLeft", renderer != nil { backToWorkers(); return true }
    guard showingWorkers else { return false }
    if let page = paneTab {
      switch code {
      case "KeyW": _ = browser.close(page.id); return true
      case "BracketLeft": page.go("back"); return true
      case "BracketRight": page.go("forward"); return true
      default: break
      }
    }
    // SwiftUI can leave the View menu disabled until it is first opened.
    switch code {
    case "Digit1": tab(terminal)
    case "Digit2": tab(brief)
    case "Digit3": tab(changes)
    case "Digit4": if let worker { openLatest(worker) }
    case "Digit5": tab(explorer)
    case "KeyP" where worker?.offers(explorer) == true: if !event.isARepeat { quickOpenFile() }
    case "KeyS":
      guard let files = currentFiles, files.selected != nil else { return false }
      if !event.isARepeat { files.save() }
    case "KeyW":
      if let files = currentFiles, let document = files.selected {
        files.close(document)
        return true
      }
      guard let currentShowing else { return false }
      closeShowing(currentShowing)
    case "Backslash": if !event.isARepeat { split() }
    case "KeyK": sidebar = true; search = true
    default: return false
    }
    return true
  }

  /** Leave regular typing, composition, and unmatched chords to SwiftTerm. */
  func handle(_ event: NSEvent) -> KeyAction {
    let action = mappedAction(event)
    if case .pass = action, navigate(event) { return .handled }
    return action
  }

  private func mappedAction(_ event: NSEvent) -> KeyAction {
    let flags = event.modifierFlags
    guard !flags.isDisjoint(with: [.shift, .option, .control, .command]), let keys else { return .pass }
    let press: [String: Any] = [
      "key": event.characters ?? "", "code": physical[Int(event.keyCode)] ?? "",
      "altKey": flags.contains(.option), "ctrlKey": flags.contains(.control),
      "shiftKey": flags.contains(.shift), "metaKey": flags.contains(.command),
    ]
    guard let result = keys.call(withArguments: [press]) else { return .pass }
    if let bytes = result.forProperty("bytes"), bytes.isString { return .send(bytes.toString()) }
    guard let name = result.forProperty("command"), name.isString, let command = name.toString() else { return .pass }
    switch command {
    case "sidebar": sidebar.toggle()
    case "palette": sidebar = true; search = true
    case "leave-terminal": event.window?.makeFirstResponder(nil)
    case "spawn", "spawn-pick": creating = true
    case "next-waiting": nextWait()
    case "shell-here":
      guard let worker else { return .pass }
      if !event.isARepeat {
        if shellFocused { hideShell() } else { showShell(for: worker) }
      }
    case "send-home":
      guard let worker, let action = worker.actions.first(where: { $0.id == worker.offDuty }) else { return .pass }
      if canManageWorkers, !event.isARepeat { request(action, on: worker) }
    case "next-worker", "prev-worker":
      let cards = board?.workers.filter(\.onDuty) ?? []
      guard !cards.isEmpty else { return .pass }
      let current = cards.firstIndex { $0.id == pane?.workerID } ?? 0
      let delta = command == "next-worker" ? 1 : -1
      select(cards[(current + delta + cards.count) % cards.count])
    default:
      if let worker, let items = board?.adds[worker.subject],
         let action = items.actions.first(where: { $0.pin == command }) {
        if !event.isARepeat && canRunExtension { request(action, on: items, title: worker.callsign) }
        return .handled
      }
      guard command == terminal || worker?.panels.contains(where: { $0.id == command }) == true else { return .pass }
      tab(command)
    }
    return .handled
  }
}

struct WindowShortcuts: NSViewRepresentable {
  let space: Workspace
  @Environment(\.openWindow) private var openWindow

  final class Monitor: NSView {
    weak var space: Workspace?
    let closing = EditorCloseGuard()
    var openWindow: OpenWindowAction?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      space?.window = window
      closing.attach(to: window, editors: space?.editors)
      if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, let window, let space, event.window === window, window.attachedSheet == nil else { return event }
        if event.keyCode == kVK_ANSI_O,
           event.modifierFlags.intersection([.control, .command, .shift, .option]) == [.command, .shift],
           let pane = space.pane {
          if !event.isARepeat { openWindow?(value: pane) }
          return nil
        }
        // The terminal checks the user's configured bindings before native shortcuts.
        if window.firstResponder is RuntimeView { return event }
        return space.navigate(event) ? nil : event
      }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Monitor { Monitor() }
  func updateNSView(_ monitor: Monitor, context: Context) {
    monitor.space = space
    space.window = monitor.window
    monitor.closing.attach(to: monitor.window, editors: space.editors)
    monitor.openWindow = openWindow
  }
}
