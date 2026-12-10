import AVFoundation
import SwiftUI
import UIKit

/// Control bar state that the screen view also needs.
final class RemoteControls: ObservableObject {
    @Published var modifiers: Set<Modifier> = []
    /// true: the finger moves the cursor like a trackpad. false: tap where you want to click.
    @Published var trackpad = UserDefaults.standard.object(forKey: "trackpad") as? Bool ?? true {
        didSet { UserDefaults.standard.set(trackpad, forKey: "trackpad") }
    }
    @Published var keyboard = false {
        didSet { if !keyboard { modifiers = [] } }  // don't leave a Cmd stuck on by accident
    }

    /// Sticky modifiers: applied to the next key, then released.
    func takeModifiers() -> [Modifier] {
        let m = Modifier.allCases.filter(modifiers.contains)
        if !m.isEmpty { modifiers = [] }
        return m
    }

    func press(_ key: SpecialKey, link: PhoneLink) {
        let m = takeModifiers()
        link.send(m.isEmpty ? .special(key) : .shortcut(key: key.rawValue, modifiers: m))
    }
}

struct RemoteScreen: UIViewRepresentable {
    let link: PhoneLink
    @ObservedObject var controls: RemoteControls

    func makeUIView(context: Context) -> RemoteScreenView { RemoteScreenView(link: link, controls: controls) }

    func updateUIView(_ v: RemoteScreenView, context: Context) { v.syncKeyboard() }
}

/// Shows the Mac's video (hardware decoded) and turns gestures into mouse and keyboard input.
///
/// Trackpad: 1 finger moves the cursor, tap = click, 2-finger tap = right click,
/// hold and drag = drag, 2 fingers = scroll, pinch = zoom (the view follows the cursor).
/// Touch: same, but a tap clicks where you touch and 1 finger pans the view when zoomed.
final class RemoteScreenView: RemoteInputView, UIGestureRecognizerDelegate {
    private let videoLayer = AVSampleBufferDisplayLayer()

    // Network queue only, except `waitingForKey`, which the main thread also sets after an error.
    private var format: CMVideoFormatDescription?
    private let keyLock = NSLock()
    private var _waitingForKey = true
    private var waitingForKey: Bool {
        get { keyLock.withLock { _waitingForKey } }
        set { keyLock.withLock { _waitingForKey = newValue } }
    }

    private var videoSize = CGSize.zero
    private var zoom: CGFloat = 1
    /// Point of the video (normalized) at the center of the view.
    private var focus = CGPoint(x: 0.5, y: 0.5)
    private var pinchStart: (zoom: CGFloat, point: CGPoint) = (1, .zero)
    private var lastDrag = CGPoint.zero
    private let pinch = UIPinchGestureRecognizer()

    // Local cursor: moves instantly with the finger; the Mac only corrects it while the finger is still.
    private let cursorLayer = CALayer()
    private var cursor = CGPoint(x: 0.5, y: 0.5)  // normalized on the Mac's display
    private var cursorHotSpot = CGPoint(x: 2, y: 2)
    private var cursorSize = CGSize(width: 16, height: 24)  // Mac points

