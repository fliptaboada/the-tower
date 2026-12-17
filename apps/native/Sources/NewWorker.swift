import AppKit
import SwiftUI
import UniformTypeIdentifiers

/**
 * The new-worker sheet as the shared form (`spawn-form.ts`) draws it on a floor: every choice the page's form offers,
 * the line saying what Start does, why it can't yet, and the exact call it sends. Swift only lays it out.
 */
struct SpawnSheet: Decodable, Equatable {
  let form: Form
  let floor: Place
  let `where`: [Where]
  let worktrees: [Worktree]
  let checkouts: [Checkout]
  let bases: [String]
  let basePlaceholder, branchPlaceholder: String
  let runtimes: [Choice]
  let runtime: Runtime
  let fields: [Field]
  let summary: [[Run]]
  /** What the floor's collections offer to open the sheet on: one group per collection that asks for the palette. */
  let sources: [Sources]
  /** What the sheet is open on, which the spawn names as its `startedFrom`. */
  let on: On?
  let callsignWhy, nameWhy: String
  let problems: [String]
  let request: Request?

  /** The shared `SpawnForm`, field for field. An empty `where` starts at the floor's default. */
  struct Form: Codable, Equatable {
    var runtime, `where`, worktree, checkout, callsign, name, branch, base, model, effort, command, prompt: String
    var x: [String: [String: String]]
  }

  struct Place: Decodable, Equatable { let id, name: String; let color: String? }
  struct Where: Decodable, Equatable, Identifiable {
    let id, title, detail: String
    let enabled: Bool
    let aside: String?
  }
  struct Worktree: Decodable, Equatable, Identifiable {
    let path, name, branch, state: String
    var id: String { path }
  }
  struct Checkout: Decodable, Equatable, Identifiable {
    let dir, name, detail: String
    var id: String { dir }
  }
  struct Choice: Decodable, Equatable, Identifiable { let id, label: String }
  struct Runtime: Decodable, Equatable {
    let label: String
    let custom: Bool
    let commands, efforts: [String]
    let models: [Choice]
    let modelDefault, effortDefault, modelNote, prompt: String
  }
  struct Field: Decodable, Equatable, Identifiable {
    let id, cap, name, label: String
    let hint: String?
    let options: [Option]?
  }
  struct Option: Decodable, Equatable { let value, label: String; let hint: String? }
  struct Run: Decodable, Equatable { let text: String; let bold: Bool }
  struct Request: Decodable, Equatable { let route, body: String }

  /** A collection's markdown and text items, newest first. */
  struct Sources: Decodable, Equatable, Identifiable {
    let label: String
    let description: String?
    let items: [Source]
    var id: String { label }
  }
  /** A kept item by its subject's key; its title is its tag until its text is read. */
  struct Source: Decodable, Equatable, Identifiable {
    let subject, title: String
    var id: String { subject }
  }
  /** The subject the sheet is open on, titled, with the collection it is kept in. */
  struct On: Decodable, Equatable {
    let subject, title: String
    let collection, description: String?
  }
  /**
   * A kept item opened: its text, or why it can't be; `said`, what became of what was typed before; `unkept`, why it
   * was kept nowhere, the sheet staying on it.
   */
  struct Opened: Decodable { let text, error, unkept: String?; let said: [String]? }
  /** Words handed to `spawn/unsent`: what each keeper said, or why none kept them. */
  struct Handed: Decodable { let said: [String]?; let unkept: String? }

  /** A floor the sheet can't start on says why instead. */
  struct Gone: Decodable { let gone: String }
}

/** What reading the sheet depends on: a newer board or form reads it again. */
private struct SheetQuery: Equatable {
  let floor: String
  let form: SpawnSheet.Form?
  let revision: Int
}

struct NewWorker: View {
  let space: Workspace
  let board: Board
  @State private var floor = ""
  @State private var form: SpawnSheet.Form?
  @State private var sheet: SpawnSheet?
  @State private var unavailable: String?
  @State private var failure: String?
  @State private var busy = false
  @State private var revision = 0
  @State private var dropping = false
  /** The words could not be kept as the sheet closed, and it stayed open on them: a second close lets them go. */
  @State private var again = false
  @FocusState private var promptFocused: Bool
  @Environment(\.dismiss) private var dismiss

