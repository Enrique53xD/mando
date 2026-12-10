import AppKit
import IOKit.pwr_mgt
import Network
import IOKit.ps

/// A phone connected over TCP.
final class Client {
    let connection: NWConnection
    var name = ""
    var authorized = false
    var token = ""
    /// Code the Mac is showing while this phone pairs.
    var pairingCode: String?
    var pairingTries = 0
    var audioOn = true
    var videoOn = true
    // Congestion control (network queue only): if sending falls behind, frames are dropped
    // until the next keyframe, so the picture never lags by seconds.
    var inFlight = 0
    var waitingKey = false
    var keyRequested = false
#if !APPSTORE
    /// Connection to the terminal process, opened the first time the phone uses terminals.
    var terminals: TerminalLink?
#endif

    init(_ connection: NWConnection) { self.connection = connection }
}

/// Advertises the Mac over Bonjour on a fixed port, asks to pair the first time a phone
/// connects, sends it the screen video and runs the mouse and keyboard input it receives.
final class RemoteHost: NSObject, ObservableObject {
    @Published private(set) var phones: [String] = []
    @Published private(set) var lastError: String?
    /// Permissions, checked every couple of seconds so the menu updates itself once they're granted.
    @Published private(set) var accessibilityOK = Injector.hasAccess
    @Published private(set) var screenOK = CGPreflightScreenCaptureAccess()
    @Published private(set) var addresses = RemoteHost.addresses()
    private var refreshTimer: Timer?
    /// The Mac doesn't sleep while a phone is connected.
    private var sleepAssertion: IOPMAssertionID = 0
    /// "No sleep" mode: the Mac stays awake even with no phone (the display can still turn off and lock).
    private var noSleepAssertion: IOPMAssertionID = 0
    @Published var noSleep = UserDefaults.standard.bool(forKey: "noSleep") {
        didSet {
            UserDefaults.standard.set(noSleep, forKey: "noSleep")
            applyNoSleep()
        }
    }
    /// When on (the default), "no sleep" mode only applies while the Mac is plugged in.
    @Published var noSleepOnlyOnAC = UserDefaults.standard.object(forKey: "noSleepOnlyOnAC") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(noSleepOnlyOnAC, forKey: "noSleepOnlyOnAC")
            applyNoSleep()
        }
    }
    @Published private(set) var onAC = RemoteHost.isOnAC()

    private static func isOnAC() -> Bool {
        // A desktop Mac has no battery and also reports "AC Power".
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return true }
        return (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) != kIOPSBatteryPowerValue
    }

    private func applyNoSleep() {
        let active = noSleep && (!noSleepOnlyOnAC || onAC)
        if active, noSleepAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Mando: keep awake" as CFString, &noSleepAssertion)
        } else if !active, noSleepAssertion != 0 {
            IOPMAssertionRelease(noSleepAssertion)
            noSleepAssertion = 0
        }
    }

    let macName = Host.current().localizedName ?? "Mac"

    private let trustedKey = "trusted"
    private let netQueue = DispatchQueue(label: "macremote.net", qos: .userInteractive)
    private let streamer = ScreenStreamer()
    private var listener: NWListener?
    // netQueue only.
    private var clients: [ObjectIdentifier: Client] = [:]
    private var active: Client?
    private var denied = Set<String>()  // rejected during this run: don't ask again
    /// Chains capture starts and stops so they don't overlap.
    private var streamTask: Task<Void, Never>?
#if !APPSTORE
    /// Extra display created for the active phone (main only). Removed when it disconnects.
    private var virtualDisplay: CGVirtualDisplay?
