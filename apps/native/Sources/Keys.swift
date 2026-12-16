import AppKit
import Carbon.HIToolbox
import JavaScriptCore
import SwiftUI
import WebKit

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

/** Where a key press lands, as the shared keymap reads it (`Focus`): a terminal, something that types, or the window. */
enum KeyFocus: String { case terminal, field, page }

/** Commands a held key runs again: moving, stepping through tabs and history, sizing text. */
private let repeatable: Set<String> = ["next-worker", "prev-worker", "next-tab", "prev-tab", "back", "forward", "text-larger", "text-smaller"]

extension Workspace {
  /** What holds the keys in `window`. A web page can be typing into a field the window can't see,
   * so it is a field: only chords with ⌥, ⌃ or ⌘ reach the keymap from it, as from a framed page. */
  func keyFocus(in window: NSWindow) -> KeyFocus {
    let responder = window.firstResponder
    if responder is RuntimeView { return .terminal }
    if responder is NSText { return .field }
    var view = responder as? NSView
    while let at = view {
      if at is WKWebView { return .field }
      view = at.superview
    }
    return .page
  }

  /** A key press's keymap command, run: a repeat runs again only what moves or steps. */
  func runKey(_ command: String, _ event: NSEvent) -> Bool {
    if event.isARepeat, !repeatable.contains(command) { return true }
    return run(command)
  }

  /** The keymap's answer for a key press where focus is (`keyReader` in core.ts), with the config's overrides.
   * Over a renderer or a browser tab only the Mac app's own commands run: a renderer's page runs the rest itself. */
  func keymapped(_ event: NSEvent, _ focus: KeyFocus) -> (command: String?, bytes: String?) {
    guard let keys else { return (nil, nil) }
    let flags = event.modifierFlags
    let press: [String: Any] = [
      "key": event.characters ?? "", "code": physical[Int(event.keyCode)] ?? "",
      "altKey": flags.contains(.option), "ctrlKey": flags.contains(.control),
      "shiftKey": flags.contains(.shift), "metaKey": flags.contains(.command),
    ]
    guard let result = keys.call(withArguments: [press, focus.rawValue]) else { return (nil, nil) }
    let bytes = result.forProperty("bytes").flatMap { $0.isString ? $0.toString() : nil }
    let command = result.forProperty("command").flatMap { $0.isString ? $0.toString() : nil }
    guard showingWorkers || result.forProperty("app")?.toBool() == true else { return (nil, nil) }
    return (command, bytes)
  }

  /** Keys that belong to what is open: the file picker, an editor's find and go-to-line, the
   * review's steps and saving a file. They act on that thing alone, before the keymap. */
  func navigate(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.control, .command, .shift, .option])
    guard let code = physical[Int(event.keyCode)] else { return false }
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
    if flags == .command, code == "KeyS", showingWorkers, let files = currentFiles, files.selected != nil {
      if !event.isARepeat { files.save() }
      return true
    }
    return false
  }

  /** In the terminal: its editing commands type their bytes, other commands run, and the rest
   * (typing, composition, unmatched chords) is SwiftTerm's. Plain keys never reach the keymap
   * here, where every one of them types. */
  func handle(_ event: NSEvent) -> KeyAction {
    if !event.modifierFlags.isDisjoint(with: [.shift, .option, .control, .command]) {
      let (command, bytes) = keymapped(event, .terminal)
      if let bytes { return .send(bytes) }
      if let command, runKey(command, event) { return .handled }
    }
    return navigate(event) ? .handled : .pass
  }

  /** Runs a keymap command by id, as the keys and the menu bar both do: false when it means
   * nothing here or now, so the key goes on to whoever else takes it. */
  @discardableResult
  func run(_ command: String) -> Bool {
    if command.hasPrefix("dock-"), let n = Int(command.dropFirst(5)) {
      let items = destinations
      guard items.indices.contains(n - 1) else { return false }
      visit(items[n - 1])
      return true
    }
    switch command {
    case "sidebar": sidebar.toggle()
    case "palette": sidebar = true; search = true
    case "settings", "theme": settings = .appearance
    case "scheme":
      // The other scheme than the one drawn now, as the Tower page's command does.
      let dark = prefs.colorScheme.map { $0 == .dark }
        ?? (NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
      setPrefs(["scheme": dark ? "light" : "dark"])
    case "leave-terminal": window?.makeFirstResponder(nil)
    case "spawn", "spawn-pick":
      guard online, showingWorkers else { return false }
      creating = true
    case "next-waiting": nextWait()
    case "shell-here":
      guard let worker else { return false }
      if shellFocused { hideShell() } else { showShell(for: worker) }
    case "send-home":
      guard let worker, let action = worker.actions.first(where: { $0.id == worker.offDuty }) else { return false }
      if canManageWorkers { request(action, on: worker) }
    case "next-worker", "prev-worker":
      let cards = board?.workers.filter(\.onDuty) ?? []
      guard !cards.isEmpty else { return false }
      let current = cards.firstIndex { $0.id == pane?.workerID } ?? 0
      let delta = command == "next-worker" ? 1 : -1
      select(cards[(current + delta + cards.count) % cards.count])
    case "dock": dockVisible.toggle()
    case "workers": backToWorkers()
    case "next-tab":
      if browserID != nil { cycleTab(1) } else if showingWorkers, right != nil { focusOtherPane() } else { return false }
    case "prev-tab":
      guard browserID != nil else { return false }
      cycleTab(-1)
    case "new-tab": browser.open(nil)
    case "address": focusAddress()
    case "reload": reloadCurrent()
    case "close":
      if let id = browserID { _ = browser.close(id) }
      else if showingWorkers, let page = paneTab { _ = browser.close(page.id) }
      else if showingWorkers, let files = currentFiles, let document = files.selected { files.close(document) }
      else if showingWorkers, let currentShowing { closeShowing(currentShowing) }
      else { return false }
    case "back":
      if let id = browserID { browser.tabs[id]?.go("back") } else if renderer != nil { backToWorkers() }
      else if showingWorkers, let page = paneTab { page.go("back") } else { return false }
    case "forward":
      if let id = browserID { browser.tabs[id]?.go("forward") }
      else if showingWorkers, let page = paneTab { page.go("forward") } else { return false }
    case "split":
      guard showingWorkers, canSplit else { return false }
      split()
    case "quick-open":
      guard showingWorkers, worker?.offers(explorer) == true else { return false }
      quickOpenFile()
    case "latest-shown":
      guard showingWorkers, let worker, !worker.shown.isEmpty else { return false }
      openLatest(worker)
    case "files":
      guard showingWorkers, worker?.offers(explorer) == true else { return false }
      tab(explorer)
    case "text-larger": stepTermSize(1)
    case "text-smaller": stepTermSize(-1)
    case "text-actual": stepTermSize(0)
    default:
      if let worker, let items = board?.adds[worker.subject],
         let action = items.actions.first(where: { $0.pin == command }) {
        if canRunExtension { request(action, on: items, title: worker.callsign) }
        return true
      }
      guard showingWorkers, command == terminal || worker?.panels.contains(where: { $0.id == command }) == true else { return false }
      tab(command)
    }
    return true
  }
}

