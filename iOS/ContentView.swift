import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var link: PhoneLink
    @AppStorage("hasSeenTour") private var hasSeenTour = false

    var body: some View {
        Group {
            if link.isConnected {
                MainTabs()
            } else {
                NavigationStack {
                    MacListView().navigationTitle("Mando")
                }
            }
        }
        .onChange(of: orientations, initial: true) { _, mask in Orientation.lock(mask) }
        .fullScreenCover(isPresented: Binding(get: { !hasSeenTour }, set: { hasSeenTour = !$0 })) {
            OnboardingView { hasSeenTour = true }
        }
        .sheet(isPresented: $link.showingPicker) {
            NavigationStack {
                MacListView()
                    .navigationTitle("Macs")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { link.showingPicker = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $link.showingEditions) {
            NavigationStack {
                MacEditions()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { link.showingEditions = false }
                        }
                    }
            }
        }
    }

    /// Remote control is always portrait, gamepad always landscape; screen and terminal either way.
    private var orientations: UIInterfaceOrientationMask {
        guard link.isConnected else { return .allButUpsideDown }
        switch link.mode {
        case .control: return .portrait
        case .gamepad: return .landscape
        case .screen, .terminal: return .allButUpsideDown
        }
    }
}

/// The four sections as tabs, always in the same place. Screen and gamepad take the whole screen
/// (no tab bar) and their close button returns to the tab you came from.
private struct MainTabs: View {
    @EnvironmentObject private var link: PhoneLink

    var body: some View {
        TabView(selection: $link.mode) {
            Tab("Control", systemImage: "appletvremote.gen4", value: PhoneLink.Mode.control) {
                RemoteControlView()
            }
            Tab("Screen", systemImage: "display", value: PhoneLink.Mode.screen) {
                RemoteView().toolbarVisibility(.hidden, for: .tabBar)
            }
            Tab("Terminal", systemImage: "apple.terminal", value: PhoneLink.Mode.terminal) {
                if link.isStoreMac {
                    SSHTerminalsView(ssh: link.ssh, store: link.terminals)
                } else {
                    TerminalsView(store: link.terminals)
                }
            }
            Tab("Gamepad", systemImage: "gamecontroller", value: PhoneLink.Mode.gamepad) {
                GamepadView().toolbarVisibility(.hidden, for: .tabBar)
            }
        }
        .sensoryFeedback(.selection, trigger: link.mode)
    }
}

extension View {
    /// Title for the sections with a bar: the connected Mac, with a menu to switch Macs or disconnect.
    /// They all use the system bar, so nothing moves when switching tabs.
    func macTitle() -> some View { modifier(MacTitle()) }
}

private struct MacTitle: ViewModifier {
    @EnvironmentObject private var link: PhoneLink
    @State private var showingHelp = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(link.macName ?? "Mac")
            .navigationSubtitle("Connected")  // the bar ignores color: a dot would show up gray
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleMenu {
                ForEach(link.recents.filter { $0.name != link.macName }, id: \.name) { mac in
                    Button(mac.name, systemImage: "desktopcomputer") { link.connect(mac) }
                }
                Button("All Macs…", systemImage: "list.bullet") { link.showingPicker = true }
                Button("Help", systemImage: "questionmark.circle") { showingHelp = true }
                Divider()
                Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { link.disconnect() }
            }
            .sheet(isPresented: $showingHelp) { SetupGuide() }
    }
}

/// Orientations allowed for the screen being shown.
enum Orientation {
    static var allowed: UIInterfaceOrientationMask = .allButUpsideDown

    static func lock(_ mask: UIInterfaceOrientationMask) {
        allowed = mask
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Orientation.allowed
    }
}

// MARK: - Macs

/// List of Macs: recents, the ones on the network and connect by IP. Used as the main screen
/// and as a sheet to switch Macs while connected.
struct MacListView: View {
    @EnvironmentObject private var link: PhoneLink
    @State private var showingHelp = false

    var body: some View {
        List {
            switch link.status {
            case .connecting(let name):
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name.hasPrefix("Reconnecting") ? "\(name)…" : "Connecting to \(name)…")
                                .font(.body.weight(.medium))
                            Text("If this is the first time, the Mac will show a code.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Cancel") { link.disconnect() }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            case .pairing(let name, let wrong):
                Section {
                    PairingCodeEntry(macName: name, wrongCode: wrong)
                } footer: {
                    Text("Mando shows the code on \(name). You only need to do this once.")
                }
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    if let last = link.recents.first {
                        Button("Try \(last.name) Again", systemImage: "arrow.clockwise") { link.connect(last) }
                    }
                }
            default: EmptyView()
            }