#endif

    private let maxInFlight = 1_500_000
    private let resumeBelow = 256_000

    override init() {
        super.init()
        Injector.requestAccess()
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        CursorShapes.prepare()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let a = Injector.hasAccess, s = CGPreflightScreenCaptureAccess(), ips = RemoteHost.addresses()
            if a != self.accessibilityOK { self.accessibilityOK = a }
            if s != self.screenOK { self.screenOK = s }
            if ips != self.addresses {
                self.addresses = ips
                self.netQueue.async { if let c = self.active { self.sendRemoteAddresses(to: c) } }
            }
            let ac = RemoteHost.isOnAC()
            if ac != self.onAC { self.onAC = ac; self.applyNoSleep() }
        }
        streamer.onFormat = { [weak self] d in
            self?.netQueue.async { self?.sendVideo(Wire.frame(.videoFormat, d), isKey: true, isFormat: true) }
        }
        streamer.onFrame = { [weak self] d, key in
            var payload = Data([key ? 1 : 0])
            payload.append(d)
            self?.netQueue.async { self?.sendVideo(Wire.frame(.videoFrame, payload), isKey: key, isFormat: false) }
        }
        streamer.onAudio = { [weak self] d in
            self?.netQueue.async {
                guard let self, let c = self.active, c.audioOn, !c.waitingKey, c.inFlight < self.maxInFlight else { return }
                self.send(Wire.frame(.audio, d), to: c)
            }
        }
        streamer.onError = { [weak self] msg in
            DispatchQueue.main.async { self?.lastError = msg }
            self?.netQueue.async { self?.sendHost(.error(msg)) }
        }
        startListener()
        applyNoSleep()
#if !APPSTORE
        // If the extra display is disconnected or mirrored from the Mac, the phone goes back to the normal one.
        CGDisplayRegisterReconfigurationCallback({ id, flags, info in
            guard let info, !flags.contains(.beginConfigurationFlag),
                  !flags.intersection([.removeFlag, .disabledFlag, .mirrorFlag]).isEmpty else { return }
            let host = Unmanaged<RemoteHost>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { if host.virtualDisplay?.displayID == id { host.endExtending() } }
        }, Unmanaged.passUnretained(self).toOpaque())
#endif
    }

#if !APPSTORE

    /// Removes the extra display (main only) and returns to the main one. Capture switches first, then
    /// the display is removed: removing it mid-capture makes ScreenCaptureKit stop with an error.
    private func endExtending() {
        guard let old = virtualDisplay else { return }
        virtualDisplay = nil
        netQueue.async {
            self.restartStream(CGMainDisplayID())
            self.afterStream { _ = old }
            self.sendHost(.extendStopped)
        }
    }
