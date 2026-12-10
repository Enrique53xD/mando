import WatchConnectivity

/// Forwards the Apple Watch's commands to the Mac (the watch has no Multipeer).
final class WatchRelay: NSObject, WCSessionDelegate {
    private weak var link: PhoneLink?

    init(link: PhoneLink) {
        self.link = link
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async { self.deliver(message, tries: 16, reply: replyHandler) }
    }

    /// Pending input the watch flushes right before a click arrives without a reply handler.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        DispatchQueue.main.async {
            self.link?.wake()
            self.forward(message)
        }
    }

    /// If the iPhone isn't connected (app suspended), connects and waits up to 4 s before delivering
    /// the command. Replies with the Mac's name, or empty if there was no connection.
    private func deliver(_ message: [String: Any], tries: Int, reply: @escaping ([String: Any]) -> Void) {
        guard let link else { return reply([:]) }
        if let mac = link.macName {
            forward(message)
            return reply(["mac": mac])
        }
        guard tries > 0 else { return reply([:]) }
        link.wake()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.deliver(message, tries: tries - 1, reply: reply) }
    }

    /// The watch's greeting carries no command: it only serves to connect.
    private func forward(_ message: [String: Any]) {
        if let command = (message["cmd"] as? Data).flatMap({ try? JSONDecoder().decode(RemoteCommand.self, from: $0) }) {
            // "times": several volume steps bundled in one message.
            for _ in 0..<max(1, min(message["times"] as? Int ?? 1, 16)) { link?.send(command) }
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {}

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
