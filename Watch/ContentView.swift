import SwiftUI

/// Home: media controls, like Now Playing. Trackpad and keys open from the buttons at the bottom.
struct ContentView: View {
    @StateObject private var link = WatchLink()
    @Environment(\.scenePhase) private var phase
    @State private var crown = 0.0
    @FocusState private var focused: Bool
    /// Fine steps (1/4 of the normal macOS step) per crown detent: higher = more volume per haptic tick.
    private let finePerNotch = 2.0

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    transport("backward.fill", "Previous", .previous)
                    Button { link.send(.playPause) } label: {
                        Image(systemName: "playpause.fill").font(.body)
                            .foregroundStyle(.black)
                            .frame(width: 46, height: 46)
                            .background(.white, in: .circle)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Play or Pause")
                    transport("forward.fill", "Next", .next)
                }
                .frame(maxHeight: .infinity)

                HStack(spacing: 0) {
                    volume("speaker.minus.fill", "Volume Down", .volumeDown).buttonRepeatBehavior(.enabled)
                    volume("speaker.slash.fill", "Mute", .mute)
                    volume("speaker.plus.fill", "Volume Up", .volumeUp).buttonRepeatBehavior(.enabled)
                }
                .background(.white.opacity(0.14), in: .capsule)

                // Labeled and part of the content: the system bottom bar overlapped the volume controls.
                HStack(spacing: 6) {
                    section("Mouse", "cursorarrow") { TrackpadPage(link: link) }
                    section("Keys", "keyboard") { KeysPage(link: link) }
                }
            }
            .padding(.horizontal, 6)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear { focused = true }
            .digitalCrownRotation($crown, from: 0, through: 100, by: 1, sensitivity: .low,
                                  isContinuous: true, isHapticFeedbackEnabled: true)
            .onChange(of: crown) { old, new in
                link.volume(steps: crownDelta(old, new) * finePerNotch)
            }
            .linkTitle(link.mac.isEmpty ? "Mando" : link.mac, link)
        }
        .tint(.white)
        .onChange(of: phase) { _, new in if new == .active { link.connect() } }
    }

    private func section<D: View>(_ title: String, _ icon: String, @ViewBuilder _ destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) {
            Label(title, systemImage: icon).font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(.white.opacity(0.14), in: .capsule)
        }
        .buttonStyle(PressStyle())
    }

    private func transport(_ icon: String, _ label: String, _ key: MediaKey) -> some View {
        Button { link.send(key) } label: {
            Image(systemName: icon).font(.title3)
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    private func volume(_ icon: String, _ label: String, _ key: MediaKey) -> some View {
        Button { link.send(key) } label: {
            Image(systemName: icon).font(.body)
                .frame(maxWidth: .infinity, minHeight: 36)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// The crown runs over a continuous 0...100 range: this corrects the jump when it wraps around.
private func crownDelta(_ old: Double, _ new: Double) -> Double {
    let d = new - old
    return d > 50 ? d - 100 : d < -50 ? d + 100 : d
}

/// Shrinks and dims when pressed.
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private extension View {
    /// The screen title; if the connection fails, an orange notice replaces it.
    func linkTitle(_ title: String, _ link: WatchLink) -> some View {
        navigationTitle {
            Text(link.status.isEmpty ? title : link.status)
                .foregroundStyle(link.status.isEmpty ? Color.white : .orange)
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Trackpad: drag moves, tap clicks, the crown scrolls. Right click sits below, outside the touch area.
private struct TrackpadPage: View {
    @ObservedObject var link: WatchLink
    @State private var crown = 0.0
    @State private var last = CGSize.zero
    @State private var start = Date()
    @State private var moved = 0.0
    /// Where the finger is (nil = not touching).
    @State private var finger: CGPoint?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            pad
            Button { link.send(.click(right: true)) } label: {
                Text("Right Click").font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(.white.opacity(0.14), in: .capsule)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 6)
        .linkTitle("Trackpad", link)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .digitalCrownRotation($crown, from: 0, through: 100, by: 1, sensitivity: .medium,
                              isContinuous: true, isHapticFeedbackEnabled: false)
        .onChange(of: crown) { old, new in
            // Acceleration: turning fast covers much more.
            let d = crownDelta(old, new)
            link.scroll(dy: -d * 12 * (1 + min(abs(d) / 2, 2)))
        }
    }

    private var pad: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(.white.opacity(finger == nil ? 0.1 : 0.14))
            .overlay {
                if let finger {
                    Circle().fill(.white.opacity(0.35)).frame(width: 30, height: 30).position(finger)
                } else {
                    Text("Drag to move\nTap to click\nCrown scrolls")
                        .font(.caption2).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if finger == nil { last = .zero; moved = 0; start = Date() }
                    finger = g.location
                    let dx = g.translation.width - last.width, dy = g.translation.height - last.height
                    last = g.translation
                    moved += abs(dx) + abs(dy)
                    // Acceleration: slow to aim, fast to cross the screen.
                    let gain = 1.5 + min(hypot(dx, dy) / 4, 3.5)
                    link.move(dx: dx * gain, dy: dy * gain)
                }
                .onEnded { _ in
                    if moved < 6, Date().timeIntervalSince(start) < 0.4 { link.send(.click(right: false)) }
                    finger = nil
                })
            .accessibilityLabel("Trackpad")
            .accessibilityAddTraits(.allowsDirectInteraction)
            .accessibilityAction { link.send(.click(right: false)) }
    }
}

/// 3x3 grid like on the iPhone: arrow cross with Return in the middle and handy keys in the corners.
private struct KeysPage: View {
    @ObservedObject var link: WatchLink

    var body: some View {
        Grid(horizontalSpacing: 5, verticalSpacing: 5) {
            GridRow {
                key("escape", "Escape", .special(.escape), text: "esc")
                arrow("chevron.up", "Up", .up)
                key("rectangle.3.group", "Mission Control", .system(.missionControl))
            }
            GridRow {
                arrow("chevron.left", "Left", .left)
                key("return", "Return", .special(.return), primary: true)
                arrow("chevron.right", "Right", .right)
            }
            GridRow {
                key("delete.left", "Delete", .special(.delete))
                arrow("chevron.down", "Down", .down)
                key("space", "Space", .special(.space))
            }
            // Opens the watch keyboard (or dictation) and types the text on the Mac.
            TextFieldLink(prompt: Text("Type on your Mac")) {
                Label("Type", systemImage: "keyboard").font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.22), in: .rect(cornerRadius: 13, style: .continuous))
            } onSubmit: { text in
                link.send(.text(text))
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 6)
        .linkTitle("Keys", link)
    }

    private func arrow(_ icon: String, _ label: String, _ k: SpecialKey) -> some View {
        key(icon, label, .special(k), fill: 0.22).buttonRepeatBehavior(.enabled)
    }

    private func key(_ icon: String, _ label: String, _ command: RemoteCommand,
                     fill: Double = 0.1, primary: Bool = false, text: String? = nil) -> some View {
        Button { link.send(command) } label: {
            Group {
                if let text { Text(text) } else { Image(systemName: icon) }
            }
                .font(.body.weight(.semibold))
                .foregroundStyle(primary ? .black : .white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(primary ? 1 : fill), in: .rect(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

#Preview { ContentView() }