#endif

    /// Disconnects the connected phone (it can reconnect).
    func disconnectPhone() {
        netQueue.async {
            guard let c = self.active else { return }
            self.sendHost(.goodbye, to: c)  // so the phone doesn't reconnect on its own
            self.netQueue.asyncAfter(deadline: .now() + 0.3) { c.connection.cancel() }
        }
    }

    func forgetDevices() {
        UserDefaults.standard.removeObject(forKey: trustedKey)
        netQueue.async {
            self.denied = []
            self.clients.values.forEach { $0.connection.cancel() }
        }
    }

    // MARK: Network

    private func startListener() {
        do {
            let l = try NWListener(using: Wire.parameters, on: NWEndpoint.Port(rawValue: remotePort)!)
            l.service = NWListener.Service(name: macName, type: "_\(remoteServiceType)._tcp")
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] state in
                guard case .failed(let error) = state else { return }
                DispatchQueue.main.async { self?.lastError = "Network: \(error.localizedDescription)" }
                l.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.startListener() }
            }
            l.start(queue: netQueue)
            listener = l
        } catch {
            lastError = "Couldn't open port \(remotePort): \(error.localizedDescription)"
        }
    }

    private func accept(_ c: NWConnection) {
        let client = Client(c)
        let key = ObjectIdentifier(client)
        clients[key] = client
        c.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.remove(key)
            default: break
            }
        }
        Wire.receive(on: c, handler: { [weak self, weak client] type, data in
            guard let self, let client, type == .command,
                  let command = try? JSONDecoder().decode(RemoteCommand.self, from: data) else { return }
            self.handle(command, from: client)
        }, closed: { c.cancel() })
        c.start(queue: netQueue)
    }

    private func remove(_ key: ObjectIdentifier) {
        guard let client = clients.removeValue(forKey: key) else { return }
#if !APPSTORE
        client.terminals?.close()  // terminals stay alive in their own process
#endif
        if let code = client.pairingCode { DispatchQueue.main.async { PairingPanel.close(code: code) } }  // left in the middle of pairing
        if active === client {
            active = nil
            restartStream(nil)
            DispatchQueue.main.async { Injector.releaseGameKeys(); Injector.releaseModifiers() }
#if !APPSTORE
            afterStream { self.virtualDisplay = nil }
#endif
        }
        publishPhones()
    }

    private func publishPhones() {
        let names = active.map { [$0.name] } ?? []
        DispatchQueue.main.async {
            self.phones = names
            self.keepAwake(!names.isEmpty)
        }
    }

    /// With a phone connected: wake the display and keep the Mac from sleeping.
    private func keepAwake(_ on: Bool) {
        if on, sleepAssertion == 0 {
            var wake: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Mando connected" as CFString, kIOPMUserActiveLocal, &wake)
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Mando connected" as CFString, &sleepAssertion)
        } else if !on, sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
    }

    private func send(_ data: Data, to client: Client) {
        let n = data.count
        client.inFlight += n
        client.connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.netQueue.async {
                client.inFlight -= n
                if client.waitingKey, !client.keyRequested, client.inFlight < self?.resumeBelow ?? 0 {
                    client.keyRequested = true
                    self?.streamer.requestKeyFrame()
                }
            }
        })
    }

    private func sendHost(_ message: HostMessage, to client: Client? = nil) {
        guard let c = client ?? active, let data = Wire.json(.host, message) else { return }
        send(data, to: c)
    }

    private func sendVideo(_ data: Data, isKey: Bool, isFormat: Bool) {
        guard let c = active else { return }
        if isFormat { return send(data, to: c) }
        if c.waitingKey && !isKey { return }
        if !isKey && c.inFlight > maxInFlight {
            c.waitingKey = true
            c.keyRequested = false
            return
        }
        if isKey {
            c.waitingKey = false
            c.keyRequested = false
        }
        send(data, to: c)
    }

    // MARK: Commands

    private func handle(_ command: RemoteCommand, from client: Client) {
        if case .hello(let token, let name) = command { return authorize(client, token: token, name: name) }
        if case .pairingCode(let code) = command { return checkPairing(client, code: code) }
        guard client.authorized, client === active else { return }
        switch command {
        case .selectDisplay(let id): if client.videoOn { restartStream(id, recenter: true) }
        case .setAudio(let on): client.audioOn = on
        case .setVideo(let on):
            guard on != client.videoOn else { return }
            client.videoOn = on
            restartStream(on ? streamer.displayID : nil, recenter: on)  // no video means nothing gets captured either
        case .requestKeyFrame: streamer.requestKeyFrame()
#if !APPSTORE  // in that build these fall to `default`, where Injector ignores them
        case .extendDisplay(let w, let h):
            guard (320...4096).contains(w), (320...4096).contains(h) else { return }
            DispatchQueue.main.async {
                guard let v = VirtualDisplay.make(name: client.name, width: w, height: h) else {
                    return self.netQueue.async { self.sendHost(.error("macOS didn't allow creating the extra display.")) }
                }
                let old = self.virtualDisplay  // if one already existed (another size), it's removed once no longer captured
                self.virtualDisplay = v
                // ponytail: fixed wait for ScreenCaptureKit to see the new display; if the main one sometimes shows, switch to retries.
                self.netQueue.asyncAfter(deadline: .now() + 1) {
                    self.restartStream(v.displayID, recenter: true)
                    self.afterStream { _ = old }
                }
            }
        case .stopExtending:
            DispatchQueue.main.async { self.endExtending() }
        case .terminal(let request):
            if client.terminals == nil {
                let link = TerminalLink()
                link.onEvent = { [weak self, weak client] data in
                    self?.netQueue.async {
                        guard let self, let client, client === self.active else { return }
                        self.send(Wire.frame(.terminal, data), to: client)
                    }
                }
                client.terminals = link
            }
            client.terminals?.send(request)
#endif
        case .pointer(let x, let y):
            let display = streamer.displayID
            DispatchQueue.main.async { Injector.pointer(x: x, y: y, display: display) }
        default:
            DispatchQueue.main.async { Injector.run(command) }
        }
    }

    /// A known phone gets in directly; a new one has to type the code the Mac shows.
    private func authorize(_ client: Client, token: String, name: String) {
        guard !token.isEmpty, !denied.contains(token) else { return reject(client) }
        client.token = token
        client.name = name
        if (UserDefaults.standard.stringArray(forKey: trustedKey) ?? []).contains(token) {
            return activate(client, name: name)
        }
        let code = String(format: "%06d", Int.random(in: 0..<1_000_000))
        client.pairingCode = code
        client.pairingTries = 0
        sendHost(.pairingRequired(wrongCode: false), to: client)
        DispatchQueue.main.async {
            PairingPanel.show(phone: name, code: code) { [weak self, weak client] in
                self?.netQueue.async {
                    guard let self, let client else { return }
                    client.pairingCode = nil
                    self.denied.insert(token)
                    self.reject(client)
                }
            }
        }
    }

    /// Five tries per code; after that it disconnects and you start over (with a new code).
    private func checkPairing(_ client: Client, code: String) {
        guard let expected = client.pairingCode else { return }
        guard code == expected else {
            client.pairingTries += 1
            if client.pairingTries < 5 { return sendHost(.pairingRequired(wrongCode: true), to: client) }
            client.pairingCode = nil
            DispatchQueue.main.async { PairingPanel.close(code: expected) }
            return reject(client)
        }
        client.pairingCode = nil
        DispatchQueue.main.async { PairingPanel.close(code: expected) }
        var trusted = Set(UserDefaults.standard.stringArray(forKey: trustedKey) ?? [])
        trusted.insert(client.token)
        UserDefaults.standard.set(Array(trusted), forKey: trustedKey)
        activate(client, name: client.name)
    }

    private func reject(_ client: Client) {
        sendHost(.denied, to: client)
        netQueue.asyncAfter(deadline: .now() + 0.5) { client.connection.cancel() }
    }

    private func activate(_ client: Client, name: String) {
        guard clients[ObjectIdentifier(client)] != nil else { return }  // disconnected while we were asking
        if let old = active, old !== client { old.connection.cancel() }
        client.authorized = true
        client.name = name
        active = client
        DispatchQueue.main.async { Injector.releaseGameKeys(); Injector.releaseModifiers() }  // in case something was left stuck from before
        publishPhones()
        sendHost(.welcome(macName: macName), to: client)
#if APPSTORE
        sendHost(.storeEdition, to: client)
#endif
        sendRemoteAddresses(to: client)
        restartStream(streamer.displayID)
        lastCursor = nil
        lastKind = nil  // resend the shape to the new phone
        startCursorTimer()
    }

    // MARK: Cursor
    //
    // The video has no cursor: the phone draws its own instantly, and from here we send it
    // the real position (in case it moves from the Mac) and the shape (arrow, text, hand...).

    private var cursorTimer: DispatchSourceTimer?
    private var lastCursor: CGPoint?  // netQueue
    private var cursorTicks = 0       // netQueue
    private var lastKind: CursorKind? // netQueue
    private var shapeBusy = false     // netQueue
    private let cursorQueue = DispatchQueue(label: "macremote.cursor", qos: .userInitiated)

    private func startCursorTimer() {
        guard cursorTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: netQueue)
        t.schedule(deadline: .now(), repeating: .milliseconds(16))
        t.setEventHandler { [weak self] in self?.cursorTick() }
        t.resume()
        cursorTimer = t
    }

    private func cursorTick() {
        guard active != nil else { return }
        if let p = Injector.normalizedCursor(display: streamer.displayID),
           lastCursor.map({ abs($0.x - p.x) + abs($0.y - p.y) > 0.0001 }) ?? true {
            lastCursor = p
            sendHost(.cursor(x: p.x, y: p.y))
        }
        cursorTicks += 1
        guard cursorTicks % 5 == 0, !shapeBusy else { return }  // shape: ~12 times per second
        shapeBusy = true
        cursorQueue.async {
            // Accessibility tells what's under the cursor (link, text, edge...); off netQueue
            // because a slow app can take up to the timeout.
            let kind = CGEvent(source: nil).map { CursorShapes.kind(at: $0.location) } ?? .arrow
            self.netQueue.async {
                self.shapeBusy = false
                guard kind != self.lastKind, let img = CursorShapes.image(kind) else { return }
                self.lastKind = kind
                self.sendHost(.cursorImage(png: img.png, hotX: img.hotSpot.x, hotY: img.hotSpot.y,
                                           width: img.size.width, height: img.size.height))
            }
        }
    }

    /// Starts capturing `display` (or stops with nil) and sends the phone the list of displays.
    /// `recenter`: only when the phone is going to show the screen; with the watch or remote control the cursor is left alone.
    private func restartStream(_ display: CGDirectDisplayID?, recenter: Bool = false) {
        let previous = streamTask
        streamTask = Task {
            await previous?.value
            guard let display else { return await streamer.stop() }
            await streamer.start(display: display)
            let list = await ScreenStreamer.displays()
            let current = streamer.displayID
            // If the mouse is on another monitor, bring it to the center of the one being viewed.
            await MainActor.run {
                if recenter, let p = Injector.normalizedCursor(display: current), !(0...1).contains(p.x) || !(0...1).contains(p.y) {
                    Injector.pointer(x: 0.5, y: 0.5, display: current)
                }
            }
            netQueue.async { self.sendHost(.displays(list, current: current)) }
        }
    }

    /// Runs `work` on main once the in-progress capture start or stop finishes.
    private func afterStream(_ work: @escaping () -> Void) {
        let t = streamTask
        Task { await t?.value; await MainActor.run(body: work) }
    }

    // MARK: Addresses for connecting by IP

    private func sendRemoteAddresses(to client: Client) {
        sendHost(.remoteAddresses(RemoteHost.addresses().filter(\.isVPN).map(\.ip)), to: client)
    }

    static func addresses() -> [NetAddress] {
        var result: [NetAddress] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  ifa.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host)
            if !ip.hasPrefix("169.254") { result.append(NetAddress(ip: ip, interface: String(cString: ifa.ifa_name))) }
        }
        return result
    }
}

/// One of the Mac's IPv4 addresses and the network it belongs to, based on its interface.
struct NetAddress: Hashable {
    let ip: String
    let interface: String

    /// Tunnel interfaces: utun (Tailscale, WireGuard, system VPNs), ZeroTier (feth/zt), ipsec, ppp.
    var isVPN: Bool {
        ["utun", "feth", "zt", "ipsec", "ppp", "tun", "tap", "wg"].contains { interface.hasPrefix($0) }
    }

    var network: String {
        if isVPN {
            // Tailscale hands out addresses in the 100.64.0.0/10 range.
            let parts = ip.split(separator: ".").compactMap { Int($0) }
            if parts.count == 4, parts[0] == 100, (64...127).contains(parts[1]) { return "Tailscale" }
            if interface.hasPrefix("feth") || interface.hasPrefix("zt") { return "ZeroTier" }
            return "VPN"
        }
        // 172.20.10.x: the iPhone's Personal Hotspot network (over USB cable, the lowest latency)
        if ip.hasPrefix("172.20.10.") { return "iPhone Hotspot" }
        return "Local Network"
    }
}
