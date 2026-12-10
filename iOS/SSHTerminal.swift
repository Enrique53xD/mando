import SwiftUI
import SwiftTerm

// Terminal for the App Store edition of the Mac app, which can't provide one: SSH through
// macOS Remote Login. The shell runs inside `screen`, so it keeps going after disconnecting.

/// What is kept per Mac, in the Keychain only.
private enum SSHKeychain {
    struct Login: Codable { var user: String; var password: String }
    enum Item: String { case login, hostKey }

    private static func query(_ item: Item, _ mac: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "com.enrique53xd.Mando.ssh.\(item.rawValue)",
         kSecAttrAccount: mac]
    }

    static func read(_ item: Item, _ mac: String) -> Data? {
        var q = query(item, mac)
        q[kSecReturnData] = true
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    /// nil deletes it.
    static func write(_ data: Data?, _ item: Item, _ mac: String) {
        SecItemDelete(query(item, mac) as CFDictionary)
        guard let data else { return }
        var q = query(item, mac)
        q[kSecValueData] = data
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

final class SSHTerminal: TermDelegate, ObservableObject {
    /// The terminal screen is open. Closing it disconnects; the session stays alive on the Mac.
    @Published var showing = false { didSet { if !showing { stop() } } }
    @Published private(set) var connecting = false
    @Published private(set) var error: String?
    @Published private(set) var keyChanged = false
    /// User name of the saved login; nil = signed out.
    @Published private(set) var user: String?
    /// Terminal numbers of this Mac, each one a `screen` session there.
    @Published private(set) var terminals: [Int] = [] {
        didSet { UserDefaults.standard.set(terminals, forKey: "sshTerminals." + mac) }
    }
    private(set) var current = 1

    private(set) var view: TermView?
    private var mac = ""
    private var host: String?
    /// Typed in the form, saved only once the Mac accepts it.
    private var typed: SSHKeychain.Login?
    private var task: Task<Void, Never>?
    private var input: AsyncStream<SSHShell.Input>.Continuation?

    private var saved: SSHKeychain.Login? {
        SSHKeychain.read(.login, mac).flatMap { try? JSONDecoder().decode(SSHKeychain.Login.self, from: $0) }
    }

    func use(mac: String, host: String?) {
        if mac != self.mac { error = nil; keyChanged = false }
        self.mac = mac
        self.host = host
        user = saved?.user
        terminals = UserDefaults.standard.array(forKey: "sshTerminals." + mac) as? [Int] ?? []
    }

    func signIn(user: String, password: String, fontSize: CGFloat) {
        typed = .init(user: user, password: password)
        open(terminals.first ?? 1, fontSize: fontSize)
    }

    func create(fontSize: CGFloat) {
        open((terminals.max() ?? 0) + 1, fontSize: fontSize)
    }

    /// Ends the session on the Mac too.
    func close(_ number: Int) {
        terminals.removeAll { $0 == number }
        if showing && current == number { showing = false }
        // Only to an already trusted Mac.
        guard let host, let login = saved, let key = SSHKeychain.read(.hostKey, mac) else { return }
        Task {
            do {
                try await SSHShell.run(host: host, user: login.user, password: login.password,
                                       pinned: String(decoding: key, as: UTF8.self), cols: 80, rows: 24,
                                       command: SSHShell.closeSession(number), input: AsyncStream { $0.finish() },
                                       opened: { _ in }, output: { _ in })
            } catch {
                await MainActor.run {
                    self.error = "Couldn't close Terminal \(number) on the Mac: \(error.localizedDescription)"
                    self.terminals = (self.terminals + [number]).sorted()
                }
            }
        }
    }

    func signOut() {
        SSHKeychain.write(nil, .login, mac)
        user = nil
        error = nil
    }

    /// Only on explicit request. Also forgets the password, so it is never sent to the new key unasked.
    func resetHostKey() {
        SSHKeychain.write(nil, .hostKey, mac)
        keyChanged = false
        signOut()
    }

    func open(_ number: Int, fontSize: CGFloat) {
        stop()
        current = number
        if !terminals.contains(number) { terminals.append(number) }
        error = nil
        keyChanged = false
        let v = TermView(frame: .zero, font: TerminalStore.font(fontSize))
        v.applyStyle()
        v.terminalDelegate = self
        v.onLayout = { [weak self] in self?.startIfReady() }
        view = v
        connecting = true
        showing = true
    }

    func toggleKeyboard() {
        guard let view else { return }
        if view.isFirstResponder { _ = view.resignFirstResponder() } else { _ = view.becomeFirstResponder() }
    }

    private func stop() {
        task?.cancel()
        task = nil
        input = nil
        connecting = false
    }

    /// Waits for the view's real size before asking for the terminal.
    private func startIfReady() {
        guard task == nil, showing, let view, view.bounds.width > 20, view.bounds.height > 20 else { return }
        guard let login = typed ?? saved else { return fail("Sign in again.") }
        typed = nil
        guard let host else { return fail("Couldn't find the Mac's address. Reconnect and try again.") }
        let mac = mac
        let command = SSHShell.persistentSession(current)
        let pinned = SSHKeychain.read(.hostKey, mac).map { String(decoding: $0, as: UTF8.self) }
        let size = view.getTerminal()
        let (cols, rows) = (size.cols, size.rows)
        let (stream, continuation) = AsyncStream<SSHShell.Input>.makeStream()
        input = continuation

        task = Task { @MainActor [weak self] in
            do {
                try await SSHShell.run(host: host, user: login.user, password: login.password, pinned: pinned,
                                       cols: cols, rows: rows, command: command, input: stream,
                                       opened: { fingerprint in
                    await MainActor.run {
                        guard let self, !Task.isCancelled else { return }
                        SSHKeychain.write(Data(fingerprint.utf8), .hostKey, mac)
                        SSHKeychain.write(try? JSONEncoder().encode(login), .login, mac)
                        self.user = login.user
                        self.connecting = false
                        _ = self.view?.becomeFirstResponder()
                    }
                }, output: { data in
                    await MainActor.run { view.feed(byteArray: ArraySlice([UInt8](data))) }
                })
                guard !Task.isCancelled else { return }
                self?.fail("The terminal disconnected. Open it again to pick up where you left off.")
            } catch {
                guard !Task.isCancelled, let self else { return }
                switch error {
                case SSHShell.Failure.wrongPassword:
                    self.signOut()
                    self.fail("Wrong user name or password. Use the ones you log in to your Mac with.")
                case SSHShell.Failure.hostKeyChanged:
                    self.keyChanged = true
                    self.fail("This Mac's identity key changed, so Mando didn't sign in. That's expected if you reinstalled macOS or replaced the Mac. Otherwise, another device may be impersonating it.")
                default:
                    self.fail("Couldn't connect. Check that Remote Login is on in System Settings > General > Sharing on your Mac.\n\n\(error.localizedDescription)")
                }
            }
        }
    }

    private func fail(_ message: String) {
        error = message
        showing = false
    }

    // MARK: TerminalViewDelegate

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        input?.yield(.data(Data(data)))
    }

    override func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        input?.yield(.resize(cols: newCols, rows: newRows))
    }
}

