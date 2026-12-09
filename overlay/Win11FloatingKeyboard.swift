// Floating keyboard button appended to VMWindowView.swift.
// Tapping it toggles the system keyboard exactly like UTM's toolbar key.

@MainActor
struct Win11FloatingKeyboardModifier: ViewModifier {
    @Binding var state: VMWindowState

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottomTrailing) {
            if state.isRunning {
                Button {
                    state.isKeyboardRequested = !state.isKeyboardShown
                } label: {
                    Image(systemName: "keyboard")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                        .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 22)
                .padding(.bottom, 56)
                .accessibilityLabel("Keyboard")
            }
        }
    }
}
