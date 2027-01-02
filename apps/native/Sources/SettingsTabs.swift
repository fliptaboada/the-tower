import AppKit
import SwiftUI

/** Where each section of the prefs acts in Tower Native: the pages in its windows (the brief, renderers, shown
 * pages) take every one, as in a browser; native's own views take some. */
private let actsHere: [String: String] = [
  "scheme": "Tower Native and the pages in its windows.",
  "type": "Code draws Tower Native’s terminals too. Text and headings draw the pages in its windows: native’s own text follows macOS.",
  "size": "The pages in Tower Native’s windows. Native’s own text follows macOS.",
  "menus": "The menus of the pages in Tower Native’s windows. Native’s own menus follow macOS.",
  "access": "Motion moves Tower Native too. Contrast and waits change the pages in its windows.",
]

/** One tab of the settings as the Tower page's dialog has it: the viewer's settings that tab holds, kept for every
 * page of theirs, then the settings running extensions offer it, kept in the config. */
struct SettingsTab: View {
  @Bindable var space: Workspace
  let page: SettingsPage

  var body: some View {
    let model = PrefsModel.shared
    Form {
      ForEach(model.groups.filter { $0.tab == page.rawValue }) { group in
        Section {
          ForEach(group.keys.compactMap(model.setting), id: \.key) { setting in
            // A setting without a label is its section's alone, as the Tower page draws it.
            PrefRow(space: space, setting: setting, title: setting.label ?? group.title, labelled: setting.label != nil)
          }
        } header: { Text(group.title) } footer: {
          if let note = actsHere[group.name] { Text(note) }
        }
        .disabled(space.store?.prefs == nil)
      }
      if page == .appearance { ThemeSection(space: space) }
      if page == .alerts { alerts }
      if page == .layout { layout }
      ExtensionTabSettings(space: space, tab: page.rawValue)
    }.formStyle(.grouped)
  }

