import SwiftUI
import ServiceManagement
#if APPSTORE
/// The App Store handles updates; this empty stand-in keeps the views' signatures the same.
struct SPUUpdater {}
#else
import Sparkle
#endif

/// The same executable serves as the app (menu bar) and as the background terminal process.
@main
enum Launcher {
    static func main() {
#if !APPSTORE
        if CommandLine.arguments.contains(TerminalDaemon.argument) { TerminalDaemon.run() }
#endif
        MacRemoteApp.main()
    }
}

struct MacRemoteApp: App {
    @StateObject private var host = RemoteHost()
#if APPSTORE
    private let updater = SPUUpdater()
#else
    private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    private var updater: SPUUpdater { controller.updater }
#endif

    var body: some Scene {
        MenuBarExtra {
            HostPanel(host: host, updater: updater)
        } label: {
            Image(nsImage: mandoGlyph(height: 17, active: !host.phones.isEmpty))
                .accessibilityLabel(host.phones.isEmpty ? "Mando" : "Mando, connected")
        }
        .menuBarExtraStyle(.window)

        // Without permissions (first run, or macOS forgot them) the app explains itself instead of hiding in the menu bar.
        Window("Welcome to Mando", id: "welcome") {
            WelcomeView(host: host)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(Injector.hasAccess && CGPreflightScreenCaptureAccess() ? .suppressed : .presented)
    }
}

/// The cursor from the Mando icon as a template image: filled when an iPhone is connected, outline only otherwise.
/// Same geometry as tools/draw-icon-logo.swift (units of 11.2 x 18.4).
func mandoGlyph(height: CGFloat, active: Bool) -> NSImage {
    let line: CGFloat = active ? 0 : max(1, height / 12)
    let unit = (height - line) / 18.4
    let size = NSSize(width: ceil(11.2 * unit + line), height: height)
    let image = NSImage(size: size, flipped: true) { _ in
        let raw: [(CGFloat, CGFloat)] = [(0, 0), (0, 16), (3.7, 12.6), (6.1, 18.4), (9.0, 17.2), (6.6, 11.6), (11.2, 11.6)]
        let pts = raw.map { CGPoint(x: line / 2 + $0.0 * unit, y: line / 2 + $0.1 * unit) }
        let r = 1.13 * unit
        let radii = [r * 1.3, r, r * 0.35, r * 0.9, r * 0.9, r * 0.35, r]
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (pts[6].x + pts[0].x) / 2, y: (pts[6].y + pts[0].y) / 2))
        for i in pts.indices {
            path.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: radii[i])
        }
        path.closeSubpath()
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.addPath(path)
        if active {
            ctx.setFillColor(.black)
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(.black)
            ctx.setLineWidth(line)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        return true
    }
    image.isTemplate = true
    return image
}

private var appVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}

// MARK: - Welcome

/// First-run window using the metrics of Zoundry's WelcomeView.
struct WelcomeView: View {
    @ObservedObject var host: RemoteHost
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            VStack(spacing: 6) {
                Text("Welcome to Mando")
                    .font(.title2)
                    .fontWeight(.semibold)
                Text("Control this Mac from your iPhone")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                PermissionRows(host: host, showGranted: true)
                LaunchAtLoginRow()
            }
            Text("Mando lives in the menu bar. Open the app on your iPhone and pick this Mac.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Get Started") { dismissWindow(id: "welcome") }
                .buttonStyle(.bordered)
                .keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(width: 340)
        .onAppear { NSApp.activate() }
    }
}

// MARK: - Menu bar panel

/// The icon's panel, with the metrics and animations of Zoundry's MenuBarView/SettingsView.
struct HostPanel: View {
    @ObservedObject var host: RemoteHost
    let updater: SPUUpdater
    @State private var showingSettings = false
    /// Only the App Store build has a row that opens this page.
    @State private var showingEdition = false
    /// As in Zoundry: the first time the panel opens it shows the tour instead of the menu.
    @AppStorage("hasSeenTour") private var hasSeenTour = false
    /// This state is what gets animated; the stored one (AppStorage) changes without a transaction and would jump.
    @State private var tourDismissed = false
    @State private var mainFromTrailing = false
    private var showTour: Bool { !hasSeenTour && !tourDismissed }

