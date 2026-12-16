import SwiftUI

/** A setting an extension's schema offers the settings dialog (`x-settings`), as core.ts maps it.
 * Values are JSON text: a choice's value is compared and written as it came. */
struct OfferedSetting: Decodable, Identifiable, Equatable {
  let key, tab, title: String
  let description: String?
  let required: Bool
  let kind: Kind
  let choices: [Choice]
  let value: String?

  var id: String { key }

  enum Kind: String, Decodable { case toggle, choice, text, number }

  struct Choice: Decodable, Equatable, Hashable {
    let value, label: String
    let tip: String?
  }
}

/** The settings dialog's tabs, as the Tower page names them, in its order. */
private let tabTitles = ["appearance": "Appearance", "access": "Access", "alerts": "Alerts", "layout": "Layout", "extensions": "Extensions"]
private let tabOrder = ["appearance", "access", "alerts", "layout", "extensions"]

/** One extension's offered settings as a native form, written to the config as the Tower page's
 * settings dialog writes them: through `config/add`, `config/set` or `config/remove`, compared with
 * the config as read just before. The config's own check refuses a value its schema doesn't take. */
struct ExtensionSettingsForm: View {
  let space: Workspace
  let item: InstalledExtension
  let back: () -> Void
  @State private var why: [String: String] = [:]

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Button(action: back) { Label("Extensions", systemImage: "chevron.left") }
          .buttonStyle(.borderless)
        Spacer()
        Text(item.title).fontWeight(.medium)
        Spacer()
        Button("Details") {
          space.settings = nil
          space.openPage(item.hash)
        }.buttonStyle(.borderless).help("Show the full extension details in the Tower page")
      }.padding(.horizontal, 16).frame(height: 42)
      Divider()
      // The Tower page draws each setting in a tab of its settings dialog. Here they are one
      // extension's, so a tab heads its section only when they span more than one.
      let tabs = tabOrder.filter { tab in item.settings.contains { $0.tab == tab } }
      Form {
        ForEach(tabs, id: \.self) { tab in
          Section {
            ForEach(item.settings.filter { $0.tab == tab }) { setting in
              SettingRow(setting: setting, why: why[setting.key], disabled: !space.online) { value in
                write(setting, value)
              }
            }
          } header: {
            if tabs.count > 1 { Text(tabTitles[tab] ?? tab) }
          }
        }
      }.formStyle(.grouped)
    }
  }

  private func write(_ setting: OfferedSetting, _ value: String?) {
    why[setting.key] = nil
    Task { @MainActor in
      do { try await space.writeSetting(of: item.id, setting.key, value) }
      catch { why[setting.key] = error.localizedDescription }
    }
  }
}

extension Workspace {
  /** Writes an extension's setting, `value` JSON text or nil to take the key out of the config, as the Tower
   * page's settings dialog does: `settingWrite` or `settingUnset` against the config as read just before. */
  func writeSetting(of id: String, _ key: String, _ value: String?) async throws {
    guard let tower else { return }
    let config = try await tower.text("config")
    let edit = try Core.make("settingEdit", arguments: [config, id, key, value as Any? ?? NSNull()])
    // Nothing to take out: the config never held the key.
    guard edit.hasProperty("verb") else { return }
    guard let verb = edit.forProperty("verb").toString(),
          let body = edit.forProperty("body").toDictionary() as? [String: Any] else { throw Problem("Couldn’t read the settings change.") }
    try await tower.post(verb, body)
  }
}

/** The settings running extensions offer `tab` (`x-settings`), a section each, as the Tower page's dialog
 * draws them in that tab. Nothing when none does. */
struct ExtensionTabSettings: View {
  let space: Workspace
  let tab: String
  @State private var why: [String: String] = [:]

  var body: some View {
    ForEach((space.board?.extensions ?? []).filter { $0.settings.contains { $0.tab == tab } }) { item in
      Section {
        ForEach(item.settings.filter { $0.tab == tab }) { setting in
          SettingRow(setting: setting, why: why[item.id + "/" + setting.key], disabled: !space.online) { value in
            why[item.id + "/" + setting.key] = nil
            Task { @MainActor in
              do { try await space.writeSetting(of: item.id, setting.key, value) }
              catch { why[item.id + "/" + setting.key] = error.localizedDescription }
            }
          }
        }
      } header: { Text(item.title) }
    }
  }
}

struct SettingRow: View {
  let setting: OfferedSetting
  let why: String?
  let disabled: Bool
  let write: (String?) -> Void
  @State private var text = ""
  @State private var refused: String?
  @FocusState private var editing: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      control.disabled(disabled)
      if let description = setting.description {
        Text(description).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if let message = refused ?? why {
        Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
    }
    .onAppear { text = shown(setting.value) }
    .onChange(of: setting.value) { _, value in text = shown(value) }
  }

  @ViewBuilder private var control: some View {
    switch setting.kind {
    case .toggle:
      Toggle(setting.title, isOn: Binding(get: { setting.value == "true" }, set: { write($0 ? "true" : "false") }))
    case .choice:
      Picker(setting.title, selection: Binding(get: { setting.value ?? "" }, set: { write($0) })) {
        if setting.value == nil { Text("None").tag("") }
        ForEach(setting.choices, id: \.self) { choice in
          Text(choice.label).tag(choice.value).help(choice.tip ?? "")
        }
      }
    case .text, .number:
      TextField(setting.title, text: $text, prompt: Text(setting.required ? "Required" : "Not set"))
        .multilineTextAlignment(.trailing)
        .focused($editing)
        .onSubmit(commit)
        .onChange(of: editing) { _, now in if !now { commit() } }
    }
  }

  /** A field's text as the config holds it: a string without its quotes, a number as written. */
  private func shown(_ value: String?) -> String {
    guard let value, let data = value.data(using: .utf8),
          let parsed = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return "" }
    return parsed as? String ?? value
  }

  private func commit() {
    refused = nil
    guard text != shown(setting.value) else { return }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      if setting.required { refused = "\(setting.title) needs a value." } else { write(nil) }
      return
    }
    switch setting.kind {
    case .number:
      guard let number = Double(trimmed), number.isFinite else { refused = "\(setting.title) takes a number."; return }
      write(number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : String(number))
    default:
      let data = try! JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed)
      write(String(decoding: data, as: UTF8.self))
    }
  }
}