/** Keys a chord names by code, as a menu item shows them. Letters and digits are themselves. */
private let menuKeys: [String: KeyEquivalent] = [
  "Enter": .return, "Escape": .escape, "Tab": .tab, "Space": .space, "Backspace": .delete, "Delete": .deleteForward,
  "Home": .home, "End": .end, "PageUp": .pageUp, "PageDown": .pageDown,
  "ArrowUp": .upArrow, "ArrowDown": .downArrow, "ArrowLeft": .leftArrow, "ArrowRight": .rightArrow,
  "Minus": "-", "Equal": "=", "BracketLeft": "[", "BracketRight": "]", "Backslash": "\\", "Semicolon": ";",
  "Quote": "'", "Backquote": "`", "Comma": ",", "Period": ".", "Slash": "/",
]

private let menuModifiers: [String: SwiftUI.EventModifiers] = ["Ctrl": .control, "Alt": .option, "Shift": .shift, "Meta": .command]

extension Workspace {
  /** A command's first chord as a menu shows and answers it, so the menus follow the keymap and the
   * config's `keys`: none when it is unbound, or bound to a key a menu can't name (`F5`). */
  func shortcut(_ command: String) -> KeyboardShortcut? {
    guard let chord = board?.keys[command]?.first else { return nil }
    var parts = chord.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
    // A chord of the plus key itself ends in an empty part after its separator.
    if chord.hasSuffix("++") || chord == "+" { parts = parts.dropLast(2) + ["+"] }
    let key = parts.removeLast()
    let modifiers = parts.reduce(into: SwiftUI.EventModifiers()) { set, name in set.formUnion(menuModifiers[name] ?? []) }
    if key.count == 1, let character = key.lowercased().first { return KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers) }
    guard let equivalent = menuKeys[key] else { return nil }
    return KeyboardShortcut(equivalent, modifiers: modifiers)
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
        let focus = space.keyFocus(in: window)
        // The terminal runs the keymap itself (`handle`), its editing keys among it. A new
        // window needs SwiftUI's openWindow, which only this view holds, so it is taken here.
        if focus == .terminal {
          guard !event.modifierFlags.isDisjoint(with: [.option, .control, .command]),
                space.keymapped(event, focus).command == "new-window", let pane = space.pane else { return event }
          if !event.isARepeat { openWindow?(value: pane) }
          return nil
        }
        if space.navigate(event) { return nil }
        guard let command = space.keymapped(event, focus).command else { return event }
        if command == "new-window" {
          guard let pane = space.pane else { return event }
          if !event.isARepeat { openWindow?(value: pane) }
          return nil
        }
        return space.runKey(command, event) ? nil : event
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

extension EnvironmentValues {
  /** Each bound command's chords in words, as `Workspace.keyLabels` holds them, for a hint drawn beside a control. */
  @Entry var keyLabels: [String: String] = [:]
}
