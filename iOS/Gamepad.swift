import SwiftUI
import UIKit

// MARK: - Model

/// A gamepad control. The position is its center, normalized (0...1) in the play area.
struct PadElement: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable { case button, dpad, stick }

    var id = UUID()
    var kind: Kind
    var x: Double
    var y: Double
    /// Diameter in points.
    var size: Double
    /// Button: [key]. D-pad and joystick: [up, down, left, right].
    var keys: [UInt16]
    var label = ""
    /// Joystick: moves the mouse instead of pressing keys.
    var mouse = false

    static let wasd: [UInt16] = [13, 1, 0, 2]
    static let sizeRange: ClosedRange<Double> = 44...220
    static let arrows: [UInt16] = [126, 125, 123, 124]

    /// Changes the kind, reshaping the keys to what that kind needs.
    mutating func setKind(_ k: Kind) {
        kind = k
        if k == .button { keys = [keys.first ?? 49] } else if keys.count != 4 { keys = Self.wasd }
    }

    var title: String {
        switch kind {
        case .button: label.isEmpty ? PadKeys.name(keys.first ?? GameKeyCode.none) : label
        case .dpad: "D-pad"
        case .stick: "Joystick"
        }
    }
}

/// Assignable keys. The codes are Mac virtual key codes (physical ANSI position).
enum PadKeys {
    static let groups: [(String, [(UInt16, String)])] = [
        ("Special", [
            (GameKeyCode.none, "None"), (49, "Space"), (36, "Return"), (53, "Esc"), (48, "Tab"), (51, "Delete"),
        ]),
        ("Mouse", [(GameKeyCode.mouseLeft, "Left Click"), (GameKeyCode.mouseRight, "Right Click")]),
        ("Modifiers", [(56, "Shift"), (59, "Control"), (58, "Option"), (55, "Command")]),
        ("Arrows", [(126, "↑"), (125, "↓"), (123, "←"), (124, "→")]),
        ("Letters", [
            (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"), (34, "I"),
            (38, "J"), (40, "K"), (37, "L"), (46, "M"), (45, "N"), (31, "O"), (35, "P"), (12, "Q"), (15, "R"),
            (1, "S"), (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"), (16, "Y"), (6, "Z"),
        ]),
        ("Numbers", [
            (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0"),
        ]),
        ("Function Keys", [
            (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"), (96, "F5"), (97, "F6"),
            (98, "F7"), (100, "F8"), (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12"),
        ]),
        ("Symbols", [
            (27, "-"), (24, "="), (33, "["), (30, "]"), (41, ";"), (39, "'"), (43, ","), (47, "."), (44, "/"), (50, "`"),
        ]),
    ]

    private static let names = Dictionary(groups.flatMap(\.1), uniquingKeysWith: { a, _ in a })

    static func name(_ code: UInt16) -> String { names[code] ?? "?" }
}

/// A named layout (one per game, for example).
struct PadLayout: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var elements: [PadElement]
}

/// Layouts saved on the phone and which one is in use.
final class GamepadStore: ObservableObject {
    private static let key = "gamepadLayouts"
    private static let currentKey = "gamepadCurrentLayout"

    @Published var layouts: [PadLayout] {
        didSet { if let d = try? JSONEncoder().encode(layouts) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }
    @Published var currentID: UUID {
        didSet { UserDefaults.standard.set(currentID.uuidString, forKey: Self.currentKey) }
    }

    init() {
        let d = UserDefaults.standard
        let list: [PadLayout]
        if let data = d.data(forKey: Self.key), let saved = try? JSONDecoder().decode([PadLayout].self, from: data), !saved.isEmpty {
            list = saved
        } else if let data = d.data(forKey: "gamepadLayout"), let old = try? JSONDecoder().decode([PadElement].self, from: data) {
            list = [PadLayout(name: "My Layout", elements: old)]  // previous version: a single layout
        } else {
            list = [PadLayout(name: "My Layout", elements: Self.defaults)]
        }
        let saved = d.string(forKey: Self.currentKey).flatMap(UUID.init(uuidString:))
        layouts = list
        currentID = list.first { $0.id == saved }?.id ?? list[0].id
    }

    private var index: Int { layouts.firstIndex { $0.id == currentID } ?? 0 }
    var current: PadLayout { layouts[index] }

    var elements: [PadElement] {
        get { layouts[index].elements }
        set { layouts[index].elements = newValue }
    }

    func reset() { elements = Self.defaults }

    func newLayout() {
        add(PadLayout(name: uniqueName("New Layout"), elements: Self.defaults))
    }

    func duplicateCurrent() {
        var copy = current
        copy.id = UUID()
        copy.name = uniqueName("\(current.name) Copy")
        copy.elements = copy.elements.map { var e = $0; e.id = UUID(); return e }
        add(copy)
    }

    func rename(to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { layouts[index].name = trimmed }
    }

    func deleteCurrent() {
        guard layouts.count > 1 else { return }
        let i = index
        layouts.remove(at: i)
        currentID = layouts[max(0, i - 1)].id
    }

    private func add(_ layout: PadLayout) {
        layouts.append(layout)
        currentID = layout.id
    }

    private func uniqueName(_ base: String) -> String {
        var name = base, n = 2
        while layouts.contains(where: { $0.name == name }) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    /// Designed for the phone held sideways: WASD joystick and D-pad on the left, buttons on the right.
    static var defaults: [PadElement] {
        [
            PadElement(kind: .stick, x: 0.17, y: 0.6, size: 150, keys: PadElement.wasd),
            PadElement(kind: .dpad, x: 0.38, y: 0.8, size: 120, keys: PadElement.arrows),
            PadElement(kind: .button, x: 0.07, y: 0.14, size: 54, keys: [53]),
            PadElement(kind: .button, x: 0.6, y: 0.82, size: 62, keys: [56]),
            PadElement(kind: .button, x: 0.84, y: 0.78, size: 78, keys: [49]),
            PadElement(kind: .button, x: 0.74, y: 0.55, size: 66, keys: [12]),
            PadElement(kind: .button, x: 0.94, y: 0.55, size: 66, keys: [14]),
            PadElement(kind: .button, x: 0.84, y: 0.32, size: 66, keys: [15]),
        ]
    }
}

/// What gets drawn for each control while in use.
struct PadVisual: Equatable {
    var pressed = false
    /// Joystick knob position, -1...1.
    var knob = CGPoint.zero
    /// Active directions: 0 up, 1 down, 2 left, 3 right.
    var dirs: Set<Int> = []
}

// MARK: - Touches (UIKit: reliable multitouch with no delays)

/// Invisible layer over the controls. Each finger stays with the control where it started
/// (on buttons it can slide to another). Keys are sent on the touch itself, before drawing.
final class PadTouchView: UIView {
    var elements: [PadElement] = []
    var send: (RemoteCommand) -> Void = { _ in }
    var onVisual: ([UUID: PadVisual]) -> Void = { _ in }

    private var owners: [UITouch: UUID] = [:]
    /// How many controls are holding each key (two controls can share a key).
    private var held: [UInt16: Int] = [:]
    private var pressedBy: [UUID: Set<UInt16>] = [:]
    private var visual: [UUID: PadVisual] = [:]
    private var mouseVectors: [UUID: CGPoint] = [:]
    private var displayLink: CADisplayLink?
    private let press = UIImpactFeedbackGenerator(style: .rigid)
    private let soft = UIImpactFeedbackGenerator(style: .soft)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError() }

    private func center(_ e: PadElement) -> CGPoint { CGPoint(x: e.x * bounds.width, y: e.y * bounds.height) }

    /// The closest control under the finger, with some margin so you don't miss by millimeters.
    private func hit(_ p: CGPoint, buttonsOnly: Bool = false) -> PadElement? {
        var best: PadElement?
        var bestDistance = CGFloat.infinity
        for e in elements where !buttonsOnly || e.kind == .button {
            let c = center(e)
            let d = hypot(p.x - c.x, p.y - c.y) / CGFloat(e.size / 2)
            let reach: CGFloat = e.kind == .button ? 1.2 : 1.5
            if d <= reach, d < bestDistance { best = e; bestDistance = d }
        }
        return best
    }

    private func element(_ id: UUID) -> PadElement? { elements.first { $0.id == id } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        press.prepare()
        soft.prepare()
        for t in touches {
            guard let e = hit(t.location(in: self)), !owners.values.contains(e.id) else { continue }
            owners[t] = e.id
            if e.kind == .stick && e.mouse { press.impactOccurred(intensity: 0.6) }
            update(e, t.location(in: self))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let id = owners[t], let e = element(id) else { continue }
            let p = t.location(in: self)
            if e.kind == .button {
                // Slide the finger from one button to another, like on a real controller.
                if let other = hit(p, buttonsOnly: true), other.id != id, !owners.values.contains(other.id) {
                    set(e, keys: [])
                    owners[t] = other.id
                    update(other, p)
                }
                continue
            }
            update(e, p)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        for t in touches {
            guard let id = owners.removeValue(forKey: t), let e = element(id) else { continue }
            if e.kind == .stick && e.mouse {
                mouseVectors[id] = nil
                soft.impactOccurred(intensity: 0.4)
                show(id, PadVisual())
            } else {
                set(e, keys: [])
            }
        }
    }

    private func update(_ e: PadElement, _ p: CGPoint) {
        let c = center(e), r = e.size / 2
        var v = CGPoint(x: (p.x - c.x) / r, y: (p.y - c.y) / r)
        let len = hypot(v.x, v.y)
        if len > 1 { v = CGPoint(x: v.x / len, y: v.y / len) }
        switch e.kind {
        case .button:
            set(e, keys: [e.keys.first ?? GameKeyCode.none], visual: PadVisual(pressed: true))
        case .dpad:
            let dirs = directions(v, deadzone: 0.2)
            set(e, keys: keys(e, dirs), visual: PadVisual(pressed: !dirs.isEmpty, dirs: dirs))
        case .stick where e.mouse:
            mouseVectors[e.id] = len < 0.12 ? .zero : v
            show(e.id, PadVisual(pressed: true, knob: v))
            startMouse()
        case .stick:
            let dirs = directions(v, deadzone: 0.3)
            set(e, keys: keys(e, dirs), visual: PadVisual(pressed: true, knob: v, dirs: dirs))
        }
    }

    /// 8 directions: each axis counts if the finger is more than ~22° from the perpendicular.
    private func directions(_ v: CGPoint, deadzone: CGFloat) -> Set<Int> {
        let len = hypot(v.x, v.y)
        guard len > deadzone else { return [] }
        var d = Set<Int>()
        let s: CGFloat = 0.38
        if v.y / len < -s { d.insert(0) }
        if v.y / len > s { d.insert(1) }
        if v.x / len < -s { d.insert(2) }
        if v.x / len > s { d.insert(3) }
        return d
    }

    private func keys(_ e: PadElement, _ dirs: Set<Int>) -> Set<UInt16> {
        Set(dirs.compactMap { $0 < e.keys.count ? e.keys[$0] : nil })
    }

    private func set(_ e: PadElement, keys new: Set<UInt16>, visual v: PadVisual = PadVisual()) {
        let old = pressedBy[e.id] ?? []
        for k in new.subtracting(old) { down(k) }
        for k in old.subtracting(new) { up(k) }
        pressedBy[e.id] = new
        let before = visual[e.id] ?? PadVisual()
        if v.dirs != before.dirs || v.pressed != before.pressed {
            // Firm tap on press or direction change; a soft one on release or return to center.
            if e.kind == .button {
                if v.pressed { press.impactOccurred(intensity: 1) } else { soft.impactOccurred(intensity: 0.5) }
            } else if !v.dirs.isEmpty {
                press.impactOccurred(intensity: v.dirs.count > before.dirs.count ? 0.75 : 0.55)
            } else if !before.dirs.isEmpty {
                soft.impactOccurred(intensity: 0.4)
            }
        }
        show(e.id, v)
    }

    private func show(_ id: UUID, _ v: PadVisual) {
        guard visual[id] != v else { return }
        visual[id] = v
        onVisual(visual)
    }

    private func down(_ k: UInt16) {
        held[k, default: 0] += 1
        if held[k] == 1, k != GameKeyCode.none { send(.gameKey(code: k, down: true)) }
    }

    private func up(_ k: UInt16) {
        guard let n = held[k] else { return }
        if n <= 1 {
            held[k] = nil
            if k != GameKeyCode.none { send(.gameKey(code: k, down: false)) }
        } else {
            held[k] = n - 1
        }
    }

    // MARK: Mouse joystick

    private func startMouse() {
        guard displayLink == nil else { return }
        let dl = CADisplayLink(target: self, selector: #selector(tickMouse(_:)))
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    @objc private func tickMouse(_ dl: CADisplayLink) {
        if mouseVectors.isEmpty {
            dl.invalidate()
            displayLink = nil
            return
        }
        let frames = max(1, (dl.targetTimestamp - dl.timestamp) * 60)  // same speed at 60 or 120 Hz
        var dx = 0.0, dy = 0.0
        for v in mouseVectors.values {
            let speed = 22 * hypot(v.x, v.y) * frames  // curve: precise near the center, fast at the edge
            dx += v.x * speed
            dy += v.y * speed
        }
        if dx != 0 || dy != 0 { send(.move(dx: dx, dy: dy)) }
    }

    /// Leaving the gamepad must not leave any key held down on the Mac.
    func releaseAll() {
        for k in held.keys where k != GameKeyCode.none { send(.gameKey(code: k, down: false)) }
        held = [:]
        pressedBy = [:]
        owners = [:]
        mouseVectors = [:]
        displayLink?.invalidate()
        displayLink = nil
        visual = [:]
        onVisual([:])
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil { releaseAll() }
    }
}

private struct PadTouchSurface: UIViewRepresentable {
    let elements: [PadElement]
    let link: PhoneLink
    @Binding var visual: [UUID: PadVisual]

    func makeUIView(context: Context) -> PadTouchView {
        let v = PadTouchView()
        v.send = { [weak link] in link?.send($0) }
        let binding = $visual
        v.onVisual = { binding.wrappedValue = $0 }
        return v
    }

    func updateUIView(_ v: PadTouchView, context: Context) { v.elements = elements }
}

// MARK: - Drawing

private struct PadElementView: View {
    let element: PadElement
    let visual: PadVisual
    let editing: Bool
    var selected = false

    private var size: CGFloat { element.size }

    var body: some View {
        Group {
            switch element.kind {
            case .button: button
            case .dpad: dpad
            case .stick: stick
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if selected {
                Circle().strokeBorder(Color.accentColor, lineWidth: 3)
            } else if editing {
                Circle().strokeBorder(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
    }

    private var base: some View {
        Circle()
            .fill(Color.white.opacity(0.07))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1.5))
    }

    private var button: some View {
        Circle()
            .fill(visual.pressed ? Color.accentColor : Color.white.opacity(0.1))
            .overlay(Circle().strokeBorder(Color.white.opacity(visual.pressed ? 0.5 : 0.22), lineWidth: 1.5))
            .overlay {
                Text(element.title)
                    .font(.system(size: size * 0.28, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .padding(size * 0.12)
                    .foregroundStyle(.white.opacity(visual.pressed ? 1 : 0.85))
            }
            .scaleEffect(visual.pressed ? 0.92 : 1)
    }

    private static let arrowSymbols = ["arrowtriangle.up.fill", "arrowtriangle.down.fill",
                                       "arrowtriangle.left.fill", "arrowtriangle.right.fill"]
    private static let offsets = [CGPoint(x: 0, y: -1), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0), CGPoint(x: 1, y: 0)]

    private var dpad: some View {
        ZStack {
            base
            ForEach(0..<4, id: \.self) { i in
                let on = visual.dirs.contains(i)
                VStack(spacing: 1) {
                    Image(systemName: Self.arrowSymbols[i]).font(.system(size: size * 0.15))
                    Text(keyName(i)).font(.system(size: size * 0.09, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(on ? Color.accentColor : .white.opacity(0.7))
                .scaleEffect(on ? 1.15 : 1)
                .offset(x: Self.offsets[i].x * size * 0.3, y: Self.offsets[i].y * size * 0.3)
            }
        }
    }

    private var stick: some View {
        ZStack {
            base
            if element.mouse {
                Image(systemName: "computermouse").font(.system(size: size * 0.12)).foregroundStyle(.white.opacity(0.35))
                    .offset(y: size * 0.36)
            } else {
                ForEach(0..<4, id: \.self) { i in
                    Text(keyName(i))
                        .font(.system(size: size * 0.09, weight: .semibold))
                        .foregroundStyle(visual.dirs.contains(i) ? Color.accentColor : .white.opacity(0.45))
                        .offset(x: Self.offsets[i].x * size * 0.4, y: Self.offsets[i].y * size * 0.4)
                }
            }
            Circle()
                .fill(visual.pressed ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.22))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1.5))
                .frame(width: size * 0.44, height: size * 0.44)
                .offset(x: visual.knob.x * size * 0.3, y: visual.knob.y * size * 0.3)
        }
    }

    private func keyName(_ i: Int) -> String {
        i < element.keys.count ? PadKeys.name(element.keys[i]) : ""
    }
}

// MARK: - Screen

struct GamepadView: View {
    @EnvironmentObject private var link: PhoneLink
    @StateObject private var store = GamepadStore()
    @State private var visual: [UUID: PadVisual] = [:]
    @State private var editing = false
    /// Control whose editor (popover next to the control) is open.
    @State private var selected: UUID?
    /// Size when the pinch started, to scale from there.
    @State private var pinchStart: Double?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmReset = false
    @State private var confirmDelete = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if geo.size.height > geo.size.width {
                    Label("Rotate your phone to play", systemImage: "rotate.right")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if editing {
                    // Tapping outside the controls closes the inspector.
                    Color.clear.contentShape(.rect).onTapGesture { selected = nil }
                }
                ForEach(store.elements) { e in
                    element(e, in: geo.size)
                }
                if !editing {
                    PadTouchSurface(elements: store.elements, link: link, visual: $visual)
                }
            }
            .coordinateSpace(.named("pad"))
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) {
            if selected == nil {
                topBar.padding(.top, 6).transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if !editing {
                Text("Each control presses a key on your Mac. Open your game there, or tap \(Image(systemName: "slider.horizontal.3")) to change keys.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                    .allowsHitTesting(false)
            }
        }
        .overlay { inspector }
        .animation(.smooth(duration: 0.3), value: selected)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)  // a finger at the edge shouldn't open Control Center
        .sensoryFeedback(.selection, trigger: store.currentID)
        .alert("Rename Layout", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { store.rename(to: newName) }
        }
        .confirmationDialog("Reset \u{201C}\(store.current.name)\u{201D} to the default controls?",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset Layout", role: .destructive) { store.reset() }
        }
        .confirmationDialog("Delete \u{201C}\(store.current.name)\u{201D}?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Layout", role: .destructive) { store.deleteCurrent() }
        }
        .onChange(of: editing) { _, on in if !on { selected = nil } }
    }

    // MARK: Controls

    private func element(_ e: PadElement, in size: CGSize) -> some View {
        PadElementView(element: e, visual: visual[e.id] ?? PadVisual(), editing: editing, selected: selected == e.id)
            .accessibilityElement()
            .accessibilityLabel(e.title)
            .accessibilityAddTraits(.isButton)
            .position(x: e.x * size.width, y: e.y * size.height)
            .gesture(move(e, in: size), including: editing ? .all : .none)
            .simultaneousGesture(resize(e), including: editing ? .all : .none)
            .onTapGesture {
                guard editing else { return }
                selected = selected == e.id ? nil : e.id
            }
            .contextMenu(editing ? ContextMenu {
                Button("Edit", systemImage: "slider.horizontal.3") { selected = e.id }
                Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(e) }
                Button("Delete", systemImage: "trash", role: .destructive) { delete(e.id) }
            } : nil)
    }

    /// Full-height inspector panel, on the opposite side from the control so it stays visible.
    @ViewBuilder
    private var inspector: some View {
        if let id = selected, let e = store.elements.first(where: { $0.id == id }) {
            let onLeft = e.x > 0.5
            PadElementEditor(element: binding(for: id),
                             onDuplicate: { duplicate(e) },
                             onDelete: { delete(id) },
                             onClose: { selected = nil })
                .frame(width: 320)
                .frame(maxHeight: .infinity)
                .glassEffect(.regular, in: .rect(cornerRadius: 26))
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: onLeft ? .leading : .trailing)
                .transition(.move(edge: onLeft ? .leading : .trailing).combined(with: .opacity))
                .id(onLeft)  // if the control crosses to the other half, the panel switches sides
        }
    }

    private func move(_ e: PadElement, in size: CGSize) -> some Gesture {
        DragGesture(coordinateSpace: .named("pad")).onChanged { v in
            guard let i = store.elements.firstIndex(where: { $0.id == e.id }) else { return }
            store.elements[i].x = min(max(v.location.x / size.width, 0.02), 0.98)
            store.elements[i].y = min(max(v.location.y / size.height, 0.02), 0.98)
        }
    }

    /// Pinching a control in edit mode makes it bigger or smaller.
    private func resize(_ e: PadElement) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                guard let i = store.elements.firstIndex(where: { $0.id == e.id }) else { return }
                let start = pinchStart ?? store.elements[i].size
                pinchStart = start
                store.elements[i].size = min(max(start * v.magnification, PadElement.sizeRange.lowerBound),
                                             PadElement.sizeRange.upperBound)
            }
            .onEnded { _ in pinchStart = nil }
    }

    /// Doesn't crash if the control is deleted while the editor is closing.
    private func binding(for id: UUID) -> Binding<PadElement> {
        Binding(
            get: { store.elements.first { $0.id == id } ?? PadElement(kind: .button, x: 0.5, y: 0.5, size: 66, keys: [49]) },
            set: { new in
                if let i = store.elements.firstIndex(where: { $0.id == id }) { store.elements[i] = new }
            })
    }

    private func add(_ kind: PadElement.Kind) {
        let e = switch kind {
        case .button: PadElement(kind: .button, x: 0.5, y: 0.55, size: 66, keys: [49])
        case .dpad: PadElement(kind: .dpad, x: 0.5, y: 0.55, size: 120, keys: PadElement.arrows)
        case .stick: PadElement(kind: .stick, x: 0.5, y: 0.55, size: 150, keys: PadElement.wasd)
        }
        store.elements.append(e)
        selected = e.id
    }

    /// The copy is offset a little so you can see there are two.
    private func duplicate(_ e: PadElement) {
        var copy = store.elements.first { $0.id == e.id } ?? e
        copy.id = UUID()
        copy.x = min(copy.x + 0.08, 0.95)
        copy.y = min(copy.y + 0.06, 0.95)
        selected = nil
        store.elements.append(copy)
    }

    private func delete(_ id: UUID) {
        selected = nil
        withAnimation(.snappy) { store.elements.removeAll { $0.id == id } }
    }

    // MARK: Top bar

    private var topBar: some View {
        GlassEffectContainer {
            HStack(spacing: 4) {
                if editing {
                    layoutMenu
                    Menu {
                        Button { add(.button) } label: {
                            Label("Button", systemImage: "circle.fill")
                            Text("Presses one key or a mouse button")
                        }
                        Button { add(.dpad) } label: {
                            Label("D-pad", systemImage: "dpad.fill")
                            Text("Four directions, like the arrow keys")
                        }
                        Button { add(.stick) } label: {
                            Label("Joystick", systemImage: "l.joystick.fill")
                            Text("Smooth movement with keys or the pointer")
                        }
                    } label: {
                        barIcon("plus")
                    }
                    .accessibilityLabel("Add Control")
                    Text("Drag to move · Pinch to resize · Tap to edit")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .padding(.horizontal, 6)
                    Button { editing = false } label: {
                        Text("Done").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 36)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button { link.leaveImmersive() } label: { barIcon("xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Exit Gamepad")
                    layoutMenu
                    Button { editing = true } label: { barIcon("slider.horizontal.3") }
                        .buttonStyle(.plain).accessibilityLabel("Edit Gamepad")
                }
            }
            .padding(4)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    /// Switch layouts (even while playing) and manage them.
    private var layoutMenu: some View {
        Menu {
            Picker("Layout", selection: $store.currentID) {
                ForEach(store.layouts) { Text($0.name).tag($0.id) }
            }
            Divider()
            Button("New Layout", systemImage: "plus") { store.newLayout(); editing = true }
            Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicateCurrent() }
            Button("Rename…", systemImage: "pencil") {
                newName = store.current.name
                renaming = true
            }
            Button("Reset to Default…", systemImage: "arrow.counterclockwise") { confirmReset = true }
            if store.layouts.count > 1 {
                Button("Delete Layout…", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        } label: {
            HStack(spacing: 4) {
                Text(store.current.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: 180)
            .frame(height: 36)
            .contentShape(.rect)
        }
        .accessibilityLabel("Layout, \(store.current.name)")
    }

    private func barIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .frame(width: 40, height: 36)
            .contentShape(.rect)
    }
}

// MARK: - Control editor

/// Sits in a panel beside the gamepad, so changes show live on the control.
private struct PadElementEditor: View {
    @Binding var element: PadElement
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: Binding(get: { element.kind }, set: { element.setKind($0) })) {
                    Text("Button").tag(PadElement.Kind.button)
                    Text("D-pad").tag(PadElement.Kind.dpad)
                    Text("Joystick").tag(PadElement.Kind.stick)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                switch element.kind {
                case .button:
                    Section {
                        keyRow("Key", 0)
                        TextField("Label (optional)", text: $element.label)
                    }
                case .dpad, .stick:
                    if element.kind == .stick {
                        Section {
                            Toggle("Move the Pointer", isOn: $element.mouse)
                        } footer: {
                            Text("Moves the Mac's pointer instead of pressing keys, to aim or look around.")
                        }
                    }
                    if !(element.kind == .stick && element.mouse) {
                        Section {
                            keyRow("Up", 0)
                            keyRow("Down", 1)
                            keyRow("Left", 2)
                            keyRow("Right", 3)
                        } header: {
                            HStack {
                                Text("Directions")
                                Spacer()
                                Button("WASD") { element.keys = PadElement.wasd }
                                Button("Arrows") { element.keys = PadElement.arrows }.padding(.leading, 12)
                            }
                            .textCase(nil)
                        }
                    }
                }

                Section("Size") {
                    Slider(value: $element.size, in: PadElement.sizeRange) {
                        Text("Size")
                    } minimumValueLabel: {
                        Image(systemName: "circle").font(.caption2)
                    } maximumValueLabel: {
                        Image(systemName: "circle").font(.title3)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .listSectionSpacing(.compact)
            .contentMargins(.top, 4, for: .scrollContent)
            .navigationTitle(element.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // In landscape there's no height to put these at the end of the list: they go on top, always at hand.
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("Delete Control", systemImage: "trash", role: .destructive, action: onDelete)
                        .tint(.red)
                    Button("Duplicate", systemImage: "plus.square.on.square", action: onDuplicate)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onClose) }
            }
        }
    }

    /// Row showing the current key as a keycap; opens the grid to pick another.
    private func keyRow(_ title: String, _ i: Int) -> some View {
        let key = Binding(
            get: { i < element.keys.count ? element.keys[i] : GameKeyCode.none },
            set: { if i < element.keys.count { element.keys[i] = $0 } })
        return NavigationLink {
            KeyGrid(title: title, key: key)
        } label: {
            LabeledContent(title) { Keycap(name: PadKeys.name(key.wrappedValue)) }
        }
    }
}

/// A drawn keycap (to show the assigned key).
private struct Keycap: View {
    let name: String
    var selected = false
    /// In the grid it fills the whole cell.
    var fill = false

    var body: some View {
        Text(name)
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(selected ? Color.white : .primary)
            .padding(.horizontal, 8)
            .frame(minWidth: 34, maxWidth: fill ? .infinity : nil, minHeight: fill ? 36 : 30)
            .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 7))
    }
}

/// All keys laid out like a keyboard, in groups; tapping one assigns it and goes back.
private struct KeyGrid: View {
    let title: String
    @Binding var key: UInt16
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(PadKeys.groups, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.0)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            let wide = group.1.contains { $0.1.count > 2 }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 78 : 40), spacing: 6)], spacing: 6) {
                                ForEach(group.1, id: \.0) { code, name in
                                    Button {
                                        key = code
                                        dismiss()
                                    } label: {
                                        Keycap(name: name, selected: code == key, fill: true)
                                    }
                                    .buttonStyle(.plain)
                                    .id(code)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .onAppear { proxy.scrollTo(key, anchor: .center) }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: key)
    }
}
