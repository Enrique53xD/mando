import Foundation

let remoteServiceType = "macremote"
/// Fixed port so you can connect by IP (local network or Tailscale) as well as through Bonjour.
/// MACREMOTE_PORT lets you open a second copy for testing without clashing with the one in use.
let remotePort: UInt16 = ProcessInfo.processInfo.environment["MACREMOTE_PORT"].flatMap(UInt16.init) ?? 7420

enum MediaKey: String, Codable {
    case volumeUp, volumeDown, volumeUpFine, volumeDownFine, mute, playPause, next, previous, brightnessUp, brightnessDown
}

enum SpecialKey: String, Codable, CaseIterable {
    case `return`, delete, forwardDelete, tab, escape, space, left, right, up, down, home, end, pageUp, pageDown
}

/// System features opened directly (more reliable than simulating their shortcut).
enum SystemAction: String, Codable {
    case missionControl
}

enum Modifier: String, Codable, CaseIterable {
    case command, option, control, shift
}

/// Phone -> Mac.
enum RemoteCommand: Codable {
    case hello(token: String, name: String)
    /// First time: the 6-digit code the Mac shows on screen.
    case pairingCode(String)
    case move(dx: Double, dy: Double)
    /// Absolute position, normalized (0...1), within the display being viewed.
    case pointer(x: Double, y: Double)
    case scroll(dx: Double, dy: Double)
    case click(right: Bool)
    case mouseButton(down: Bool)  // dragging: press, move, release
    case key(MediaKey)
    case special(SpecialKey)
    case text(String)
    /// Shortcut with modifiers; `key` is a character ("c") or the name of a SpecialKey ("left").
    case shortcut(key: String, modifiers: [Modifier])
    case system(SystemAction)
    case selectDisplay(UInt32)
    case requestKeyFrame
    /// Whether to send the Mac's sound.
    case setAudio(Bool)
    /// Whether to send video (not needed in remote control mode).
    case setVideo(Bool)
    /// Gamepad: a key (Mac virtual key code, or GameKeyCode.mouseLeft/Right) being pressed or released.
    case gameKey(code: UInt16, down: Bool)
    /// Mac terminals: the Mac passes this as is to the process that holds them.
    case terminal(TerminalRequest)
    /// Use the device as an extra display: the Mac creates a virtual display of this size (points) and streams it.
    case extendDisplay(width: Int, height: Int)
    /// Remove the virtual display (windows go back to the other displays) and return to the main one.
    case stopExtending

    /// Movement and scroll tolerate loss (the next event makes up for it); everything else doesn't.
    var isRealtime: Bool {
        switch self {
        case .move, .scroll, .pointer: true
        default: false
        }
    }
}

// MARK: Terminals
//
// Terminals live in a separate process on the Mac (MacRemote --terminal-daemon) that keeps
// running even if the iPhone app or the Mac app is closed. Replies travel to the phone
// as WireType.terminal carrying a TerminalEvent in JSON.

struct TerminalInfo: Codable, Hashable, Identifiable {
    var id: UInt32
    /// What's running in the foreground ("zsh", "vim", "claude"...).
    var title: String
    /// The shell's current directory.
    var directory: String
    var created: Date
}

/// Phone -> terminal process.
enum TerminalRequest: Codable {
    case list
    case create(cols: Int, rows: Int)
    /// Start receiving a terminal's output; the last thing it showed arrives first (replay).
    case attach(id: UInt32, cols: Int, rows: Int)
    case detach(id: UInt32)
    case input(id: UInt32, data: Data)
    case resize(id: UInt32, cols: Int, rows: Int)
    case close(id: UInt32)
}

/// Terminal process -> phone.
enum TerminalEvent: Codable {
    case list([TerminalInfo])
    case created(TerminalInfo)
    /// What the terminal showed before you connected (to redraw it the same way).
    case replay(id: UInt32, data: Data)
    case output(id: UInt32, data: Data)
    /// The shell ended (exit) or the terminal was closed.
    case exited(id: UInt32)
    case error(String)
}

/// Gamepad codes that aren't keyboard keys.
enum GameKeyCode {
    static let mouseLeft: UInt16 = 0xF000
    static let mouseRight: UInt16 = 0xF001
    static let none: UInt16 = 0xFFFF
}

struct DisplayInfo: Codable, Hashable, Identifiable {
    var id: UInt32
    var name: String
    var width: Int
    var height: Int
}

/// Mac -> phone.
enum HostMessage: Codable {
    case welcome(macName: String)
    case denied
    /// Unknown phone: type the code the Mac is showing (`wrongCode` if the previous one didn't match).
    case pairingRequired(wrongCode: Bool)
    /// The Mac's addresses on a VPN (Tailscale, ZeroTier, WireGuard...): the phone saves them
    /// to find it on its own when they aren't on the same network.
    case remoteAddresses([String])
    /// The Mac closed the connection on purpose: don't retry.
    case goodbye
    case displays([DisplayInfo], current: UInt32)
    /// Cursor position, normalized within the display being viewed (so the view can follow it when zoomed).
    case cursor(x: Double, y: Double)
    /// The Mac cursor's current shape (PNG); size and hot spot in screen points.
    case cursorImage(png: Data, hotX: Double, hotY: Double, width: Double, height: Double)
    case error(String)
    /// The extra display was removed from the Mac (disconnected or mirrored): go back to normal.
    case extendStopped
    /// Sent right after `welcome` by the Mac App Store build: it has no extra display and no
    /// terminal service, so the phone hides the first and reaches terminals over SSH.
    case storeEdition
}