    var body: some View {
        ZStack {
            if showTour {
                TourView {
                    mainFromTrailing = true
                    withAnimation(.easeInOut(duration: 0.3)) { tourDismissed = true }
                    hasSeenTour = true
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.asymmetric(insertion: .opacity,
                                        removal: .move(edge: .leading).combined(with: .opacity)))
            } else if showingSettings {
                SettingsPage(host: host, updater: updater, back: {
                    withAnimation(.easeInOut(duration: 0.3)) { showingSettings = false }
                }, showTour: {
                    hasSeenTour = false  // tourDismissed is still true: this alone changes nothing on screen
                    mainFromTrailing = false
                    withAnimation(.easeInOut(duration: 0.3)) {
                        tourDismissed = false
                        showingSettings = false
                    }
                })
                .fixedSize(horizontal: false, vertical: true)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .trailing).combined(with: .opacity)))
            } else if showingEdition {
#if APPSTORE
                StoreEditionPage {
                    withAnimation(.easeInOut(duration: 0.3)) { showingEdition = false }
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .trailing).combined(with: .opacity)))
#endif
            } else {
                MainPage(host: host, openEdition: {
                    withAnimation(.easeInOut(duration: 0.3)) { showingEdition = true }
                }) {
                    withAnimation(.easeInOut(duration: 0.3)) { showingSettings = true }
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.asymmetric(insertion: .move(edge: mainFromTrailing ? .trailing : .leading).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
                .onAppear { mainFromTrailing = false }
            }
        }
        .frame(width: 300)
        .clipped()
        .onDisappear {
            showingSettings = false
            showingEdition = false
        }
    }
}

private struct MainPage: View {
    @ObservedObject var host: RemoteHost
    let openEdition: () -> Void
    let openSettings: () -> Void
    @State private var awayExpanded = false

    private var connected: Bool { !host.phones.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Mando")
                        .font(.headline)
                        .fontWeight(.bold)
                    Text(connected ? "Connected to \(host.phones.joined(separator: ", "))" : "Waiting for an iPhone")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                // Same cursor as the menu bar: filled when connected, outline while waiting.
                Image(nsImage: mandoGlyph(height: 24, active: connected))
                    .foregroundStyle(.primary)
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider()
                .padding(.bottom, 6)
                .padding(.horizontal, 14)

            if connected {
                ForEach(host.phones, id: \.self) { phone in
                    HStack(spacing: 6) {
                        Image(systemName: "iphone")
                            .frame(width: 16, height: 16)
                            .foregroundStyle(.secondary)
                        Text(phone)
                            .font(.subheadline)
                        Spacer()
                        SecondaryButton("Disconnect") { host.disconnectPhone() }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 3)
                }
                SectionDivider()
            }

            if !host.accessibilityOK || !host.screenOK {
                PermissionRows(host: host)
                SectionDivider()
            }

            if let error = host.lastError, !host.screenOK || !connected {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }

            if host.addresses.isEmpty {
                Text("No network connection")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            }
            ForEach(host.addresses, id: \.self) { AddressRow(address: $0) }

            SectionDivider()
            awayFromHome
            SectionDivider()

#if APPSTORE
            MenuRow("App Store Edition...", action: openEdition)
#endif
            MenuRow("Mando Settings...", action: openSettings)
            MenuRow("Quit Mando") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .padding(.bottom, 5)
        }
        .onDisappear { awayExpanded = false }
    }

    /// Expands like Zoundry's Output row. Works with any VPN that gives the Mac an address.
    private var awayFromHome: some View {
        let vpn = host.addresses.first(where: \.isVPN)?.network
        return VStack(spacing: 0) {
            HoverRow(action: { withAnimation(.easeInOut(duration: 0.2)) { awayExpanded.toggle() } }) {
                HStack(spacing: 8) {
                    Text("Away from Home")
                        .font(.body)
                    Spacer()
                    Text(vpn ?? "Not set up")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(awayExpanded ? 90 : 0))
                        .animation(.easeInOut(duration: 0.2), value: awayExpanded)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(vpn != nil
                     ? "Turn on the same VPN on your iPhone. Once your iPhone has connected here at home, it finds this Mac through the VPN on its own."
                     : "Mando works over any VPN, like Tailscale, ZeroTier, WireGuard or your router's. Turn it on here and on your iPhone, then connect once at home.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if vpn == nil {
                    Link("Get Tailscale, the easiest (free)", destination: URL(string: "https://tailscale.com/download")!)
                        .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 5)
            .frame(maxHeight: awayExpanded ? .infinity : 0, alignment: .top)
            .opacity(awayExpanded ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: awayExpanded)
            .clipped()
        }
    }
}

