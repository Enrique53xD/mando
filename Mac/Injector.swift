import AppKit

/// Turns remote commands into system mouse, keyboard and media key events.
enum Injector {
    private static var lastClick = Date.distantPast
    private static var clicks = 0
    private static var dragging = false
    /// Last position we set; reading it from the system right after a move sometimes returns the previous one.
    private static var position: CGPoint?

#if APPSTORE
    // The sandbox has no Accessibility API, but posting events is allowed (System Settings lists it under Accessibility).
    static var hasAccess: Bool { CGPreflightPostEventAccess() }

    static func requestAccess() {
        _ = CGRequestPostEventAccess()
    }
#else
    static var hasAccess: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
#endif

    static func run(_ command: RemoteCommand) {
        switch command {
        case .move(let dx, let dy): move(dx, dy)
        case .scroll(let dx, let dy):
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                    wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)?.post(tap: .cghidEventTap)
        case .click(let right): click(right)
        case .mouseButton(let down): button(down: down)
        case .key(let key): media(key)
        case .special(let key): press(code(for: key), flags: [])
        case .text(let text): type(text)
        case .shortcut(let key, let modifiers): shortcut(key, modifiers)
        case .system(.missionControl):
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        case .gameKey(let code, let down): gameKey(code, down: down)
        case .hello, .pairingCode, .pointer, .selectDisplay, .requestKeyFrame, .setAudio, .setVideo, .terminal, .extendDisplay, .stopExtending: break  // handled by RemoteHost
        }
    }

    // MARK: Mouse

    private static var current: CGPoint { position ?? CGEvent(source: nil)?.location ?? .zero }

    private static func screenBounds() -> CGRect {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }.reduce(.null) { $0.union($1) }
    }

    private static func post(_ p: CGPoint, dx: Double = 0, dy: Double = 0) {
        position = p
        let e = CGEvent(mouseEventSource: nil, mouseType: dragging ? .leftMouseDragged : .mouseMoved,
                        mouseCursorPosition: p, mouseButton: .left)
        e?.setDoubleValueField(.mouseEventDeltaX, value: dx)
        e?.setDoubleValueField(.mouseEventDeltaY, value: dy)
        e?.post(tap: .cghidEventTap)
    }

    private static func move(_ dx: Double, _ dy: Double) {
        let p = CGEvent(source: nil)?.location ?? current  // the Mac's physical mouse can move too
        let b = screenBounds()
        post(CGPoint(x: min(max(p.x + dx, b.minX), b.maxX - 1),
                     y: min(max(p.y + dy, b.minY), b.maxY - 1)), dx: dx, dy: dy)
    }

    /// Moves the cursor to a normalized point (0...1) on `display`.
    static func pointer(x: Double, y: Double, display: CGDirectDisplayID) {
        let b = CGDisplayBounds(display)
        let p = CGPoint(x: b.minX + min(max(x, 0), 0.9999) * b.width, y: b.minY + min(max(y, 0), 0.9999) * b.height)
        let old = current
        post(p, dx: p.x - old.x, dy: p.y - old.y)
    }

    /// Actual cursor position (even if moved with the Mac's mouse), normalized to `display`.
    static func normalizedCursor(display: CGDirectDisplayID) -> CGPoint? {
        let b = CGDisplayBounds(display)
        guard b.width > 0, b.height > 0, let p = CGEvent(source: nil)?.location else { return nil }
        return CGPoint(x: (p.x - b.minX) / b.width, y: (p.y - b.minY) / b.height)
    }

    private static func button(down: Bool) {
        dragging = down
        let e = CGEvent(mouseEventSource: nil, mouseType: down ? .leftMouseDown : .leftMouseUp,
                        mouseCursorPosition: current, mouseButton: .left)
        e?.setIntegerValueField(.mouseEventClickState, value: 1)
        e?.post(tap: .cghidEventTap)
    }

    private static func click(_ right: Bool) {
        let p = current
        let now = Date()
        clicks = now.timeIntervalSince(lastClick) < 0.4 ? clicks + 1 : 1  // double click
        lastClick = now
        let types: [CGEventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
        for t in types {
            let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p,
                            mouseButton: right ? .right : .left)
            e?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
            e?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Keyboard

    /// Own event source for the keyboard: it doesn't inherit system modifiers (with the default
    /// source a Cmd or Option sometimes slipped in and typed text turned into a shortcut).
    private static let keySource = CGEventSource(stateID: .privateState)

    /// Types text key by key using the real keys of the current keyboard layout (like a physical
    /// keyboard). Sending everything as "the A key carrying this character" failed in apps like
    /// Spotlight, which read the key and not the character: they typed nothing, beeped or typed something else.
    private static func type(_ text: String) {
        for ch in text {
            if ch == "\n" || ch == "\r" { press(36, flags: []); continue }
            if ch == "\t" { press(48, flags: []); continue }
            if let (code, flags) = KeyboardLayout.key(for: ch) {
                press(code, flags: flags)
            } else {
                typeUnicode(String(ch))  // emoji, dead-key accented letters, etc.
            }
        }
    }

    private static func typeUnicode(_ s: String) {
        let chars = Array(s.utf16)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: keySource, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Arrows, Home, End, Page Up/Down and Forward Delete on a real keyboard carry the Fn flag (and
    /// arrows the numeric keypad flag too). Without them macOS ignores shortcuts like Control+arrow.
    private static let fnKeys: Set<CGKeyCode> = [115, 116, 117, 119, 121, 123, 124, 125, 126]
    private static let arrowKeys: Set<CGKeyCode> = [123, 124, 125, 126]

    private static func press(_ code: CGKeyCode, flags: CGEventFlags) {
        var flags = flags
        if fnKeys.contains(code) { flags.insert(.maskSecondaryFn) }
        if arrowKeys.contains(code) { flags.insert(.maskNumericPad) }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: keySource, virtualKey: code, keyDown: down)
            e?.flags = flags  // always explicit: nothing inherited
            e?.post(tap: .cghidEventTap)
        }
        if !flags.isEmpty { releaseModifiers() }
    }

    /// macOS keeps believing Cmd/Option/etc. are still held after a key with modifiers
    /// (measured: the system state stays at cmd+opt). Then everything typed or clicked
    /// afterward acts as a shortcut ("d" toggled the Dock via Cmd+Opt+D).
    /// A "modifiers released" event clears it.
    static func releaseModifiers() {
        let e = CGEvent(source: nil)
        e?.type = .flagsChanged
        e?.flags = []
        e?.post(tap: .cghidEventTap)
    }

    private static func shortcut(_ key: String, _ modifiers: [Modifier]) {
        let flags = modifiers.reduce(into: CGEventFlags()) { f, m in
            switch m {
            case .command: f.insert(.maskCommand)
            case .option: f.insert(.maskAlternate)
            case .control: f.insert(.maskControl)
            case .shift: f.insert(.maskShift)
            }
        }
        if let special = SpecialKey(rawValue: key) {
            press(code(for: special), flags: flags)
        } else if let ch = key.lowercased().first, key.count == 1, let (code, _) = KeyboardLayout.key(for: ch) {
            press(code, flags: flags)  // that letter's key in the current layout
        } else if let code = letterCodes[key.lowercased()] {
            press(code, flags: flags)
        } else {
            type(key)  // no known physical key: type it as is
        }
    }

    private static func code(for key: SpecialKey) -> CGKeyCode {
        switch key {  // ANSI virtual key codes
        case .return: 36
        case .delete: 51
        case .forwardDelete: 117
        case .tab: 48
        case .escape: 53
        case .space: 49
        case .left: 123
        case .right: 124
        case .down: 125
        case .up: 126
        case .home: 115
        case .end: 119
        case .pageUp: 116
        case .pageDown: 121
        }
    }

    /// Physical position of each key (ANSI); for shortcuts like Cmd+C the layout doesn't matter.
    private static let letterCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21,
        "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31,
        "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50, " ": 49,
    ]

    // MARK: Gamepad

    /// Keys the gamepad is holding down: they stay down until the phone releases them
    /// (games read "pressed / released", not typed letters).
    private static var heldGameKeys = Set<UInt16>()
    private static var gameFlags: CGEventFlags = []
    private static let modifierKeys: [UInt16: CGEventFlags] = [
        56: .maskShift, 60: .maskShift, 59: .maskControl, 62: .maskControl,
        58: .maskAlternate, 61: .maskAlternate, 55: .maskCommand, 54: .maskCommand,
    ]

    private static func gameKey(_ code: UInt16, down: Bool) {
        if down { guard heldGameKeys.insert(code).inserted else { return } }
        else { guard heldGameKeys.remove(code) != nil else { return } }
        switch code {
        case GameKeyCode.mouseLeft: button(down: down)
        case GameKeyCode.mouseRight:
            CGEvent(mouseEventSource: nil, mouseType: down ? .rightMouseDown : .rightMouseUp,
                    mouseCursorPosition: current, mouseButton: .right)?.post(tap: .cghidEventTap)
        default:
            let e = CGEvent(keyboardEventSource: keySource, virtualKey: code, keyDown: down)
            if let flag = modifierKeys[code] {
                if down { gameFlags.insert(flag) } else { gameFlags.remove(flag) }
                e?.type = .flagsChanged
            }
            var flags = gameFlags
            if fnKeys.contains(code) { flags.insert(.maskSecondaryFn) }
            if arrowKeys.contains(code) { flags.insert(.maskNumericPad) }
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Releases everything the gamepad holds (the phone disconnected with a finger down).
    static func releaseGameKeys() {
        for code in heldGameKeys { gameKey(code, down: false) }
        if !gameFlags.isEmpty { gameFlags = []; releaseModifiers() }
    }

    private static func media(_ key: MediaKey) {
        let code: Int = switch key {  // NX_KEYTYPE_*
        case .volumeUp, .volumeUpFine: 0
        case .volumeDown, .volumeDownFine: 1
        case .brightnessUp: 2
        case .brightnessDown: 3
        case .mute: 7
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
        // Option + Shift changes volume in quarter steps (the normal step is too coarse for the crown).
        let fine = key == .volumeUpFine || key == .volumeDownFine
        for down in [true, false] {
            let state = down ? 0xa00 : 0xb00
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                       modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state)),
                                       timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                       data1: (code << 16) | state, data2: -1)?.cgEvent
            if fine { e?.flags = [.maskAlternate, .maskShift] }
            e?.post(tap: .cghidEventTap)
        }
    }
}
