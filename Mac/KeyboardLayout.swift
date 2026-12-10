import Carbon
import CoreGraphics

/// Which key (and with which Shift/Option) produces each character in the Mac's active keyboard
/// layout. Recomputed if you switch layouts (for example from Spanish to U.S.).
enum KeyboardLayout {
    private static var layoutID: String?
    private static var map: [Character: (CGKeyCode, CGEventFlags)] = [:]

    /// Call on the main thread (the keyboard layout APIs require it).
    static func key(for ch: Character) -> (CGKeyCode, CGEventFlags)? {
        refreshIfNeeded()
        return map[ch]
    }

    private static func refreshIfNeeded() {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return }
        let id = property(source, kTISPropertyInputSourceID).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }
        guard id != layoutID else { return }
        layoutID = id
        map = build(source)
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> UnsafeMutableRawPointer? {
        TISGetInputSourceProperty(source, key)
    }

    private static func build(_ source: TISInputSource) -> [Character: (CGKeyCode, CGEventFlags)] {
        guard let raw = property(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        // Combinations to try, from simplest to rarest: the first one that yields the character wins.
        let combos: [(UInt32, CGEventFlags)] = [
            (0, []),
            (UInt32(shiftKey >> 8) & 0xFF, .maskShift),
            (UInt32(optionKey >> 8) & 0xFF, .maskAlternate),
            (UInt32((shiftKey | optionKey) >> 8) & 0xFF, [.maskShift, .maskAlternate]),
        ]
        // Main keys first; the numeric keypad (65...92) last so it isn't preferred.
        let codes = Array(0..<65) + Array(93..<128) + Array(65...92)
        var result: [Character: (CGKeyCode, CGEventFlags)] = [:]
        data.withUnsafeBytes { buffer in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for (mods, flags) in combos {
                for code in codes {
                    var dead: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods,
                                                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                                &dead, chars.count, &length, &chars)
                    guard status == noErr, length == 1, chars[0] >= 0x20, chars[0] != 0x7F else { continue }
                    // Dead keys (´ ^ ` ¨ on Spanish layouts) wait for the next letter: they can't type
                    // that character on its own, so those are sent as a direct character.
                    var deadCheck: UInt32 = 0
                    var len2 = 0
                    var tmp = [UniChar](repeating: 0, count: 4)
                    _ = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                                       0, &deadCheck, tmp.count, &len2, &tmp)
                    guard deadCheck == 0 else { continue }
                    let s = String(utf16CodeUnits: chars, count: length)
                    guard let ch = s.first, result[ch] == nil else { continue }
                    result[ch] = (CGKeyCode(code), flags)
                }
            }
        }
        return result
    }
}
