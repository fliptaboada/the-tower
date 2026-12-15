import AppKit
import Carbon.HIToolbox
import JavaScriptCore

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
  /** Leave regular typing, composition, and unmatched chords to SwiftTerm. */
  func handle(_ event: NSEvent) -> KeyAction {
    let flags = event.modifierFlags
    // Handle the app's own non-Command shortcut before a watched terminal claims the PTY.
    if right != nil, event.keyCode == kVK_Tab, flags.intersection([.control, .command, .shift, .option]) == .control {
      focusOtherPane()
      return .handled
    }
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
    case "next-worker", "prev-worker":
      let cards = board?.workers.filter(\.onDuty) ?? []
      guard !cards.isEmpty else { return .pass }
      let current = cards.firstIndex { $0.id == pane?.workerID } ?? 0
      let delta = command == "next-worker" ? 1 : -1
      select(cards[(current + delta + cards.count) % cards.count])
    default:
      guard command == terminal || worker?.panels.contains(where: { $0.id == command }) == true else { return .pass }
      tab(command)
    }
    return .handled
  }
}
