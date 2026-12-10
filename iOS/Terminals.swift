import SwiftUI
import SwiftTerm

// Mac terminals. They live in a process on the Mac that keeps running even if this app or the
// Mac app is closed: when you come back they're requested again and their last output is redrawn.

/// A terminal open on the phone: its view and that view's connection to the Mac.
final class TermSession: TermDelegate {
    let id: UInt32
    let view: TermView
    weak var store: TerminalStore?
    private(set) var attached = false
    /// Open the keyboard as soon as it's ready (newly created terminal).
    var focusWhenReady = false

    init(id: UInt32, store: TerminalStore) {
        self.id = id
        self.store = store
        view = TermView(frame: .zero, font: TerminalStore.font(store.fontSize))
        super.init()
        view.terminalDelegate = self
        view.applyStyle()
        view.onLayout = { [weak self] in self?.attachIfReady() }
    }

    /// Output isn't requested until the real size is known (how many columns fit on screen).
    private func attachIfReady() {
        guard !attached, view.bounds.width > 20, view.bounds.height > 20 else { return }
        attached = true
        let t = view.getTerminal()
        store?.send(.attach(id: id, cols: t.cols, rows: t.rows))
        if focusWhenReady {
            focusWhenReady = false
            DispatchQueue.main.async { _ = self.view.becomeFirstResponder() }
        }
    }

    func feed(_ data: Data) {
        view.feed(byteArray: ArraySlice([UInt8](data)))
    }

    // MARK: TerminalViewDelegate

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        store?.send(.input(id: id, data: Data(data)))
    }

    override func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard attached else { return }
        store?.send(.resize(id: id, cols: newCols, rows: newRows))
    }
}

/// What every terminal view needs; subclasses say where input and size changes go.
class TermDelegate: NSObject, TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) {}
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) { UIPasteboard.general.string = text }
    }
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) {
            UIApplication.shared.open(url)
        }
    }
}

/// SwiftTerm view that reports once it has a size.
final class TermView: TerminalView {
    var onLayout: (() -> Void)?

