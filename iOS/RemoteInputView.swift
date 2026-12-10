import SwiftUI
import UIKit

/// Base for views that take the iPhone keyboard input and send it to the Mac
/// (with the special keys bar attached above the keyboard).
class RemoteInputView: UIView, UIKeyInput {
    let link: PhoneLink
    let controls: RemoteControls

    init(link: PhoneLink, controls: RemoteControls) {
        self.link = link
        self.controls = controls
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    override var canBecomeFirstResponder: Bool { true }

    private lazy var accessoryHost: UIHostingController<KeyAccessoryBar> = {
        let host = UIHostingController(rootView: KeyAccessoryBar(controls: controls, link: link))
        host.view.frame = CGRect(x: 0, y: 0, width: 0, height: 48)
        host.view.backgroundColor = .clear
        return host
    }()
    override var inputAccessoryView: UIView? { accessoryHost.view }

    func insertText(_ text: String) {
        if text == "\n" { return controls.press(.return, link: link) }
        let m = controls.takeModifiers()
        link.send(m.isEmpty ? .text(text) : .shortcut(key: text, modifiers: m))
    }

    func deleteBackward() { controls.press(.delete, link: link) }

    /// Shows or hides the keyboard according to `controls.keyboard`.
    func syncKeyboard() {
        let want = controls.keyboard
        DispatchQueue.main.async { _ = want ? self.becomeFirstResponder() : self.resignFirstResponder() }
    }
}

// MARK: - Remote control mode

/// Trackpad without video: 1 finger moves, tap = click, 2-finger tap = right click,
/// 2 fingers = scroll, hold and drag = drag.
final class TrackpadView: RemoteInputView {
    private var lastDrag = CGPoint.zero

    override init(link: PhoneLink, controls: RemoteControls) {
        super.init(link: link, controls: controls)
        backgroundColor = .secondarySystemFill
        let move = UIPanGestureRecognizer(target: self, action: #selector(moveCursor(_:)))
        move.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        scroll.minimumNumberOfTouches = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        let rightTap = UITapGestureRecognizer(target: self, action: #selector(rightTap(_:)))
        rightTap.numberOfTouchesRequired = 2
        let drag = UILongPressGestureRecognizer(target: self, action: #selector(drag(_:)))
        drag.minimumPressDuration = 0.35
        // Touches also reach the view, to draw each finger's trail.
        [move, scroll, tap, rightTap, drag].forEach {
            $0.cancelsTouchesInView = false
            addGestureRecognizer($0)
        }
        isMultipleTouchEnabled = true
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Visual feedback: a circle under each finger and a ripple on click.

    private var dots: [UITouch: CALayer] = [:]

    private func circle(at point: CGPoint, size: CGFloat) -> CALayer {
        let c = CALayer()
        c.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        c.cornerRadius = size / 2
        c.position = point
        layer.addSublayer(c)
        return c
    }

    private func ripple(at point: CGPoint) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let ring = circle(at: point, size: 56)
        ring.borderWidth = 1.5
        ring.borderColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
        ring.opacity = 0
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.6
        grow.toValue = 2.2
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.5
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: nil)
        CATransaction.commit()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let dot = circle(at: t.location(in: self), size: 56)
            dot.backgroundColor = UIColor.label.resolvedColor(with: traitCollection).withAlphaComponent(0.14).cgColor
            dots[t] = dot
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)  // stick to the finger, without the implicit animation
        for t in touches { dots[t]?.position = t.location(in: self) }
        CATransaction.commit()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        for t in touches {
            guard let dot = dots.removeValue(forKey: t) else { continue }
            CATransaction.begin()
            CATransaction.setCompletionBlock { dot.removeFromSuperlayer() }
            dot.opacity = 0
            CATransaction.commit()
        }
    }

    @objc private func moveCursor(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        let v = g.velocity(in: self)
        let gain = 1.2 + min(hypot(v.x, v.y) / 1000, 2.5)  // simple acceleration
        link.send(.move(dx: t.x * gain, dy: t.y * gain))
    }

    @objc private func scroll(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        link.send(.scroll(dx: t.x * 2, dy: t.y * 2))
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        ripple(at: g.location(in: self))
        link.send(.click(right: false))
    }

    @objc private func rightTap(_ g: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        ripple(at: g.location(in: self))
        link.send(.click(right: true))
    }

    @objc private func drag(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            lastDrag = p
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            link.send(.mouseButton(down: true))
        case .changed:
            link.send(.move(dx: (p.x - lastDrag.x) * 1.5, dy: (p.y - lastDrag.y) * 1.5))
            lastDrag = p
        default:
            link.send(.mouseButton(down: false))
        }
    }
}

struct TrackpadPad: UIViewRepresentable {
    let link: PhoneLink
    @ObservedObject var controls: RemoteControls

