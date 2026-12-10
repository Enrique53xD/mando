import UIKit
import Network

struct FoundMac: Identifiable, Hashable {
    let name: String
    let endpoint: NWEndpoint
    var id: String { name }
}

/// Finds Macs through Bonjour (or connects by IP), receives video and sends mouse and keyboard.
final class PhoneLink: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle
        case connecting(String)
        case connected(String)
        /// First time with this Mac: you have to type the code it shows.
        case pairing(String, wrongCode: Bool)
        case failed(String)
    }

    @Published private(set) var status: Status = .idle {
        didSet {
            updateAudio()
            UIApplication.shared.isIdleTimerDisabled = isConnected  // keep the screen on while controlling
            if !isConnected {  // the next Mac says what it is again
                isStoreMac = false
                ssh.showing = false
            }
        }
    }
    /// The Mac runs the App Store edition: no extra display, and terminals go over SSH.
    @Published private(set) var isStoreMac = false
    /// Sheet explaining the two editions of the Mac app.
    @Published var showingEditions = false
    let ssh = SSHTerminal()
    /// IP or name of the connected Mac, also when it was found through Bonjour.
    var macHost: String? {
        guard case .hostPort(let host, _) = connection?.currentPath?.remoteEndpoint else { return nil }
        switch host {
        case .ipv4(let a): return String("\(a)".prefix { $0 != "%" })
        case .ipv6(let a): return "\(a)"  // link-local needs its %interface
        case .name(let name, _): return name
        @unknown default: return nil
        }
    }
    /// If a working connection to a Mac drops, it retries a few times before giving up.
    private var droppedRetries = 0
    private var wasConnectedToTarget = false
    /// Play the Mac's sound.
    @Published var audioOn = UserDefaults.standard.object(forKey: "audioOn") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(audioOn, forKey: "audioOn")
            send(.setAudio(audioOn))
            updateAudio()
        }
    }
    /// App section (tabs). It always opens on remote control.
    enum Mode: Hashable {
        case control, screen, terminal, gamepad
        /// Full screen sections: no tab bar, with a button to go back.
        var immersive: Bool { self == .screen || self == .gamepad }
    }

    @Published var mode: Mode = .control {
        didSet {
            guard mode != oldValue else { return }
            if !oldValue.immersive { lastTab = oldValue }
            if extending && mode != .screen { toggleExtending() }  // leaving the screen removes the extra display
            send(.setVideo(wantsVideo))  // only the screen needs video
            updateAudio()
        }
    }
    /// Last tab with a bar, where you return after leaving screen or gamepad.
    private(set) var lastTab: Mode = .control

    func leaveImmersive() { mode = lastTab }

    let terminals = TerminalStore()
    private var wantsVideo: Bool { mode == .screen }
    /// Sheet to see all Macs and switch while connected.
    @Published var showingPicker = false
    private let audio = AudioPlayer()

    private func updateAudio() {
        if isConnected && audioOn && wantsVideo { audio.start() } else { audio.stop() }
    }
    @Published private(set) var found: [FoundMac] = []
    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var currentDisplay: UInt32 = 0
    @Published private(set) var hostError: String?
    /// This device is acting as an extra display for the Mac (virtual display).
    @Published private(set) var extending = false

    /// Asks the Mac for an extra display the size of this window, or removes it.
    func toggleExtending() {
        if isStoreMac {
            showingEditions = true  // explains why it isn't there
            return
        }
        if extending {
            send(.stopExtending)
        } else {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            guard let size = scene?.keyWindow?.bounds.size else { return }
            send(.extendDisplay(width: Int(size.width), height: Int(size.height)))
            mode = .screen
        }
        extending.toggle()
    }
    @Published var manualAddress = UserDefaults.standard.string(forKey: "manualAddress") ?? ""

    // Video and cursor: high frequency, no @Published. Called on the network queue.
    var onVideoFormat: (([Data]) -> Void)?
    var onVideoFrame: ((Data, Bool) -> Void)?
    var onCursor: ((CGPoint) -> Void)?
    /// Image, hot spot and size in Mac points.
    var onCursorImage: ((CGImage, CGPoint, CGSize) -> Void)?

    /// Size in points of the display being viewed (to turn movements into coordinates).
    var currentDisplaySize: CGSize? {
        displays.first { $0.id == currentDisplay }.map { CGSize(width: $0.width, height: $0.height) }
    }

    private let queue = DispatchQueue(label: "macremote.phone.net", qos: .userInteractive)
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var target: (endpoint: NWEndpoint, label: String, address: String?)?
    private var relay: WatchRelay?
    /// If the user disconnected manually, don't reconnect automatically.
    private var autoConnect = true
    /// Identifies this phone to the Mac (the name can be spoofed).
    private let token: String = {
        if let t = UserDefaults.standard.string(forKey: "token") { return t }
        let t = UUID().uuidString
        UserDefaults.standard.set(t, forKey: "token")
        return t
    }()

    var isConnected: Bool { if case .connected = status { true } else { false } }
    var macName: String? { if case .connected(let n) = status { n } else { nil } }

    override init() {
        super.init()
        terminals.link = self
        startBrowsing()
        relay = WatchRelay(link: self)
        // Give Bonjour a moment to find the Macs on the network, then try them in cascade.
        if !recents.isEmpty {
            status = .connecting(recents[0].name)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.startCascade() }
        }
    }

    // MARK: Recents and cascading connection

    /// A Mac you've connected to before. `address` is the manually typed IP; nil if found through Bonjour.
    struct RecentMac: Codable, Equatable {
        var name: String
        var address: String?
        /// The Mac's VPN addresses, which it sends on connect: tried when it isn't on the network.
        var remote: [String]?
    }

    /// Most recent first.
    @Published private(set) var recents: [RecentMac] = {
        if let d = UserDefaults.standard.data(forKey: "recentMacs"),
           let list = try? JSONDecoder().decode([RecentMac].self, from: d) { return list }
        // Previous version: only the last Mac was saved.
        return UserDefaults.standard.string(forKey: "lastMac").map { [RecentMac(name: $0, address: nil)] } ?? []
    }()

    private func remember(_ mac: RecentMac) {
        var mac = mac
        if mac.remote == nil { mac.remote = recents.first { $0.name == mac.name }?.remote }
        recents.removeAll { $0.name == mac.name || ($0.address != nil && $0.address == mac.address) }
        recents.insert(mac, at: 0)
        recents = Array(recents.prefix(10))
        if let d = try? JSONEncoder().encode(recents) { UserDefaults.standard.set(d, forKey: "recentMacs") }
    }

    /// Macs still to try on launch (nil = no cascade in progress).
    private var cascade: [RecentMac]?
    private var attempt = 0
    private let launchTime = Date()
    /// How long a Mac has to answer before moving to the next one.
    private let attemptTimeout = 4.0
    /// Away from home a VPN can take a while to open a path (relay): it gets more time.
    private let remoteTimeout = 12.0
    private var triedManual = false

    private func startCascade() {
        guard connection == nil, !isConnected else { return }
        cascade = recents
        triedManual = false
        tryNextInCascade()
    }

    private func tryNextInCascade() {
        guard var pending = cascade else { return }
        connection?.cancel()
        connection = nil
        while !pending.isEmpty {
            let mac = pending.removeFirst()
            cascade = pending
            if let address = mac.address {
                return connect(address: address, label: mac.name, cascading: true)
            }
            if let found = found.first(where: { $0.name == mac.name }) {
                return connect(to: found.endpoint, label: found.name, cascading: true)
            }
            // Bonjour can be slow to find it (especially right after launch): give it a bit longer.
            if Date().timeIntervalSince(launchTime) < 4 {
                cascade = [mac] + pending
                status = .connecting(mac.name)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.tryNextInCascade() }
                return
            }
            // Not on the network: try its VPN addresses, if it ever sent them.
            if let remote = mac.remote, !remote.isEmpty {
                pending = remote.map { RecentMac(name: mac.name, address: $0) } + pending
                cascade = pending
            }
        }
        // A Mac found through Bonjour has no saved IP: away from home, try the manually typed one.
        if !triedManual, !manualAddress.isEmpty {
            triedManual = true
            cascade = []
            return connect(address: manualAddress, label: manualAddress, cascading: true)
        }
        cascade = nil
        target = nil
        status = .idle  // none available: main menu
    }

    /// If a cascade attempt fails, move to the next one instead of showing the error.
    private func cascadeFailed() -> Bool {
        guard cascade != nil else { return false }
        tryNextInCascade()
        return true
    }

    /// A working connection dropped (Wi-Fi, the Mac fell asleep...): retry automatically.
    private func retryIfDropped() -> Bool {
        guard autoConnect, wasConnectedToTarget, let target, droppedRetries < 10 else { return false }
        droppedRetries += 1
        connection?.cancel()
        connection = nil
        status = .connecting("Reconnecting to \(target.label)")
        let delay = min(Double(droppedRetries), 5)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard self.autoConnect, self.connection == nil, let t = self.target, t.label == target.label else { return }
            self.connect(to: t.endpoint, label: t.label, address: t.address, keepRetrying: true)
        }
        return true
    }

    // MARK: Discovery

    private func startBrowsing() {
        browser?.cancel()
        let b = NWBrowser(for: .bonjour(type: "_\(remoteServiceType)._tcp", domain: nil), using: Wire.parameters)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let macs = results.compactMap { r -> FoundMac? in
                guard case .service(let name, _, _, _) = r.endpoint else { return nil }
                return FoundMac(name: name, endpoint: r.endpoint)
            }.sorted { $0.name < $1.name }
            DispatchQueue.main.async { self?.found = macs }
        }
        b.start(queue: queue)
        browser = b
    }

    // MARK: Connection

    /// Picked by hand: cancels the cascade.
    func connect(_ mac: FoundMac) {
        cascade = nil
        connect(to: mac.endpoint, label: mac.name)
    }

    func connect(_ recent: RecentMac) {
        cascade = nil
        if let address = recent.address {
            connect(address: address, label: recent.name)
        } else if let mac = found.first(where: { $0.name == recent.name }) {
            connect(to: mac.endpoint, label: mac.name)
        } else {
            status = .failed("\(recent.name) isn't available on this network.")
        }
    }

    /// "192.168.0.11", "100.x.y.z", "my-mac.local" or with a port, "host:7420".
    func connectManual() {
        let text = manualAddress.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        UserDefaults.standard.set(text, forKey: "manualAddress")
        cascade = nil
        connect(address: text, label: text)
    }

    private func connect(address: String, label: String, cascading: Bool = false) {
        let parts = address.split(separator: ":")
        let host = String(parts[0])
        let port = parts.count > 1 ? UInt16(parts[1]) ?? remotePort : remotePort
        connect(to: .hostPort(host: .init(host), port: .init(rawValue: port)!), label: label, address: address, cascading: cascading)
    }

    private func connect(to endpoint: NWEndpoint, label: String, address: String? = nil,
                         cascading: Bool = false, keepRetrying: Bool = false) {
        connection?.cancel()
        autoConnect = true
        if !keepRetrying {  // another Mac or a new attempt: retries start from zero
            droppedRetries = 0
            wasConnectedToTarget = false
        }
        target = (endpoint, label, address)
        hostError = nil
        status = .connecting(label)
        let c = NWConnection(to: endpoint, using: Wire.parameters)
        connection = c
        if cascading {
            attempt += 1
            let mine = attempt
            let timeout = address.map(Self.isLocal) == false ? remoteTimeout : attemptTimeout
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                // Still no answer: next one.
                if mine == self.attempt, c === self.connection, !self.isConnected { _ = self.cascadeFailed() }
            }
        }
        c.stateUpdateHandler = { [weak self, weak c] state in
            DispatchQueue.main.async {
                guard let self, let c, c === self.connection else { return }
                switch state {
                case .ready:
                    self.sendNow(.hello(token: self.token, name: UIDevice.current.name))
                case .waiting(let error):
                    if self.cascade != nil { return }  // the attempt's timeout decides
                    if self.retryIfDropped() { return }
                    // NWConnection keeps retrying on its own: give it some time before showing the error.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                        guard c === self.connection, case .connecting = self.status else { return }
                        self.status = .failed("Couldn't connect to \(label): \(error.localizedDescription)")
                    }
                case .failed(let error):
                    self.connection = nil
                    if self.cascadeFailed() || self.retryIfDropped() { return }
                    self.status = .failed("Connection lost: \(error.localizedDescription)")
                case .cancelled:
                    self.connection = nil
                    if self.retryIfDropped() { return }
                    if case .connected = self.status { self.status = .idle }
                    if case .pairing = self.status { self.status = .idle }
                default: break
                }
            }
        }
        Wire.receive(on: c, handler: { [weak self] type, data in
            self?.receive(type, data)
        }, closed: { c.cancel() })
        c.start(queue: queue)
    }

    func disconnect() {
        autoConnect = false
        cascade = nil
        target = nil
        connection?.cancel()
        connection = nil
        status = .idle
    }

    /// When returning to the foreground, iOS may have cut the connection.
    func resume() {
        startBrowsing()
        if cascade != nil { return }  // the launch cascade carries on by itself
        if let target, connection == nil || !isConnected {
            connect(to: target.endpoint, label: target.label, address: target.address)
        } else if isConnected {
            send(.requestKeyFrame)
        }
    }

    /// The watch needs a connection: opens one if none is in progress (without cutting one that's opening).
    func wake() {
        switch status {
        case .connected, .connecting, .pairing: return
        case .idle, .failed:
            if target != nil { resume() } else if autoConnect { startCascade() }
        }
    }

    /// Home network (the usual private ranges); anything else (VPN, internet) takes longer to answer.
    private static func isLocal(_ address: String) -> Bool {
        let p = address.split(separator: ":")[0].split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return address.hasSuffix(".local") }
        return p[0] == 192 && p[1] == 168 || p[0] == 172 && (16...31).contains(p[1])
    }

    func sendPairingCode(_ code: String) { sendNow(.pairingCode(code)) }

    func send(_ command: RemoteCommand) {
        guard isConnected else { return }
        sendNow(command)
    }

    private func sendNow(_ command: RemoteCommand) {
        guard let c = connection, let data = Wire.json(.command, command) else { return }
        c.send(content: data, completion: .idempotent)
    }

    // MARK: Receiving (network queue)

    private func receive(_ type: WireType, _ data: Data) {
        switch type {
        case .audio: audio.play(data)
        case .videoFormat: onVideoFormat?(Wire.unpackParameterSets(data))
        case .videoFrame:
            guard let first = data.first else { return }
            onVideoFrame?(data.dropFirst(), first == 1)
        case .host:
            guard let message = try? JSONDecoder().decode(HostMessage.self, from: data) else { return }
            if case .cursor(let x, let y) = message {
                onCursor?(CGPoint(x: x, y: y))
                return
            }
            if case .cursorImage(let png, let hx, let hy, let w, let h) = message {
                if let image = UIImage(data: png)?.cgImage {
                    onCursorImage?(image, CGPoint(x: hx, y: hy), CGSize(width: w, height: h))
                }
                return
            }
            DispatchQueue.main.async { self.handle(message) }
        case .terminal:
            guard let event = try? JSONDecoder().decode(TerminalEvent.self, from: data) else { return }
            DispatchQueue.main.async { self.terminals.handle(event) }
        case .command: break
        }
    }

    private func handle(_ message: HostMessage) {
        switch message {
        case .welcome(let name):
            status = .connected(name)
            extending = false  // the Mac removes the extra display on disconnect
            send(.setAudio(audioOn))
            send(.setVideo(wantsVideo))
            showingPicker = false
            cascade = nil
            wasConnectedToTarget = true
            droppedRetries = 0
            terminals.reconnected()  // the terminal connection is new: request them again
            // Remember it for the cascade the next time the app opens.
            if case .service(let service, _, _, _) = target?.endpoint {
                remember(RecentMac(name: service, address: nil))
            } else if let address = target?.address,
                      let known = recents.first(where: { $0.remote?.contains(address) == true }) {
                remember(RecentMac(name: known.name, address: known.address))  // over the VPN: at home it's still the network one
            } else if let address = target?.address {
                remember(RecentMac(name: name, address: address))
            }
        case .goodbye:
            autoConnect = false
            target = nil
            connection?.cancel()
            connection = nil
            status = .failed("The Mac closed the connection.")
        case .remoteAddresses(let list):
            guard let name = macName, let i = recents.firstIndex(where: { $0.name == name }) else { return }
            recents[i].remote = list
            if let d = try? JSONEncoder().encode(recents) { UserDefaults.standard.set(d, forKey: "recentMacs") }
        case .pairingRequired(let wrong):
            cascade = nil  // a Mac already answered: don't skip to the next while the code is being typed
            attempt += 1
            status = .pairing(target?.label ?? "Mac", wrongCode: wrong)
        case .denied:
            if cascadeFailed() { return }
            autoConnect = false
            target = nil
            status = .failed("The Mac declined the connection.")
        case .displays(let list, let current):
            displays = list
            currentDisplay = current
            hostError = nil  // capture started fine: any earlier error no longer applies
        case .error(let text): hostError = text
        case .extendStopped: extending = false  // stays on the screen, now showing the main display
        case .storeEdition: isStoreMac = true
        case .cursor, .cursorImage: break
        }
    }
}