    func applyStyle() {
        nativeBackgroundColor = .black
        nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
        keyboardAppearance = .dark
        optionAsMetaKey = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

final class TerminalStore: ObservableObject {
    @Published private(set) var list: [TerminalInfo] = []
    @Published private(set) var loaded = false
    /// Terminal being viewed; nil = terminal list.
    @Published var current: UInt32?
    @Published var error: String?
    /// Changes on reconnect: views are recreated and the Mac redraws them from scratch.
    @Published private(set) var generation = 0
    @Published var fontSize: CGFloat = UserDefaults.standard.object(forKey: "terminalFontSize") as? CGFloat ?? 12 {
        didSet {
            UserDefaults.standard.set(fontSize, forKey: "terminalFontSize")
            sessions.values.forEach { $0.view.font = Self.font(fontSize) }
        }
    }

    weak var link: PhoneLink?
    private var sessions: [UInt32: TermSession] = [:]
    private var waitingForNew = false

    static func font(_ size: CGFloat) -> UIFont { .monospacedSystemFont(ofSize: size, weight: .regular) }

    func send(_ request: TerminalRequest) { link?.send(.terminal(request)) }

    func refresh() { send(.list) }

    func create() {
        waitingForNew = true
        send(.create(cols: 60, rows: 30))  // the real size is sent when it appears
    }

    func close(_ id: UInt32) { send(.close(id: id)) }

    func session(_ id: UInt32) -> TermSession {
        if let s = sessions[id] { return s }
        let s = TermSession(id: id, store: self)
        sessions[id] = s
        return s
    }

    func toggleKeyboard() {
        guard let id = current, let s = sessions[id] else { return }
        if s.view.isFirstResponder { _ = s.view.resignFirstResponder() } else { _ = s.view.becomeFirstResponder() }
    }

    /// New connection to the Mac: old sessions no longer get output, so everything is requested again.
    func reconnected() {
        sessions = [:]
        generation += 1
        refresh()
    }

    func handle(_ event: TerminalEvent) {
        switch event {
        case .list(let terminals):
            list = terminals
            loaded = true
            let alive = Set(terminals.map(\.id))
            sessions = sessions.filter { alive.contains($0.key) }
            if let c = current, !alive.contains(c) { current = nil }
        case .created(let info):
            if !list.contains(where: { $0.id == info.id }) { list.append(info) }
            if waitingForNew {
                waitingForNew = false
                session(info.id).focusWhenReady = true
                current = info.id
            }
        case .replay(let id, let data), .output(let id, let data):
            sessions[id]?.feed(data)
        case .exited(let id):
            list.removeAll { $0.id == id }
            sessions[id] = nil
            if current == id { current = nil }
        case .error(let text):
            waitingForNew = false
            error = text
        }
    }
}

// MARK: - Views

private struct TerminalHost: UIViewRepresentable {
    let session: TermSession
    func makeUIView(context: Context) -> TermView { session.view }
    func updateUIView(_ v: TermView, context: Context) {}
}

struct TerminalsView: View {
    @EnvironmentObject private var link: PhoneLink
    @ObservedObject var store: TerminalStore

    var body: some View {
        // The list is the root; opening a terminal is a normal push (system back button and swipe to return).
        NavigationStack(path: Binding(get: { store.current.map { [$0] } ?? [] },
                                      set: { store.current = $0.last })) {
            terminalList
                .macTitle()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New Terminal", systemImage: "plus") { store.create() }
                    }
                }
                .navigationDestination(for: UInt32.self) { id in terminalScreen(id) }
        }
        .task {
            // Keep titles and directories current (what runs in each one changes on its own).
            while !Task.isCancelled {
                store.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .alert("Terminal", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }

    // MARK: Single terminal

    private func terminalScreen(_ id: UInt32) -> some View {
        let info = store.list.first { $0.id == id }
        return TerminalHost(session: store.session(id))
            .id("\(id)-\(store.generation)")
            .padding(.horizontal, 4)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(info?.title ?? "Terminal")
            .navigationSubtitle(info?.directory ?? "")
            .navigationBarTitleDisplayMode(.inline)
            // Only this terminal's bar is dark, over the black background; the rest of the app doesn't change.
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarVisibility(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Keyboard", systemImage: "keyboard") { store.toggleKeyboard() }
                    Menu("More", systemImage: "ellipsis") {
                        ControlGroup {
                            Button("Smaller", systemImage: "textformat.size.smaller") { store.fontSize = max(8, store.fontSize - 1) }
                            Button("Larger", systemImage: "textformat.size.larger") { store.fontSize = min(24, store.fontSize + 1) }
                        }
                        Button("New Terminal", systemImage: "plus") { store.create() }
                        Button("Close Terminal", systemImage: "xmark.circle", role: .destructive) { store.close(id) }
                    }
                }
            }
    }

    // MARK: List

    @ViewBuilder
    private var terminalList: some View {
        if !store.loaded {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.list.isEmpty {
            ContentUnavailableView {
                Label("No Terminals", systemImage: "apple.terminal")
            } description: {
                Text("Type commands on your Mac from here. A terminal keeps running on the Mac even when you close the app.")
            } actions: {
                Button("New Terminal", systemImage: "plus") { store.create() }
                    .buttonStyle(.glassProminent)
            }
        } else {
            List {
                Section {
                    ForEach(store.list) { t in
                        NavigationLink(value: t.id) { row(t) }
                            .swipeActions {
                                Button("Close", systemImage: "xmark", role: .destructive) { store.close(t.id) }
                            }
                    }
                } footer: {
                    Text("They keep running on the Mac even when you close the app. Swipe to close one.")
                }
            }
        }
    }

    private func row(_ t: TerminalInfo) -> some View {
        HStack(spacing: 12) {
            // A tiny terminal window: black with its prompt.
            Text(">_")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(.green)
                .frame(width: 36, height: 30)
                .background(.black, in: .rect(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.body.weight(.medium))
                Text(t.directory).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            Text(t.created, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }
}