// MARK: - Views

private struct SSHTerminalHost: UIViewRepresentable {
    let view: TermView
    let fontSize: CGFloat
    func makeUIView(context: Context) -> TermView { view }
    func updateUIView(_ v: TermView, context: Context) {
        if v.font.pointSize != fontSize { v.font = TerminalStore.font(fontSize) }
    }
}

struct SSHTerminalsView: View {
    @EnvironmentObject private var link: PhoneLink
    @ObservedObject var ssh: SSHTerminal
    /// Shares the text size with the built-in terminals.
    @ObservedObject var store: TerminalStore
    @State private var user = ""
    @State private var password = ""
    @State private var confirmingReset = false

    var body: some View {
        NavigationStack {
            Form {
                if let error = ssh.error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        if ssh.keyChanged {
                            Button("Reset Trusted Key", role: .destructive) { confirmingReset = true }
                        }
                    }
                }
                if let name = ssh.user {
                    Section {
                        ForEach(ssh.terminals, id: \.self) { n in
                            Button("Terminal \(n)", systemImage: "apple.terminal") { ssh.open(n, fontSize: store.fontSize) }
                                .swipeActions {
                                    Button("Close", systemImage: "xmark", role: .destructive) { ssh.close(n) }
                                }
                        }
                        Button("New Terminal", systemImage: "plus") { ssh.create(fontSize: store.fontSize) }
                    } footer: {
                        Text("Signed in as \(name). Terminals keep running on your Mac when you close the app. Swipe to close one.")
                    }
                    Section {
                        Button("Sign Out and Forget Password", role: .destructive) {
                            password = ""
                            ssh.signOut()
                        }
                    }
                } else {
                    Section {
                        TextField("Mac user name", text: $user)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .onSubmit(signIn)
                        Button("Sign In", action: signIn)
                            .disabled(user.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                    } header: {
                        Text("Sign In to Your Mac")
                    } footer: {
                        Text("The App Store edition of Mando on your Mac uses SSH for the terminal. Your password goes only to your Mac, encrypted, and is saved in this device's Keychain.")
                    }
                    Section("On your Mac, once") {
                        Text("Open System Settings > General > Sharing and turn on Remote Login. Make sure your user is allowed.")
                            .font(.subheadline)
                    }
                }
            }
            .macTitle()
            .navigationDestination(isPresented: $ssh.showing) { terminalScreen }
        }
        .onAppear { ssh.use(mac: link.macName ?? "", host: link.macHost) }
        .confirmationDialog("Trust the new key?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset Trusted Key", role: .destructive) { ssh.resetHostKey() }
        } message: {
            Text("Only do this if you know why it changed. You'll need to sign in again.")
        }
    }

    private func signIn() {
        let name = user.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !password.isEmpty else { return }
        ssh.signIn(user: name, password: password, fontSize: store.fontSize)
    }

    @ViewBuilder
    private var terminalScreen: some View {
        if let view = ssh.view {
            SSHTerminalHost(view: view, fontSize: store.fontSize)
                .id(ObjectIdentifier(view))
                .padding(.horizontal, 4)
                .background(Color.black.ignoresSafeArea())
                .overlay { if ssh.connecting { ProgressView("Connecting…").tint(.white).foregroundStyle(.white) } }
                .navigationTitle("Terminal \(ssh.current)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbarVisibility(.hidden, for: .tabBar)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Keyboard", systemImage: "keyboard") { ssh.toggleKeyboard() }
                        Menu("More", systemImage: "ellipsis") {
                            ControlGroup {
                                Button("Smaller", systemImage: "textformat.size.smaller") { store.fontSize = max(8, store.fontSize - 1) }
                                Button("Larger", systemImage: "textformat.size.larger") { store.fontSize = min(24, store.fontSize + 1) }
                            }
                            Button("New Terminal", systemImage: "plus") { ssh.create(fontSize: store.fontSize) }
                            Button("Close Terminal", systemImage: "xmark.circle", role: .destructive) { ssh.close(ssh.current) }
                        }
                    }
                }
        }
    }
}