  private var floors: [Floor] { board.floors.filter(\.spawn) }

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      if let sheet, form != nil {
        content(sheet)
      } else if let unavailable {
        ContentUnavailableView("Can’t start a worker here", systemImage: "exclamationmark.triangle", description: Text(unavailable))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      Divider()
      footer
    }
    .frame(minWidth: 640, idealWidth: 720, maxWidth: 1100, minHeight: 520, idealHeight: 720, maxHeight: .infinity)
    .interactiveDismissDisabled(busy)
    .onAppear {
      floor = (floors.first { $0.id == (space.newWorkerFloor ?? space.worker?.project) } ?? floors.first)?.id ?? ""
      if floor.isEmpty { unavailable = "No floor can start a worker now. Start the host with “tower up”, or add a project to the config." }
      Task { await space.forgetSource() }
    }
    .onChange(of: space.board) { revision += 1 }
    .onChange(of: space.itemTitles) { revision += 1 }
    .task(id: SheetQuery(floor: floor, form: form, revision: revision)) { await read() }
  }

  // MARK: Reading

  private func read() async {
    guard !floor.isEmpty else { return }
    let sent = form
    do {
      let next = try await space.spawnSheet(floor: floor, form: sent)
      guard !Task.isCancelled else { return }
      sheet = next
      unavailable = nil
      // Keep a keystroke made while this read was out: only fit the form the read was made from.
      if form == sent, next.form != sent { form = next.form }
    } catch {
      guard !Task.isCancelled else { return }
      sheet = nil
      unavailable = error.localizedDescription
    }
  }

  private func bind(_ key: WritableKeyPath<SpawnSheet.Form, String>) -> Binding<String> {
    Binding(get: { form?[keyPath: key] ?? "" }, set: { form?[keyPath: key] = $0; failure = nil })
  }

  private func bind(field: SpawnSheet.Field) -> Binding<String> {
    Binding(get: { form?.x[field.cap]?[field.name] ?? "" }, set: { value in
      var fields = form?.x[field.cap] ?? [:]
      fields[field.name] = value.isEmpty ? nil : value
      form?.x[field.cap] = fields.isEmpty ? nil : fields
      failure = nil
    })
  }

  // MARK: Header

  private var header: some View {
    let selected = floors.first { $0.id == floor }
    let color = Color(hex: selected?.color) ?? .accentColor
    return HStack(spacing: 12) {
      Image(systemName: "person.crop.circle.badge.plus")
        .font(.system(size: 22, weight: .regular))
        .foregroundStyle(color.legibleInk)
        .frame(width: 40, height: 40)
        .background(color.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text("New Worker").font(.title2.weight(.semibold))
        if let on = sheet?.on {
          HStack(spacing: 4) {
            Image(systemName: "doc.text")
            Text("On “\(on.title)”").lineLimit(1).truncationMode(.tail)
            if let collection = on.collection { Text("from \(collection)").lineLimit(1).fixedSize() }
          }
          .font(.callout).foregroundStyle(.secondary)
          .accessibilityElement(children: .combine)
          .help(on.description ?? on.subject)
        } else {
          Text(sheet.map { "Starts a \($0.runtime.label) session on \($0.floor.name)" } ?? "Starts a session on a floor")
            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      Spacer(minLength: 12)
      if let groups = sheet?.sources, !groups.isEmpty {
        let count = groups.reduce(0) { $0 + $1.items.count }
        Menu {
          ForEach(groups) { group in
            Section(group.label) {
              if group.items.isEmpty { Text("None on this floor") }
              ForEach(group.items) { item in
                Button {
                  openSource(item.subject)
                } label: {
                  if item.subject == sheet?.on?.subject { Label(item.title, systemImage: "checkmark") } else { Text(item.title) }
                }
              }
            }
          }
        } label: {
          // One collection names the menu, as drafts alone did; several are kept items.
          let name = groups.count == 1 ? groups[0].label : "Kept"
          Label(count == 0 ? name : "\(name) (\(count))", systemImage: "doc.text")
        }
        .fixedSize()
        .disabled(busy || count == 0)
        .help("Start on a kept item: its text becomes the prompt, and the worker is started from it, which its collection may act on (drafts deletes a draft its worker took). What you typed is handed to what keeps unsent words first.")
      }
      Picker("Floor", selection: Binding(get: { floor }, set: { next in
        guard next != floor else { return }
        floor = next
        failure = nil
        // Where and the places under it follow the new floor; what was typed and chosen stays where it can.
        form?.where = ""
        form?.worktree = ""
        form?.checkout = ""
      })) {
        ForEach(floors) { item in
          Text(String(format: "%02d  ", item.number) + item.name).tag(item.id)
        }
      }
      .fixedSize()
      .disabled(busy || floors.isEmpty)
      .help("The floor the worker starts on: its hub, repos and worktrees")
    }
    .padding(.horizontal, 20).padding(.vertical, 14)
  }

  // MARK: Form

  private func content(_ sheet: SpawnSheet) -> some View {
    Form {
      Section {
        promptEditor(sheet)
      } header: {
        Text("First prompt")
      } footer: {
        HStack(spacing: 10) {
          Button { attach() } label: { Label("Attach…", systemImage: "paperclip") }
            .help("Add images or files: their paths go in the prompt")
          Text("Or drop files on the prompt. Left empty, \(sheet.runtime.label) boots to an idle prompt.")
            .font(.caption).foregroundStyle(.secondary)
          Spacer()
        }
      }

      Section("Where") {
        WhereChoices(choices: sheet.where, selected: form?.where ?? "") { form?.where = $0; failure = nil }
        whereDetail(sheet)
      }

      Section("Worker") {
        VStack(alignment: .leading, spacing: 4) {
          TextField("Callsign", text: bind(\.callsign), prompt: Text("Drawn at random"))
            .autocorrectionDisabled()
            .help("NAME or NAME-NN, upper-cased. A name without a number gets the new session’s.")
          FieldProblem(text: sheet.callsignWhy)
        }
        if sheet.runtimes.count > 1 {
          Picker("Runtime", selection: bind(\.runtime)) {
            ForEach(sheet.runtimes) { Text($0.label).tag($0.id) }
          }
        }
        if !sheet.runtime.commands.isEmpty {
          Picker("Command", selection: bind(\.command)) {
            ForEach(sheet.runtime.commands, id: \.self) { Text($0).tag($0) }
          }
          .help("The command run in the terminal to start \(sheet.runtime.label). Named commands are configured in config.json.")
        }
        modelRow(sheet.runtime)
        effortRow(sheet.runtime)
        if !sheet.runtime.modelNote.isEmpty {
          Text(sheet.runtime.modelNote).font(.caption).foregroundStyle(.secondary)
        }
      }

      if !sheet.fields.isEmpty {
        Section("Extensions") {
          ForEach(sheet.fields) { field in extensionRow(field) }
        }
      }
    }
    .formStyle(.grouped)
    .disabled(busy)
  }

  private func promptEditor(_ sheet: SpawnSheet) -> some View {
    TextEditor(text: bind(\.prompt))
      .font(.body)
      .scrollContentBackground(.hidden)
      .focused($promptFocused)
      .frame(minHeight: 110, idealHeight: 150, maxHeight: 280)
      .overlay(alignment: .topLeading) {
        if form?.prompt.isEmpty ?? true {
          Text("What should it work on?").foregroundStyle(.tertiary)
            .padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .overlay {
        if dropping {
          RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5]))
            .allowsHitTesting(false)
        }
      }
      .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
        Task {
          var urls: [URL] = []
          for provider in providers {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
               let file = URL(dataRepresentation: url, relativeTo: nil) { urls.append(file) }
          }
          type(paths: urls)
        }
        return true
      }
      .accessibilityLabel("First prompt")
      .accessibilityHint(sheet.runtime.prompt)
      .onAppear { promptFocused = true }
  }

  @ViewBuilder private func whereDetail(_ sheet: SpawnSheet) -> some View {
    switch form?.where {
    case "new":
      VStack(alignment: .leading, spacing: 4) {
        TextField("Worktree name", text: bind(\.name), prompt: Text("The callsign, by default"))
          .autocorrectionDisabled()
          .help("Letters, digits, dots, dashes and underscores, starting with a letter or digit")
        FieldProblem(text: sheet.nameWhy)
      }
      TextField("Branch", text: bind(\.branch), prompt: Text(sheet.branchPlaceholder))
        .autocorrectionDisabled()
      Picker("From", selection: bind(\.base)) {
        Text(sheet.basePlaceholder).tag("")
        if !sheet.bases.isEmpty { Divider() }
        ForEach(sheet.bases, id: \.self) { Text($0).tag($0) }
      }
    case "worktree":
      ForEach(sheet.worktrees) { tree in
        PickRow(selected: form?.worktree == tree.path, title: tree.name, detail: "⎇ " + tree.branch, badge: tree.state) {
          form?.worktree = tree.path
        }
      }
    case "main":
      ForEach(sheet.checkouts) { checkout in
        PickRow(selected: form?.checkout == checkout.dir, title: checkout.name, detail: checkout.detail, badge: nil) {
          form?.checkout = checkout.dir
        }
      }
    default:
      EmptyView()
    }
  }

  @ViewBuilder private func modelRow(_ runtime: SpawnSheet.Runtime) -> some View {
    if runtime.custom {
      Suggested(label: "Model", text: bind(\.model), placeholder: runtime.modelDefault, suggestions: runtime.models.map(\.id))
    } else {
      Picker("Model", selection: bind(\.model)) {
        Text(runtime.modelDefault).tag("")
        Divider()
        ForEach(runtime.models) { Text($0.label).tag($0.id) }
      }
    }
  }

  @ViewBuilder private func effortRow(_ runtime: SpawnSheet.Runtime) -> some View {
    if runtime.custom {
      Suggested(label: "Effort", text: bind(\.effort), placeholder: runtime.effortDefault, suggestions: runtime.efforts)
    } else {
      Picker("Effort", selection: bind(\.effort)) {
        Text(runtime.effortDefault).tag("")
        if !runtime.efforts.isEmpty { Divider() }
        ForEach(runtime.efforts, id: \.self) { Text($0).tag($0) }
      }
    }
  }

  @ViewBuilder private func extensionRow(_ field: SpawnSheet.Field) -> some View {
    if let options = field.options {
      Picker(field.label, selection: bind(field: field)) {
        Text(field.hint ?? "None").tag("")
        if !options.isEmpty { Divider() }
        ForEach(options, id: \.value) { option in
          Text(option.hint.map { "\(option.label) — \($0)" } ?? option.label).tag(option.value)
        }
      }
    } else {
      TextField(field.label, text: bind(field: field), prompt: Text(field.hint ?? "Optional")).autocorrectionDisabled()
    }
  }

  // MARK: Footer

  private var footer: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let sheet {
        summary(sheet).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          .accessibilityLabel("Start will: " + sheet.summary.map { $0.map(\.text).joined() }.joined(separator: ", "))
      }
      if let message = failure ?? sheet?.problems.first(where: { $0 != sheet?.callsignWhy && $0 != sheet?.nameWhy }) {
        Label(message, systemImage: "exclamationmark.triangle.fill")
          .font(.callout).foregroundStyle(.red).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Spacer()
        Button("Cancel") { cancel() }.keyboardShortcut(.cancelAction).disabled(busy)
        Button { start() } label: {
          HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small) }
            Text(busy ? "Starting…" : "Start Worker")
          }
        }
        .keyboardShortcut(.return, modifiers: .command)
        .buttonStyle(.borderedProminent)
        .disabled(busy || sheet?.request == nil || sheet?.problems.isEmpty == false || form == nil)
        .help("Start the worker (⌘↩)")
      }
    }
    .padding(.horizontal, 20).padding(.vertical, 14)
  }

  private func summary(_ sheet: SpawnSheet) -> Text {
    sheet.summary.enumerated().reduce(Text("")) { line, fact in
      let runs = fact.element.reduce(Text("")) { $0 + ($1.bold ? Text($1.text).bold().foregroundColor(.primary) : Text($1.text)) }
      return fact.offset == 0 ? runs : line + Text("  ·  ") + runs
    }
  }

  // MARK: Actions

  private func start() {
    guard let request = sheet?.request, sheet?.problems.isEmpty == true else { return }
    busy = true
    failure = nil
    Task {
      do { try await space.start(request) }
      catch {
        failure = error.localizedDescription
        AccessibilityNotification.Announcement(error.localizedDescription).post()
      }
      busy = false
    }
  }

  /**
   * Closes the sheet, its words handed to what keeps them first. Words nothing could keep keep it open once, saying
   * why, as the page's form opens again on them; a second close lets them go, said in a toast.
   */
  private func cancel() {
    guard let text = form?.prompt else { return dismiss() }
    busy = true
    failure = nil
    Task {
      let unkept = await space.keepUnsent(floor: floor, text: text)
      busy = false
      guard let unkept else { return dismiss() }
      if again { space.toast(unkept); return dismiss() }
      again = true
      failure = unkept
      AccessibilityNotification.Announcement(unkept).post()
    }
  }

  private func openSource(_ subject: String) {
    guard let typed = form?.prompt else { return }
    busy = true
    failure = nil
    Task {
      defer { busy = false }
      do {
        let opened = try await space.openSource(floor: floor, subject: subject, typed: typed)
        if let text = opened.text { form?.prompt = text; promptFocused = true; again = false }
        else { failure = opened.unkept ?? opened.error ?? "That item can’t be opened." }
        // What the sheet is now open on shows in the menu and the header.
        revision += 1
      } catch { failure = error.localizedDescription }
    }
  }

  private func attach() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = true
    panel.message = "Their paths go in the prompt."
    panel.prompt = "Attach"
    guard panel.runModal() == .OK else { return }
    type(paths: panel.urls)
  }

  /** Paths go in the prompt as on a terminal: one with a space or quote is quoted for the shell. */
  private func type(paths urls: [URL]) {
    let paths = urls.filter(\.isFileURL).map { url -> String in
      let path = url.path
      return path.rangeOfCharacter(from: .init(charactersIn: " '\"\\$`!*?()[]{}&;<>|#~")) == nil ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    guard !paths.isEmpty, var current = form else { return }
    let joined = paths.joined(separator: " ")
    current.prompt += current.prompt.isEmpty || current.prompt.hasSuffix(" ") || current.prompt.hasSuffix("\n") ? joined : " " + joined
    form = current
    promptFocused = true
  }
}