    /// Arrow shaped like the macOS one (black, white border, shadow), until the Mac's real one arrives.
    private static func macArrow() -> CGImage? {
        let size = CGSize(width: 16, height: 24)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 2, y: 2))
            p.addLine(to: CGPoint(x: 2, y: 18))
            p.addLine(to: CGPoint(x: 5.8, y: 14.4))
            p.addLine(to: CGPoint(x: 8.6, y: 20.6))
            p.addLine(to: CGPoint(x: 11, y: 19.6))
            p.addLine(to: CGPoint(x: 8.3, y: 13.5))
            p.addLine(to: CGPoint(x: 13.4, y: 13.5))
            p.close()
            p.lineJoinStyle = .round
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 1.5, color: UIColor.black.withAlphaComponent(0.45).cgColor)
            UIColor.white.setStroke()
            p.lineWidth = 2.2
            p.stroke()
            ctx.cgContext.setShadow(offset: .zero, blur: 0)
            UIColor.black.setFill()
            p.fill()
        }.cgImage
    }
    private var lastLocalMove = Date.distantPast

    override init(link: PhoneLink, controls: RemoteControls) {
        super.init(link: link, controls: controls)
        backgroundColor = .black
        videoLayer.videoGravity = .resize
        layer.addSublayer(videoLayer)
        cursorLayer.contents = Self.macArrow()
        cursorLayer.contentsGravity = .resize
        // Images come at 4x: downscale them with good quality so they look sharp.
        cursorLayer.minificationFilter = .trilinear
        cursorLayer.contentsScale = UIScreen.main.scale
        layer.addSublayer(cursorLayer)
        setUpGestures()

        link.onVideoFormat = { [weak self] sets in self?.setFormat(sets) }
        link.onVideoFrame = { [weak self] data, key in self?.enqueue(data, isKey: key) }
        link.onCursor = { [weak self] p in DispatchQueue.main.async { self?.remoteCursor(p) } }
        link.onCursorImage = { [weak self] image, hot, size in
            DispatchQueue.main.async {
                guard let self else { return }
                self.cursorLayer.contents = image
                self.cursorHotSpot = hot
                self.cursorSize = size
                self.layoutCursor()
            }
        }
        link.send(.requestKeyFrame)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Video

    private func setFormat(_ sets: [Data]) {
        guard !sets.isEmpty else { return }
        let buffers = sets.map { d -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: d.count)
            d.copyBytes(to: p, count: d.count)
            return p
        }
        defer { buffers.forEach { $0.deallocate() } }
        var desc: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: nil, parameterSetCount: sets.count, parameterSetPointers: buffers.map { UnsafePointer($0) },
            parameterSetSizes: sets.map(\.count), nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
        guard status == noErr, let desc else { return }
        if let format, CMFormatDescriptionEqual(format, otherFormatDescription: desc) { return }
        format = desc
        waitingForKey = true
        let dims = CMVideoFormatDescriptionGetDimensions(desc)
        DispatchQueue.main.async {
            self.videoSize = CGSize(width: Int(dims.width), height: Int(dims.height))
            self.videoLayer.sampleBufferRenderer.flush()
            self.layoutVideo()
        }
    }

    private func enqueue(_ data: Data, isKey: Bool) {
        guard let format else { return }
        if waitingForKey {
            guard isKey else { return }  // without a prior keyframe the decoder only produces garbage
            waitingForKey = false
        }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr, let block else { return }
        data.withUnsafeBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                              dataLength: data.count)
        }
        var sample: CMSampleBuffer?
        var size = data.count
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        DispatchQueue.main.async {
            let renderer = self.videoLayer.sampleBufferRenderer
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                renderer.flush()
                self.waitingForKey = true
                self.link.send(.requestKeyFrame)
                return
            }
            renderer.enqueue(sample)
        }
    }

    // MARK: Geometry

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutVideo()
    }

    /// Rectangle the video occupies in the view, with zoom and no empty edges.
    private var videoRect: CGRect {
        guard videoSize.width > 0, bounds.width > 0 else { return bounds }
        let s = min(bounds.width / videoSize.width, bounds.height / videoSize.height) * zoom
        let w = videoSize.width * s, h = videoSize.height * s
        let x = w > bounds.width ? min(0, max(bounds.width - w, bounds.midX - focus.x * w)) : (bounds.width - w) / 2
        let y = h > bounds.height ? min(0, max(bounds.height - h, bounds.midY - focus.y * h)) : (bounds.height - h) / 2
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func layoutVideo() {
        let r = videoRect
        focus = CGPoint(x: (bounds.midX - r.minX) / r.width, y: (bounds.midY - r.minY) / r.height)  // already clamped
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = r
        CATransaction.commit()
        layoutCursor()
    }

    private func layoutCursor() {
        let r = videoRect
        let display = link.currentDisplaySize ?? CGSize(width: max(videoSize.width / 2, 1), height: max(videoSize.height / 2, 1))
        // True size at video scale, but never so small it can't be seen on the phone.
        let scale = max(r.width / display.width, 0.5)
        let inside = (0...1).contains(cursor.x) && (0...1).contains(cursor.y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursorLayer.isHidden = !inside || videoSize == .zero
        cursorLayer.frame = CGRect(x: r.minX + cursor.x * r.width - cursorHotSpot.x * scale,
                                   y: r.minY + cursor.y * r.height - cursorHotSpot.y * scale,
                                   width: cursorSize.width * scale, height: cursorSize.height * scale)
        CATransaction.commit()
    }

    /// Moves the local cursor without waiting for the Mac (dx, dy in Mac points) and sends the Mac the
    /// absolute position: that way the mouse never strays to another display and matches what you see.
    private func sendMove(dx: CGFloat, dy: CGFloat) {
        guard let display = link.currentDisplaySize, display.width > 0 else {
            return link.send(.move(dx: dx, dy: dy))  // the display list hasn't arrived yet
        }
        cursor.x = min(max(cursor.x + dx / display.width, 0), 1)
        cursor.y = min(max(cursor.y + dy / display.height, 0), 1)
        link.send(.pointer(x: cursor.x, y: cursor.y))
        lastLocalMove = Date()
        layoutCursor()
        follow(cursor)
    }

    /// Real position reported by the Mac. While the finger moves, the local cursor wins;
    /// once it's still it aligns with the Mac (if the mouse was moved over there), but
    /// only if it's on this display: if it's on another one, it's ignored.
    private func remoteCursor(_ p: CGPoint) {
        // The Mac's positions arrive late: accepting them right as the finger lifted made the
        // cursor jump. Only correct if the finger has been still for a bit and the Mac really
        // is somewhere else (the mouse was moved over there).
        guard Date().timeIntervalSince(lastLocalMove) > 0.6,
              (0...1).contains(p.x), (0...1).contains(p.y),
              hypot(p.x - cursor.x, p.y - cursor.y) > 0.004 else { return }
        cursor = p
        layoutCursor()
        follow(p)
    }

    private func normalized(_ p: CGPoint) -> CGPoint {
        let r = videoRect
        return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height)
    }

    /// When zoomed, pans the view so the cursor stays visible.
    private func follow(_ cursor: CGPoint) {
        guard zoom > 1.01 else { return }
        let r = videoRect
        let visible = CGRect(x: -r.minX / r.width, y: -r.minY / r.height,
                             width: bounds.width / r.width, height: bounds.height / r.height)
        let inner = visible.insetBy(dx: visible.width * 0.15, dy: visible.height * 0.15)
        var f = focus
        if cursor.x < inner.minX { f.x -= inner.minX - cursor.x } else if cursor.x > inner.maxX { f.x += cursor.x - inner.maxX }
        if cursor.y < inner.minY { f.y -= inner.minY - cursor.y } else if cursor.y > inner.maxY { f.y += cursor.y - inner.maxY }
        guard f != focus else { return }
        focus = f
        layoutVideo()
    }

    // MARK: Gestures

    private func setUpGestures() {
        let move = UIPanGestureRecognizer(target: self, action: #selector(moveCursor(_:)))
        move.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        let rightTap = UITapGestureRecognizer(target: self, action: #selector(rightTap(_:)))
        rightTap.numberOfTouchesRequired = 2
        let drag = UILongPressGestureRecognizer(target: self, action: #selector(drag(_:)))
        drag.minimumPressDuration = 0.35
        pinch.addTarget(self, action: #selector(pinch(_:)))
        pinch.delegate = self
        [move, scroll, tap, rightTap, drag, pinch].forEach(addGestureRecognizer)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true  // pinch and scroll both use two fingers at once
    }

    @objc private func moveCursor(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        if controls.trackpad {
            let v = g.velocity(in: self)
            let gain = (1.2 + min(hypot(v.x, v.y) / 1000, 2.5)) / sqrt(zoom)  // acceleration; finer when zoomed
            sendMove(dx: t.x * gain, dy: t.y * gain)
        } else if zoom > 1.01 {
            let r = videoRect
            focus.x -= t.x / r.width
            focus.y -= t.y / r.height
            layoutVideo()
        }
    }

    @objc private func scroll(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        guard pinch.state != .began, pinch.state != .changed else { return }
        link.send(.scroll(dx: t.x * 2, dy: t.y * 2))
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if !controls.trackpad { point(at: g.location(in: self)) }
        link.send(.click(right: false))
    }

    @objc private func rightTap(_ g: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if !controls.trackpad { point(at: g.location(in: self)) }
        link.send(.click(right: true))
    }

    @objc private func drag(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            lastDrag = p
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if !controls.trackpad { point(at: p) }
            link.send(.mouseButton(down: true))
        case .changed:
            if controls.trackpad {
                let gain = 1.5 / sqrt(zoom)
                sendMove(dx: (p.x - lastDrag.x) * gain, dy: (p.y - lastDrag.y) * gain)
            } else {
                point(at: p)
            }
            lastDrag = p
        default:
            link.send(.mouseButton(down: false))
        }
    }

    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        let loc = g.location(in: self)
        switch g.state {
        case .began: pinchStart = (zoom, normalized(loc))
        case .changed:
            zoom = min(max(pinchStart.zoom * g.scale, 1), 6)
            // The point that was under the fingers stays under the fingers.
            let s = min(bounds.width / max(videoSize.width, 1), bounds.height / max(videoSize.height, 1)) * zoom
            let w = videoSize.width * s, h = videoSize.height * s
            guard w > 0, h > 0 else { return }
            focus = CGPoint(x: pinchStart.point.x - (loc.x - bounds.midX) / w,
                            y: pinchStart.point.y - (loc.y - bounds.midY) / h)
            layoutVideo()
        default: break
        }
    }

    private func point(at p: CGPoint) {
        let n = normalized(p)
        link.send(.pointer(x: n.x, y: n.y))
        cursor = n
        lastLocalMove = Date()
        layoutCursor()
    }

}
