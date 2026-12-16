import SwiftUI

/** What a toast tells. Each telling is its own, so the same words told again show anew. */
struct Told: Equatable, Identifiable {
  let id = UUID()
  let text: String
}

/**
 * The toast under the toolbar: a few words on what just happened, gone after `Toast.seconds` as the page's toasts go
 * (`src/shared/toasts.ts`), and never while the pointer is on it. A click dismisses it. VoiceOver reads it as it comes.
 * What must be read or acted on is no toast: a notice or an issue is a bar that stays.
 */
struct Toast: View {
  static let seconds = 4.0
  let told: Told
  let dismiss: () -> Void
  @State private var hovering = false

  var body: some View {
    Text(told.text)
      .font(.callout).lineLimit(3).multilineTextAlignment(.center)
      .padding(.vertical, 8).padding(.horizontal, 14)
      .background(.regularMaterial, in: Capsule())
      .overlay(Capsule().strokeBorder(.separator))
      .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
      .frame(maxWidth: 460)
      .onHover { hovering = $0 }
      .onTapGesture(perform: dismiss)
      .onAppear { AccessibilityNotification.Announcement(told.text).post() }
      .task(id: hovering) {
        guard !hovering else { return }
        try? await Task.sleep(for: .seconds(Toast.seconds))
        if !Task.isCancelled { dismiss() }
      }
  }
}

extension View {
  /** Floats `space`'s toast over the top of this view, just under the toolbar, where it covers no footer or composer. */
  func toasts(_ space: Workspace) -> some View {
    overlay(alignment: .top) {
      if let told = space.told {
        Toast(told: told) {
          withAnimation(.easeOut(duration: 0.2)) { if space.told == told { space.told = nil } }
        }
        .id(told.id)
        .padding(.top, 10).padding(.horizontal, 24)
        .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
    .animation(.easeOut(duration: 0.2), value: space.told)
  }
}
