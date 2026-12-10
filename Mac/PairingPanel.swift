import SwiftUI

/// Window with the code to type on the iPhone the first time it connects.
enum PairingPanel {
    private static var window: NSWindow?
    /// Code shown by the open window: each connection only closes its own.
    private static var shownCode: String?

    static func show(phone: String, code: String, onCancel: @escaping () -> Void) {
        close()
        let view = PairingView(phone: phone, code: code) {
            close()
            onCancel()
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.styleMask = [.titled, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.center()
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        window = w
        shownCode = code
    }

    /// Without a code, closes whatever is open; with one, only if it matches (another connection may have opened a new one).
    static func close(code: String? = nil) {
        guard code == nil || code == shownCode else { return }
        window?.close()
        window = nil
        shownCode = nil
    }
}

private struct PairingView: View {
    let phone: String
    let code: String
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            VStack(spacing: 6) {
                Text("Pair with \u{201C}\(phone)\u{201D}")
                    .font(.title2)
                    .fontWeight(.semibold)
                Text("Enter this code on your iPhone. You only need to do this once.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // "482 913": two groups of three are easier to read and dictate.
            Text("\(code.prefix(3)) \(code.suffix(3))")
                .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                .kerning(4)
                .textSelection(.enabled)
                .accessibilityLabel(code.map(String.init).joined(separator: " "))
            Button("Cancel", action: onCancel)
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(width: 320)
    }
}