/// An address for connecting by IP: network on the left, IP in gray on the right. Click to copy.
private struct AddressRow: View {
    let address: NetAddress
    @State private var copied = false

    private var ip: String { address.ip }
    private var network: String { address.network }

    var body: some View {
        HoverRow(action: copy) {
            HStack(spacing: 8) {
                Text(network)
                    .font(.body)
                Spacer()
                Text(copied ? "Copied" : ip)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: copied)
            }
        }
        .help("Click to copy")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }
}

// MARK: - Settings

private struct SettingsPage: View {
    @ObservedObject var host: RemoteHost
    let updater: SPUUpdater
    let back: () -> Void
    let showTour: () -> Void
    @State private var autoUpdates = true

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Settings", back: back)

            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 80, height: 80)
                Text("Mando")
                    .font(.headline)
                    .fontWeight(.semibold)
                Text("Version \(appVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 20)

            SectionHeader("General")
            LaunchAtLoginRow()
#if !APPSTORE
            SettingToggle("Automatically check for updates", isOn: $autoUpdates)
                .onAppear { autoUpdates = updater.automaticallyChecksForUpdates }
                .onChange(of: autoUpdates) { _, on in updater.automaticallyChecksForUpdates = on }
#endif
            SettingToggle("Keep Mac awake",
                          info: "So you can reach it from anywhere. It never sleeps while an iPhone is connected.",
                          isOn: $host.noSleep)
            SettingToggle("Only on power adapter",
                          info: "Lets the Mac sleep normally on battery.",
                          isOn: $host.noSleepOnlyOnAC)
                .disabled(!host.noSleep)
                .opacity(host.noSleep ? 1 : 0.4)
#if !APPSTORE
            HoverRow(action: {
                NSApp.activate()
                updater.checkForUpdates()
            }) {
                HStack {
                    Image(systemName: "arrow.trianglehead.2.clockwise")
                        .frame(width: 16, height: 16)
                    Text("Check for Updates")
                        .font(.subheadline)
                    Spacer()
                }
            }
            .padding(.top, 2)
#endif
            HoverRow(action: showTour) {
                HStack {
                    Image(systemName: "sparkles")
                        .frame(width: 16, height: 16)
                    Text("Show Tour Again")
                        .font(.subheadline)
                    Spacer()
                }
            }
            .padding(.top, 2)

            SectionHeader("Devices")
                .padding(.top, 12)
            HStack {
                Text("Trusted iPhones")
                    .font(.subheadline)
                    .fontWeight(.medium)
                Spacer()
                SecondaryButton("Forget All") { host.forgetDevices() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            if !host.accessibilityOK || !host.screenOK {
                SectionHeader("Permissions Required")
                    .padding(.top, 12)
                PermissionRows(host: host)
            }

            Spacer()
        }
        .padding(.bottom, 6)
    }
}

#if APPSTORE
// MARK: - App Store edition

/// What the sandboxed build can't do, and what to do instead.
private struct StoreEditionPage: View {
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "App Store Edition", back: back)

            section("Extra Display",
                    "Not included: macOS only allows it through a private API. To use it, install the full edition.")
            section("Terminal",
                    "Terminals go over SSH. On this Mac, open System Settings > General > Sharing and turn on Remote Login. On your iPhone, open the Terminal tab and sign in with your Mac user name and password. With screen, sessions survive closing the app.")
            section("Pointer",
                    "Your iPhone always draws it as an arrow. To see other shapes, install the full edition.")
            section("Updates", "Updates come from the App Store.")
            section("Full Edition",
                    "Download it from GitHub, or run:\nbrew tap enrique53xd/mando && brew trust enrique53xd/mando && brew install --cask mando\nBefore installing it, quit this one (both use port 7420) and move it to the Trash (both are named Mando).")

            HoverRow(action: {
                NSWorkspace.shared.open(URL(string: "https://github.com/Enrique53xD/mando/releases/latest")!)
            }) {
                HStack {
                    Image(systemName: "arrow.up.right.square")
                        .frame(width: 16, height: 16)
                    Text("Get the Full Edition")
                        .font(.subheadline)
                    Spacer()
                }
            }
        }
        .padding(.bottom, 6)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(spacing: 0) {
            SectionHeader(title)
            Text(text)
                .font(.caption)
                .textSelection(.enabled)  // to copy the brew command
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
        }
        .padding(.bottom, 12)
    }
}
#endif

