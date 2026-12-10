import AppKit
import ApplicationServices

/// Cursor shapes the phone can show.
enum CursorKind: String, CaseIterable {
    case arrow, iBeam, pointingHand, resizeEastWest, resizeNorthSouth, resizeNWSE, resizeNESW
}

struct CursorImage {
    let png: Data
    let hotSpot: CGPoint  // points, origin at top left
    let size: CGSize      // points
}

/// Uses the original macOS cursors (the system's vector PDFs) and infers which one applies
/// through Accessibility, because macOS no longer lets you read other apps' current cursor
/// (NSCursor.currentSystem is deprecated and returns an empty image).
enum CursorShapes {
    private static let folder = "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/Resources/cursors"
    /// Drawn at this scale so they stay sharp even when the phone enlarges them.
    private static let renderScale: CGFloat = 4
    private static var cache: [CursorKind: CursorImage] = [:]
    private static let systemWide: AXUIElement = {
        let s = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(s, 0.05)  // don't hang if an app doesn't respond
        return s
    }()

    // MARK: Images

    /// Draws every shape once (on the main thread: NSCursor uses AppKit). After that,
    /// `image(_:)` only reads the cache and can be called from any queue.
    static func prepare() { CursorKind.allCases.forEach { _ = image($0) } }

    static func image(_ kind: CursorKind) -> CursorImage? {
        if let cached = cache[kind] { return cached }
        let made: CursorImage? = switch kind {
        case .arrow: render(NSCursor.arrow)
        case .iBeam: systemCursor("ibeamhorizontal") ?? render(NSCursor.iBeam)
        case .pointingHand: systemCursor("pointinghand") ?? render(NSCursor.pointingHand)
        case .resizeEastWest: systemCursor("resizeeastwest") ?? render(NSCursor.resizeLeftRight)
        case .resizeNorthSouth: systemCursor("resizenorthsouth") ?? render(NSCursor.resizeUpDown)
        case .resizeNWSE: systemCursor("resizenorthwestsoutheast")
        case .resizeNESW: systemCursor("resizenortheastsouthwest")
        }
        cache[kind] = made
        return made
    }

    /// System cursor from its PDF; uses the newer version (macos27 folder) if present.
    private static func systemCursor(_ name: String) -> CursorImage? {
        let fm = FileManager.default
        let dir = ["\(folder)/macos27/\(name)", "\(folder)/\(name)"].first { fm.fileExists(atPath: "\($0)/cursor.pdf") }
        guard let dir, let pdf = NSImage(contentsOfFile: "\(dir)/cursor.pdf"),
              let info = NSDictionary(contentsOfFile: "\(dir)/info.plist") else { return nil }
        let num = { (k: String) in (info[k] as? NSNumber).map { CGFloat($0.doubleValue) } }
        let shadow = NSShadow()
        let rgba = (info["shadowcolor"] as? [NSNumber])?.map { CGFloat($0.doubleValue) } ?? [0, 0, 0, 0.45]
        shadow.shadowColor = NSColor(red: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba.count > 3 ? rgba[3] : 0.45)
        shadow.shadowBlurRadius = (num("blur") ?? 2) * renderScale
        shadow.shadowOffset = NSSize(width: (num("shadowoffsetx") ?? 0) * renderScale, height: (num("shadowoffsety") ?? -1) * renderScale)
        return draw(pdf, hotSpot: CGPoint(x: num("hotx") ?? 0, y: num("hoty") ?? 0), shadow: shadow)
    }

    private static func render(_ cursor: NSCursor) -> CursorImage? {
        draw(cursor.image, hotSpot: cursor.hotSpot, shadow: nil)
    }

    private static func draw(_ image: NSImage, hotSpot: CGPoint, shadow: NSShadow?) -> CursorImage? {
        let size = image.size
        guard size.width > 1, size.height > 1,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * renderScale),
                                         pixelsHigh: Int(size.height * renderScale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        shadow?.set()
        image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh)))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return CursorImage(png: png, hotSpot: hotSpot, size: size)
    }

    // MARK: Detection through Accessibility

    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]

    /// Which cursor macOS would show at `p` (global coordinates, origin at top left).
    static func kind(at p: CGPoint) -> CursorKind {
#if APPSTORE
        return .arrow  // the sandbox can't inspect other apps
#else
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(p.x), Float(p.y), &hit) == .success, let hit else { return .arrow }
        // Chain of roles from the element upward (a few levels are enough).
        var chain: [(AXUIElement, String)] = []
        var current: AXUIElement? = hit
        while let e = current, chain.count < 6 {
            let role = string(e, kAXRoleAttribute) ?? ""
            chain.append((e, role))
            if role == "AXWindow" || role == "AXApplication" { break }
            current = element(e, kAXParentAttribute)
        }
        let roles = chain.map(\.1)
        let inWeb = roles.contains("AXWebArea")
        if roles.contains("AXLink") { return .pointingHand }
        guard let (first, role) = chain.first else { return .arrow }
        if textRoles.contains(role) { return .iBeam }
        if inWeb && (role == "AXStaticText" || role == "AXHeading") { return .iBeam }  // selectable text on web pages
        if inWeb && (role == "AXButton" || role == "AXPopUpButton" || role == "AXCheckBox") { return .pointingHand }
        if role == "AXSplitter" {
            return string(first, kAXOrientationAttribute) == "AXHorizontalOrientation" ? .resizeNorthSouth : .resizeEastWest
        }
        if role == "AXWindow" { return windowEdge(first, p) }
        return .arrow
#endif
    }

    /// At a window's edge macOS shows resize arrows.
    private static func windowEdge(_ window: AXUIElement, _ p: CGPoint) -> CursorKind {
        guard let origin = point(window, kAXPositionAttribute), let size = sizeValue(window, kAXSizeAttribute) else { return .arrow }
        let margin: CGFloat = 5
        let left = abs(p.x - origin.x) < margin, right = abs(p.x - (origin.x + size.width)) < margin
        let top = abs(p.y - origin.y) < margin, bottom = abs(p.y - (origin.y + size.height)) < margin
        switch (left || right, top || bottom) {
        case (true, true): return (left && top) || (right && bottom) ? .resizeNWSE : .resizeNESW
        case (true, false): return .resizeEastWest
        case (false, true): return .resizeNorthSouth
        default: return .arrow
        }
    }

    private static func value(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
    }

    private static func string(_ e: AXUIElement, _ attr: String) -> String? { value(e, attr) as? String }

    private static func element(_ e: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let v = value(e, attr), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func point(_ e: AXUIElement, _ attr: String) -> CGPoint? {
        guard let v = value(e, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    private static func sizeValue(_ e: AXUIElement, _ attr: String) -> CGSize? {
        guard let v = value(e, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }
}