/** The three places a worker can start, side by side, each saying what picking it means and why it can't be picked. */
private struct WhereChoices: View {
  let choices: [SpawnSheet.Where]
  let selected: String
  let pick: (String) -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      ForEach(choices) { choice in
        let on = choice.id == selected
        Button { pick(choice.id) } label: {
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
              Image(systemName: icon(choice.id)).font(.system(size: 14, weight: .medium))
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
              Text(choice.title).font(.callout.weight(.semibold)).lineLimit(1)
              Spacer(minLength: 0)
              if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
            }
            Text(choice.detail).font(.caption).foregroundStyle(.secondary)
              .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            if let aside = choice.aside {
              Text(aside).font(.caption2.weight(.medium))
                .foregroundStyle(choice.enabled ? Color.secondary : Color.orange)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
          }
          .padding(10)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .background(on ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: on ? 1.5 : 1))
          .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(!choice.enabled)
        .opacity(choice.enabled ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.title)
        .accessibilityValue([choice.detail, choice.aside].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .help(choice.enabled ? choice.detail : choice.aside ?? choice.detail)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  private func icon(_ id: String) -> String {
    switch id {
    case "new": "arrow.triangle.branch"
    case "worktree": "square.stack.3d.up"
    default: "house"
    }
  }
}

/** One of several places under a choice of where, picked like a radio button. */
private struct PickRow: View {
  let selected: Bool
  let title, detail: String
  let badge: String?
  let pick: () -> Void