// MARK: - Shared pieces (copied from Zoundry)

/// Title of a page inside the panel; the whole title goes back to the menu.
private struct PageHeader: View {
    let title: String
    let back: () -> Void
    @State private var backHovered = false

    var body: some View {
        VStack(spacing: 0) {
            Button(action: back) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .fontWeight(.bold)
                    Text(title)
                        .font(.headline)
                        .fontWeight(.bold)
                    Spacer()
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(backHovered ? Color.primary.opacity(0.1) : .clear)
            .cornerRadius(10)
            .padding(.horizontal, 7)
            .padding(.top, 10)
            .onHover { backHovered = $0 }

            Text("Go back to Mando")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            Divider()
                .padding(.bottom, 16)
                .padding(.horizontal, 14)
        }
    }
}

/// Zoundry's highlight: 7/3 inner padding, primary 0.1 background with radius 10, 7 on the sides.
struct HoverRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(hovered ? Color.primary.opacity(0.1) : .clear)
                .cornerRadius(10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 7)
        .onHover { hovered = $0 }
    }
}

/// Zoundry's ContextButtonRow: "Settings..." and "Quit" at the bottom of the panel.
struct MenuRow: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        HoverRow(action: action) { Text(title) }
            .padding(.bottom, 2)
    }
}

/// Secondary action on the right of a row: gray text that turns primary on hover.
struct SecondaryButton: View {
    let title: String
    let action: () -> Void
    @State private var hovered = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(hovered ? .primary : .secondary)
            .onHover { hovered = $0 }
    }
}

struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .textCase(.uppercase)
            .font(.caption)
            .fontWeight(.semibold)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
    }
}

/// Divider between panel sections, as in Zoundry.
struct SectionDivider: View {
    var body: some View {
        Divider()
            .padding(.vertical, 4)
            .padding(.horizontal, 14)
    }
}

/// Setting with a switch on the right; `info` adds the (i) with the explanation.
struct SettingToggle: View {
    let title: String
    var info: String?
    @Binding var isOn: Bool

    init(_ title: String, info: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.info = info
        _isOn = isOn
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
            if let info {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(info)
            }
            Spacer()
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

struct LaunchAtLoginRow: View {
    @State private var on = SMAppService.mainApp.status == .enabled

    var body: some View {
        SettingToggle("Launch at login", isOn: $on)
            .onChange(of: on) { _, on in
                try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            }
    }
}

/// Permissions using Zoundry's permissionRow: orange triangle, title and a row to open Settings.
/// `showGranted` (welcome) also lists the ones already granted, with a checkmark.
struct PermissionRows: View {
    @ObservedObject var host: RemoteHost
    var showGranted = false

    var body: some View {
        if showGranted || !host.accessibilityOK {
            row("Accessibility", detail: "Move the pointer and type", ok: host.accessibilityOK,
                open: "Open Accessibility Settings") {
                Injector.requestAccess()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
        if showGranted || !host.screenOK {
            row("Screen Recording", detail: "See the screen and hear its sound", ok: host.screenOK,
                open: "Open Screen Recording Settings") {
                CGRequestScreenCaptureAccess()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
        }
    }

    private func row(_ title: String, detail: String, ok: Bool, open: String,
                     fix: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? .green : .orange)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 2)

            if !ok {
                HoverRow(action: fix) {
                    HStack {
                        Image(systemName: "gear")
                            .frame(width: 16, height: 16)
                        Text(open)
                            .font(.subheadline)
                        Spacer()
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }
}
