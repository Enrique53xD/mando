import SwiftUI

/// Connection instructions: at home, over a cable and from anywhere.
struct SetupGuide: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hasSeenTour") private var hasSeenTour = false
    /// Shared (AirDrop, Messages) because the Mac app is downloaded on the Mac, not on the iPhone.
    static let download = URL(string: "https://github.com/Enrique53xD/mando/releases/latest")!

    var body: some View {
        NavigationStack {
            List {
                Section("What you can do") {
                    feature("appletvremote.gen4", "Control", "Trackpad, keyboard, music and shortcuts. Needs Accessibility on the Mac.")
                    feature("display", "Screen", "See your Mac and use it. Needs Screen Recording on the Mac.")
                    feature("apple.terminal", "Terminal", "Run commands on your Mac. They keep running after you close the app.")
                    feature("gamecontroller", "Gamepad", "On-screen buttons and joysticks that press keys in your Mac's games. Needs Accessibility.")
                    feature("applewatch", "Apple Watch", "Music, volume, pointer and keys. Keep your iPhone nearby and connected.")
                }
                Section("On your Mac, once") {
                    step("1", "Download Mando on your Mac and open it. A cursor icon appears in the menu bar.")
                    step("2", "Click Allow for Accessibility and Screen Recording, and turn on Mando in System Settings.")
                    step("3", "Turn on Open at login so it's always ready.")
                    ShareLink("Send the download link to my Mac", item: Self.download)
                }
                Section("At home") {
                    step("1", "Connect your iPhone to the same Wi-Fi as your Mac.")
                    step("2", "Pick your Mac from the list. The first time, type the code your Mac shows.")
                }
                Section {
                    step("1", "Turn on the same VPN on your Mac and iPhone: Tailscale, ZeroTier, WireGuard or your router's.")
                    step("2", "Connect to your Mac once at home. Mando remembers its VPN address.")
                    step("3", "Away from home, open Mando and it connects through the VPN on its own.")
                    Link("Get Tailscale, the easiest (free)", destination: URL(string: "https://tailscale.com/download")!)
                } header: {
                    Text("From anywhere")
                } footer: {
                    Text("A sleeping Mac doesn't respond. Turn on Keep Mac awake in its menu.")
                }
                Section("If it won't connect") {
                    Text("Make sure Mando is open on the Mac and that Local Network is allowed for this app in iPhone Settings.")
                        .font(.subheadline)
                }
                Section {
                    Button("Take the Tour Again", systemImage: "sparkles") {
                        dismiss()
                        hasSeenTour = false
                    }
                }
                Section {
                    Link("Source code and support", destination: URL(string: "https://github.com/Enrique53xD/mando")!)
                    Link("Privacy policy", destination: URL(string: "https://github.com/Enrique53xD/mando/blob/main/PRIVACY.md")!)
                } footer: {
                    Text("Mando \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                }
            }
            .navigationTitle("Help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func feature(_ icon: String, _ name: String, _ text: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
        }
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(n).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).frame(width: 14)
            Text(text).font(.subheadline)
        }
    }
}