            if link.recents.isEmpty, !link.isConnected {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "macbook.and.iphone")
                            .font(.system(size: 44, weight: .light))
                            .foregroundStyle(.tint)
                            .symbolEffect(.breathe)
                        Text("Control your Mac from your iPhone").font(.headline)
                        Text("You need Mando on your Mac too, from the Mac App Store or GitHub. Open it, then pick your Mac below or enter its IP address.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("How to Connect", systemImage: "questionmark.circle") { showingHelp = true }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            }

            if !link.recents.isEmpty {
                Section("Recent") {
                    ForEach(link.recents, id: \.name) { mac in
                        let online = mac.address != nil || link.found.contains { $0.name == mac.name }
                        Button { link.connect(mac) } label: {
                            row(mac.name, detail: mac.address ?? (online ? "On this network" : "Unavailable"),
                                current: mac.name == link.macName, online: online)
                        }
                        .disabled(!online)
                    }
                }
            }

            Section("On This Network") {
                let others = link.found.filter { f in !link.recents.contains { $0.name == f.name } }
                if link.found.isEmpty {
                    Label {
                        Text("Searching…").foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "wifi").symbolEffect(.variableColor.iterative)
                    }
                } else if others.isEmpty {
                    Text("No other Macs.").foregroundStyle(.secondary)
                }
                ForEach(others) { mac in
                    Button { link.connect(mac) } label: {
                        row(mac.name, detail: "On this network", current: false, online: true)
                    }
                }
            }

            Section {
                TextField("IP or name (local network or VPN)", text: $link.manualAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .onSubmit { link.connectManual() }
                Button("Connect") { link.connectManual() }
                    .disabled(link.manualAddress.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text("Connect by IP")
            } footer: {
                Text("Mando must be open on the Mac. Its addresses are listed in its menu.")
            }

            if link.isConnected {
                Section {
                    Button("Disconnect", role: .destructive) {
                        link.showingPicker = false
                        link.disconnect()
                    }
                }
            }
        }
        .toolbar {
            // With no recents, help is already in the welcome card.
            if !link.recents.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Help", systemImage: "questionmark.circle") { showingHelp = true }
                }
            }
        }
        .sheet(isPresented: $showingHelp) { SetupGuide() }
    }

    private func row(_ name: String, detail: String, current: Bool, online: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
                .font(.title3)
                .foregroundStyle(online ? Color.accentColor : .secondary)
                .frame(width: 32)
                .overlay(alignment: .bottomTrailing) {
                    if online { Circle().fill(.green).frame(width: 8, height: 8) }
                }
            VStack(alignment: .leading, spacing: 2) {
                // Fixed color: inside a Button, .primary takes the accent color and the row looks like a link.
                Text(name).foregroundStyle(online ? Color.primary : Color.secondary)
                Text(detail).font(.caption).foregroundStyle(Color.secondary)
            }
            Spacer()
            if current { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
        }
    }
}

// MARK: - Remote screen

private struct RemoteView: View {
    @EnvironmentObject private var link: PhoneLink
    @StateObject private var controls = RemoteControls()
    @State private var toastText: String?
    @State private var toastID = 0
    /// Controls tucked into a small corner button (the default in extra display mode).
    @State private var collapsed = false

    var body: some View {
        RemoteScreen(link: link, controls: controls)
            .ignoresSafeArea()
            .overlay(alignment: .top) {
                if let text = link.hostError ?? toastText {
                    Text(text)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // In portrait the video is small: the free space explains how to use it.
            .overlay {
                GeometryReader { geo in
                    if geo.size.height > geo.size.width, !controls.keyboard, !link.extending {
                        VStack(spacing: 8) {
                            Label("Rotate for a bigger view", systemImage: "rotate.right")
                                .font(.subheadline.weight(.semibold))
                            Text(controls.trackpad ? "Drag to move the pointer · Tap to click · Pinch to zoom"
                                                   : "Tap where you want to click · Pinch to zoom")
                                .font(.footnote)
                        }
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .position(x: geo.size.width / 2, y: geo.size.height * 0.2)
                    }
                }
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                // While typing, special keys sit on the keyboard and the capsule would be in the way.
                if !controls.keyboard && !collapsed {
                    FloatingControls(controls: controls, toast: show) { collapsed = true }
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !controls.keyboard && collapsed {
                    Button { collapsed = false } label: {
                        // Looks small, but the touch area is 44 pt: a missed tap would go to the Mac as a click.
                        Image(systemName: "chevron.up")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .glassEffect(.regular, in: .circle)
                            .opacity(0.6)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show controls")
                    .transition(.opacity)
                }
            }
            .onChange(of: link.extending, initial: true) { _, on in collapsed = on }
            .animation(.snappy, value: collapsed)
            .animation(.snappy, value: controls.keyboard)
            .animation(.snappy, value: toastText)
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
    }

    private func show(_ text: String) {
        toastID += 1
        let id = toastID
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if toastID == id { toastText = nil } }
    }
}

/// The 6 digits the Mac shows the first time. Sent automatically once the sixth is typed.
private struct PairingCodeEntry: View {
    @EnvironmentObject private var link: PhoneLink
    let macName: String
    let wrongCode: Bool
    @State private var code = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            Text("Enter the code shown on \(macName)")
                .font(.headline)
                .multilineTextAlignment(.center)
            TextField("000000", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                .kerning(6)
                .multilineTextAlignment(.center)
                .focused($focused)
                .accessibilityLabel("Pairing code")
                .onChange(of: code) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(6))
                    if digits != new { code = digits }
                    guard digits.count == 6 else { return }
                    link.sendPairingCode(digits)
                    code = ""
                }
            if wrongCode {
                Text("That code didn't match. Try again.")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button("Cancel") { link.disconnect() }
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onAppear { focused = true }
        .sensoryFeedback(.error, trigger: wrongCode) { _, new in new }
    }
}
