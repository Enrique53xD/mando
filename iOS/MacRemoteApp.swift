import SwiftUI

@main
struct MacRemoteApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var link = PhoneLink()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(link)
                .onChange(of: phase) { _, new in if new == .active { link.resume() } }
        }
    }
}