    func makeUIView(context: Context) -> TrackpadView { TrackpadView(link: link, controls: controls) }
    func updateUIView(_ v: TrackpadView, context: Context) { v.syncKeyboard() }
}

struct RemoteControlView: View {
    @EnvironmentObject private var link: PhoneLink
    @StateObject private var controls = RemoteControls()

    var body: some View {
        NavigationStack {
            content
                .macTitle()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(controls.keyboard ? "Hide Keyboard" : "Keyboard",
                               systemImage: controls.keyboard ? "keyboard.chevron.compact.down" : "keyboard") {
                            controls.keyboard.toggle()
                        }
                    }
                }
        }
    }

    private var content: some View {
        VStack(spacing: 18) {
            TrackpadPad(link: link, controls: controls)
                .clipShape(.rect(cornerRadius: 28))
                // 1 pt edge: separates the surface from the background without shadows.
                .overlay {
                    RoundedRectangle(cornerRadius: 28).strokeBorder(.primary.opacity(0.1)).allowsHitTesting(false)
                }
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: "cursorarrow").font(.title2)
                        Text("Trackpad").font(.footnote.weight(.medium))
                    }
                    .foregroundStyle(.tertiary)
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    Text("Tap to click · Two fingers to scroll or right-click · Hold to drag")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                        .allowsHitTesting(false)
                }
            if !controls.keyboard {
                pages.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .animation(.snappy, value: controls.keyboard)
    }

    // MARK: Button pages (swipe sideways to switch)

    @State private var page = 0
    private let pageTitles = ["Media", "Arrows", "Shortcuts"]

    private var pages: some View {
        VStack(spacing: 12) {
            // Named: shows which page you're on and lets you jump to it (swiping works too).
            Picker("Buttons", selection: $page.animation(.snappy)) {
                ForEach(pageTitles.indices, id: \.self) { i in Text(pageTitles[i]).tag(i) }
            }
            .pickerStyle(.segmented)
            TabView(selection: $page) {
                mediaPage.tag(0)
                arrowsPage.tag(1)
                shortcutsPage.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 248)
        }
        .sensoryFeedback(.selection, trigger: page)
    }

    private var mediaPage: some View {
        Grid(horizontalSpacing: 20, verticalSpacing: 14) {
            GridRow {
                round("backward.fill", "Previous") { link.send(.key(.previous)) }
                round("playpause.fill", "Play/Pause", big: true) { link.send(.key(.playPause)) }
                round("forward.fill", "Next") { link.send(.key(.next)) }
            }
            GridRow {
                round("speaker.minus.fill", "Volume down", repeats: true) { link.send(.key(.volumeDown)) }
                round("speaker.slash.fill", "Mute") { link.send(.key(.mute)) }
                round("speaker.plus.fill", "Volume up", repeats: true) { link.send(.key(.volumeUp)) }
            }
            GridRow {
                round("sun.min.fill", "Brightness down", repeats: true) { link.send(.key(.brightnessDown)) }
                round("keyboard", "Keyboard") { controls.keyboard = true }
                round("sun.max.fill", "Brightness up", repeats: true) { link.send(.key(.brightnessUp)) }
            }
        }
    }

    /// A cross like on a remote; arrows repeat while held.
    /// Corner keys are labeled: their symbols alone aren't recognizable.
    private var arrowsPage: some View {
        Grid(horizontalSpacing: 20, verticalSpacing: 8) {
            GridRow {
                round("escape", "Esc", showLabel: true) { controls.press(.escape, link: link) }
                round("arrow.up", "Up", repeats: true) { controls.press(.up, link: link) }
                round("delete.left", "Delete", showLabel: true, repeats: true) { controls.press(.delete, link: link) }
            }
            GridRow {
                round("arrow.left", "Left", repeats: true) { controls.press(.left, link: link) }
                round("return", "Return", big: true) { controls.press(.return, link: link) }
                round("arrow.right", "Right", repeats: true) { controls.press(.right, link: link) }
            }
            GridRow {
                round("arrow.right.to.line", "Tab", showLabel: true) { controls.press(.tab, link: link) }
                round("arrow.down", "Down", repeats: true) { controls.press(.down, link: link) }
                round("space", "Space", showLabel: true) { controls.press(.space, link: link) }
            }
        }
    }

    private var shortcutsPage: some View {
        Grid(horizontalSpacing: 20, verticalSpacing: 8) {
            GridRow {
                round("square.on.square", "Apps", showLabel: true) { link.send(.shortcut(key: "tab", modifiers: [.command])) }
                round("magnifyingglass", "Search", showLabel: true) { link.send(.shortcut(key: "space", modifiers: [.command])) }
                round("rectangle.3.group", "Windows", showLabel: true) { link.send(.system(.missionControl)) }
            }
            GridRow {
                round("arrow.up.left.and.arrow.down.right", "Full Screen", showLabel: true) {
                    link.send(.shortcut(key: "f", modifiers: [.control, .command]))
                }
                round("xmark.square", "Close", showLabel: true) { link.send(.shortcut(key: "w", modifiers: [.command])) }
                round("arrow.uturn.backward", "Undo", showLabel: true) { link.send(.shortcut(key: "z", modifiers: [.command])) }
            }
            GridRow {
                round("doc.on.doc", "Copy", showLabel: true) { link.send(.shortcut(key: "c", modifiers: [.command])) }
                round("doc.on.clipboard", "Paste", showLabel: true) { link.send(.shortcut(key: "v", modifiers: [.command])) }
                round("checklist", "Select All", showLabel: true) { link.send(.shortcut(key: "a", modifiers: [.command])) }
            }
        }
    }

    private func round(_ symbol: String, _ label: String, showLabel: Bool = false, big: Bool = false,
                       repeats: Bool = false, action: @escaping () -> Void) -> some View {
        RoundKey(symbol: symbol, label: label, showLabel: showLabel, big: big, repeats: repeats, action: action)
    }
}

/// Round glass button; the symbol bounces when tapped. The big one (the page's main action) is
/// filled. `repeats`: fires repeatedly while held (volume, brightness, arrows).
/// `label`: VoiceOver name; with `showLabel` it's also shown small underneath.
private struct RoundKey: View {
    let symbol: String
    let label: String
    let showLabel: Bool
    let big: Bool
    let repeats: Bool
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        let size: CGFloat = big ? 76 : showLabel ? 56 : 64
        VStack(spacing: 4) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                taps += 1
                action()
            } label: {
                Image(systemName: symbol)
                    .font(.system(size: big ? 26 : 20, weight: .semibold))
                    .foregroundStyle(big ? Color(.systemBackground) : .primary)
                    .symbolEffect(.bounce, value: taps)
                    .frame(width: size, height: size)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .glassEffect(.regular.tint(big ? .primary : nil).interactive(), in: .circle)
            .buttonRepeatBehavior(repeats ? .enabled : .disabled)
            if showLabel {
                Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityHidden(true)
            }
        }
    }
}
