import WatchConnectivity
import WatchKit

/// Sends commands to the iPhone, which forwards them to the Mac.
final class WatchLink: NSObject, ObservableObject, WCSessionDelegate {
    @Published var status = ""
    /// The Mac the iPhone is connected to ("" = not known yet).
    @Published var mac = ""

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ key: MediaKey) { send(.key(key)) }

    // MARK: Continuous input (mouse, scroll, volume crown)
    //
    // At most 2 messages in flight; whatever arrives meanwhile is added to the next one.
    // Sending one per event queued up on Bluetooth and everything lagged further and further behind.

    private var pendingMove = CGSize.zero
    private var pendingScroll = 0.0
    /// Fine volume steps; negative = down. Fractional because the crown reports fractions.
    private var pendingVolume = 0.0
    private var inFlight = 0

    func move(dx: Double, dy: Double) {
        pendingMove.width += dx
        pendingMove.height += dy
        pump()
    }

    func scroll(dy: Double) {
        pendingScroll += dy
        pump()
    }

    func volume(steps: Double) {
        pendingVolume += steps
        pump()
    }

    private func pump() {
        guard WCSession.default.isReachable else {
            // Dropped: when it comes back, everything accumulated must not fire at once.
            if takePending() != nil { status = "No iPhone" }
            pendingMove = .zero; pendingScroll = 0; pendingVolume = 0
            return
        }
        guard inFlight < 2, let message = takePending() else { return }
        inFlight += 1
        let done = {
            DispatchQueue.main.async {
                self.inFlight -= 1
                self.pump()
            }
        }
        WCSession.default.sendMessage(message, replyHandler: { _ in done() }, errorHandler: { _ in done() })
    }

    private func takePending() -> [String: Any]? {
        let command: RemoteCommand
        var times = 1
        if pendingMove != .zero {
            command = .move(dx: pendingMove.width, dy: pendingMove.height)
            pendingMove = .zero
        } else if pendingScroll != 0 {
            command = .scroll(dx: 0, dy: pendingScroll)
            pendingScroll = 0
        } else if abs(pendingVolume) >= 1 {
            command = .key(pendingVolume > 0 ? .volumeUpFine : .volumeDownFine)
            times = Int(abs(pendingVolume))
            pendingVolume -= pendingVolume.rounded(.towardZero)  // the fraction is kept for the next turn
        } else {
            return nil
        }
        guard let data = try? JSONEncoder().encode(command) else { return nil }
        return ["cmd": data, "times": times]
    }

    // MARK: Single taps

    func send(_ command: RemoteCommand) {
        let s = WCSession.default
        guard s.isReachable, let data = try? JSONEncoder().encode(command) else {
            status = "No iPhone"
            return
        }
        WKInterfaceDevice.current().play(.click)
        // Pending input goes first, so the click lands where the cursor ended up.
        while let pending = takePending() { s.sendMessage(pending, replyHandler: nil, errorHandler: nil) }
        request(["cmd": data])
    }

    /// On launch: have the iPhone connect right away, without waiting for the first tap.
    func connect() {
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        if mac.isEmpty { status = "Connecting…" }
        request([:])
    }

    private func request(_ message: [String: Any]) {
        WCSession.default.sendMessage(message, replyHandler: { reply in
            DispatchQueue.main.async {
                self.mac = reply["mac"] as? String ?? ""
                self.status = self.mac.isEmpty ? "No Mac" : ""
            }
        }, errorHandler: { _ in
            DispatchQueue.main.async { self.status = "No iPhone" }
        })
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.connect() }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.connect() }
    }
}
