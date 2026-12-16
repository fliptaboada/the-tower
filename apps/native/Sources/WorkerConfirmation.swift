import AppKit
import SwiftUI

/**
 * Asks before a worker action that takes workers off duty (Send Home, Let Go), as the page's ask does: the question,
 * each worker it ends, who is mid-turn, and what going ahead means. Return goes ahead while the offer still stands,
 * Escape cancels. The sheet shows the action it was opened on; a changed offer is reviewed again, never run in its place.
 */
struct WorkerConfirmationDialog: ViewModifier {
  let space: Workspace

  func body(content: Content) -> some View {
    content.sheet(isPresented: Binding(
      get: { space.confirmation != nil },
      set: { if !$0 { space.confirmation = nil } }
    )) {
      if let request = space.confirmation { WorkerConfirmation(space: space, request: request) }
    }
  }
}

private struct WorkerConfirmation: View {
  let space: Workspace
  let request: WorkerRequest

  private var card: Worker? { space.board?.worker(request.workerID) }
  /** What the worker offers now under the same verb, which may name another crew than the one asked about. */
  private var current: Worker.Action? { card?.actions.first { $0.id == request.action.id } }
  private var offered: Bool { current == request.action }
  private var ready: Bool { offered && space.canManageWorkers }
  private var crew: [Worker.Action.Confirm.Member] { request.action.confirm?.crew ?? [] }
  private var busy: [Worker.Action.Confirm.Member] { crew.filter(\.working) }
  private var sendsHome: Bool { request.action.id == "send-home" }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Image(systemName: sendsHome ? "house" : "archivebox")
          .font(.title2).foregroundStyle(.secondary).frame(width: 28).accessibilityHidden(true)
        Text(request.title).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
      }
      if !crew.isEmpty { roster }
      if !busy.isEmpty {
        Label(busySentence, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      }
      Text(means).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let blocked { blockedNote(blocked) }
      HStack(spacing: 10) {
        Spacer()
        Button("Cancel", role: .cancel) { space.confirmation = nil }
          .keyboardShortcut(.cancelAction)
        Button(request.action.label, action: confirm)
          .keyboardShortcut(.defaultAction)
          .disabled(!ready)
          .help(request.action.buttonHelp)
      }
    }
    .padding(22)
    .frame(width: 460)
  }

  /** Each worker that goes off duty, the one acted on marked when it is one of several. */
  private var roster: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(sendsHome ? (crew.count == 1 ? "Goes home" : "\(crew.count) go home") : "Goes to the archive")
        .font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(Array(crew.enumerated()), id: \.element.id) { index, member in
            if index > 0 { Divider().padding(.leading, 12) }
            row(member)
          }
        }
      }
      .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: crew.count <= 6)
    }
    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
  }

  private func row(_ member: Worker.Action.Confirm.Member) -> some View {
    HStack(spacing: 8) {
      Circle().fill(member.working ? Color.orange : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
        .accessibilityHidden(true)
      Text(member.callsign).font(.body.monospaced().weight(.semibold))
      Text(member.status).foregroundStyle(member.working ? .orange : .secondary)
      Spacer(minLength: 8)
      if member.target && crew.count > 1 {
        Text("This worker").font(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 12).padding(.vertical, 7)
    .accessibilityElement(children: .combine)
  }

  /** The page's line on who is mid-turn: going ahead stops their turn. */
  private var busySentence: String {
    busy.map(\.callsign).joined(separator: ", ") + (busy.count == 1 ? " is" : " are") + " working right now."
  }

  /** What going ahead means, the last paragraph of the shared ask; the action's hint when it brings none. */
  private var means: String { request.action.confirm?.means ?? request.detail }

  /** Why Return does nothing now, said so it can be fixed. */
  private var blocked: String? {
    if !space.online { return "Tower is offline. Reconnect to \(request.action.label.lowercased())." }
    if space.board?.problem != nil { return "Tower’s config has a problem. Fix it before managing workers." }
    if card == nil || current == nil {
      return "\(card?.callsign ?? "This worker") no longer offers \(request.action.label). Cancel and check its status."
    }
    if !offered { return "Who this reaches changed since the dialog opened. Review the new list before going ahead." }
    if !space.canManageWorkers { return "Another worker action is still running. Wait for it to finish." }
    return nil
  }

  private func blockedNote(_ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Label(text, systemImage: "info.circle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      if let current, !offered, space.online {
        Spacer(minLength: 0)
        Button("Review") { space.confirmation = WorkerRequest(workerID: request.workerID, action: current) }
      }
    }
  }

  private func confirm() {
    // A held key that repeats into the new sheet must not answer it: only a fresh press or a click goes ahead.
    if NSApp.currentEvent?.type == .keyDown, NSApp.currentEvent?.isARepeat == true { return }
    guard ready else { return }
    space.confirmation = nil
    space.run(request)
  }
}