  var body: some View {
    Button(action: pick) {
      HStack(spacing: 10) {
        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
          .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        Text(title).fontWeight(.medium).lineLimit(1)
        Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 8)
        if let badge {
          Text(badge).font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
  }
}

/**
 * A field that takes any text, its runtime's list offered as suggestions: a runtime whose list may miss models it runs
 * (an opencode model the user defined) still starts one typed.
 */
private struct Suggested: View {
  let label: String
  @Binding var text: String
  let placeholder: String
  let suggestions: [String]

  var body: some View {
    LabeledContent(label) {
      HStack(spacing: 4) {
        TextField(label, text: $text, prompt: Text(placeholder)).labelsHidden().autocorrectionDisabled()
          .multilineTextAlignment(.trailing)
        if !suggestions.isEmpty {
          Menu {
            Button("Default") { text = "" }
            Divider()
            ForEach(suggestions, id: \.self) { item in Button(item) { text = item } }
          } label: { Image(systemName: "chevron.up.chevron.down") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("\(label) suggestions")
        }
      }
    }
  }
}

/** Why a field's value can't start a worker, under the field. Nothing while it can. */
private struct FieldProblem: View {
  let text: String

  var body: some View {
    if !text.isEmpty {
      Label(text, systemImage: "exclamationmark.circle.fill")
        .font(.caption).foregroundStyle(.red)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