  @ViewBuilder private var alerts: some View {
    Section {
      Text("Notifications, sounds and tips belong to the Tower page in a browser. Tower Native shows what waits on you in its sidebar and the menu bar.")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder private var layout: some View {
    Section("This window") {
      Toggle("Worker sidebar", isOn: $space.sidebar)
      Toggle("Dock", isOn: $space.dockVisible)
    }
    Section {
      let choices = PrefsModel.shared.brief
      let current = space.store?.briefMarkdown
      Picker("Prompts and answers", selection: Binding(get: { current ?? "" }, set: { space.setBrief($0) })) {
        ForEach(choices, id: \.self) { choice in Text(choice.label).tag(choice.value.json as? String ?? "") }
      }.pickerStyle(.segmented).disabled(current == nil)
      if let means = choices.first(where: { $0.value == .word(current ?? "") })?.means {
        Text(means).font(.caption).foregroundStyle(.secondary)
      }
    } header: { Text("Brief") }
  }
}

/** The Tower page's theme, as its Theme dialog offers it: Default or a theme an extension offers, drawn on this screen
 * (Use here) or made the tower's, the config's `renderers.page.theme` (Make it the tower's), or the screen taken back
 * to the tower's. */
private struct ThemeSection: View {
  let space: Workspace

  /** A row of the picker: following the tower's, or a pick of this screen's (nil, Default). */
  private enum Choice: Hashable {
    case tower, pick(String?)
    var picked: String? { if case .pick(let id) = self { id } else { nil } }
  }

  var body: some View {
    let choice = space.store?.themeChoice
    Section {
      if let choice {
        Picker("This screen", selection: Binding(get: { choice.following ? Choice.tower : .pick(choice.screen) },
                                                 set: { $0 == .tower ? space.followTowerTheme() : space.useTheme($0.picked) })) {
          Text("The tower’s (\(choice.title(choice.tower)))").tag(Choice.tower)
          Divider()
          Text("Default").tag(Choice.pick(nil))
          ForEach(choice.offered, id: \.self) { offer in Text(offer.title).tag(Choice.pick(offer.id)) }
        }
        LabeledContent("The tower’s") {
          Text(choice.title(choice.tower))
          Button("Make \(choice.title(choice.drawn)) the tower’s") { space.makeTowerTheme(choice.drawn) }
            .disabled(choice.drawn == choice.tower)
        }
      } else {
        LabeledContent("This screen") { Text("Reading…").foregroundStyle(.secondary) }
      }
    } header: { Text("Theme") } footer: {
      Text("Tower Native, the Tower page and the pages in its windows draw this screen’s theme, in both schemes. The tower’s is the config’s, for every screen that follows it.")
    }
  }
}

/** One setting of `tower.prefs`, drawn by its kind as the Tower page draws it: a segmented choice, a face by
 * name, a size in px. A change is written for every page of this viewer's. */
private struct PrefRow: View {
  let space: Workspace
  let setting: PrefSetting
  let title: String
  let labelled: Bool
  @State private var face = ""
  @FocusState private var typing: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      control
      if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
  }

  private var value: PrefValue { space.prefs[setting.key] }

  /** What the current choice changes, or what the setting is for. */
  private var note: String? {
    setting.choices?.first { $0.value == value }?.means ?? setting.means
  }

  @ViewBuilder private var control: some View {
    switch setting.kind {
    case "choice":
      Picker(title, selection: Binding(get: { value }, set: { space.setPrefs([setting.key: $0.json]) })) {
        ForEach(setting.choices ?? [], id: \.self) { choice in Text(choice.label).tag(choice.value) }
      }.pickerStyle(.segmented).labelsHidden(!labelled)
    case "face":
      HStack {
        TextField(title, text: $face, prompt: Text("\(setting.shipped ?? ""), shipped"))
          .focused($typing).onSubmit(commitFace)
          .onChange(of: typing) { _, now in if !now { commitFace() } }
        Menu {
          Button("Shipped (\(setting.shipped ?? ""))") { pick("") }
          Divider()
          ForEach(setting.suggestions ?? [], id: \.self) { name in Button(name) { pick(name) } }
        } label: { Image(systemName: "textformat") }.menuStyle(.borderlessButton).fixedSize().help("Pick a face")
      }
      .onAppear { face = space.prefs[setting.key].word }
      .onChange(of: value) { _, now in if !typing { face = now.word } }
      if !face.isEmpty, !installed(face) {
        Text("Not on this Mac: drawn in \(setting.shipped ?? "the shipped face").").font(.caption).foregroundStyle(.orange)
      }
    default:
      LabeledContent(title) {
        Button("Reset") { space.stepTermSize(0) }.disabled(space.prefs.termSize == ViewerPrefs.standard.termSize)
        Stepper { Text("\(Int(space.prefs.termSize)) px").monospacedDigit() }
          onIncrement: { space.stepTermSize(1) } onDecrement: { space.stepTermSize(-1) }.fixedSize()
      }
    }
  }

  private func pick(_ name: String) {
    face = name
    space.setPrefs([setting.key: name])
  }

  private func commitFace() {
    let name = face.trimmingCharacters(in: .whitespacesAndNewlines)
    if name != value.word { space.setPrefs([setting.key: name]) }
  }

  /** Whether this Mac has the face, by family or name; a CSS keyword (`ui-monospace`) is always there. */
  private func installed(_ name: String) -> Bool {
    PrefsModel.shared.generic.contains(name) || NSFontManager.shared.availableFontFamilies.contains(name)
      || NSFont(name: name, size: 12) != nil
  }
}

private extension View {
  /** Hides a control's label when `hidden`, leaving it for VoiceOver. */
  @ViewBuilder func labelsHidden(_ hidden: Bool) -> some View {
    if hidden { labelsHidden() } else { self }
  }
}

extension PrefValue {
  /** The word a face or a choice holds, empty for a number. */
  var word: String { if case .word(let word) = self { word } else { "" } }
}

extension Workspace {
  /** How the brief draws prompts and answers, for every page of this viewer's. */
  /** Draws `pick` (nil, Default) on this screen. */
  func useTheme(_ pick: String?) { themeOnScreen { try await $0.useTheme(pick) } }

  /** Takes this screen back to the tower's theme. */
  func followTowerTheme() { themeOnScreen { try await $0.followTowerTheme() } }

  private func themeOnScreen(_ change: @escaping @MainActor (ViewerStore) async throws -> Void) {
    guard let store else { return }
    Task {
      do { try await change(store) }
      catch { issue = "Couldn’t change this screen’s theme: \(error.localizedDescription)" }
    }
  }

  /** Makes `pick` (nil, Default) the tower's theme in the config. */
  func makeTowerTheme(_ pick: String?) {
    guard let store else { return }
    Task {
      do { try await store.makeTowerTheme(pick) }
      catch { issue = "The config kept its theme: \(error.localizedDescription). Look again and pick once more." }
    }
  }

  func setBrief(_ value: String) {
    guard let store else { return }
    Task {
      do { try await store.setBrief(value) }
      catch { issue = "Couldn’t save how the brief draws: \(error.localizedDescription)" }
    }
  }
}
