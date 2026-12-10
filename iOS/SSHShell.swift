import Citadel
import Foundation
import NIOCore
import NIOSSH

/// An interactive shell over SSH, for Macs that can't provide terminals themselves.
enum SSHShell {
    enum Input {
        case data(Data)
        case resize(cols: Int, rows: Int)
    }

    enum Failure: Error {
        case wrongPassword
        case hostKeyChanged
    }

    /// screen matches names by prefix, so the closing "_" keeps terminal 1 apart from terminal 10.
    static func sessionName(_ number: Int) -> String { "mando-\(number)_" }

    /// Attaches to a terminal's screen session, creating it the first time, so it survives disconnects.
    /// macOS ships an old screen: it needs its own config for TERM, login shells and native scrolling.
    static func persistentSession(_ number: Int) -> String {
        #"""
        exec /bin/sh -c 'f="$HOME/.mando_screenrc"; printf "%s\n" "startup_message off" "term screen-256color" "termcapinfo xterm* ti@:te@" "defscrollback 5000" "shell -\$SHELL" >"$f"; [ -f "$HOME/.screenrc" ] && echo "source \$HOME/.screenrc" >>"$f"; export LANG="${LANG:-en_US.UTF-8}"; exec /usr/bin/screen -c "$f" -U -S "$0" -xRR' \#(sessionName(number))
        """#
    }

    /// Kills the session's process: this old screen ignores `-X quit` after a dropped connection.
    static func closeSession(_ number: Int) -> String {
        #"exec /bin/sh -c 'for s in $(/usr/bin/screen -ls | grep -o "[0-9]*\.$0"); do kill ${s%%.*}; done' \#(sessionName(number))"#
    }

    /// Runs until the shell ends, the connection drops or the task is cancelled.
    /// `pinned` is the trusted host key fingerprint; nil trusts whatever answers first.
    /// `opened` gets the fingerprint once the password was accepted.
    static func run(host: String, port: Int = 22, user: String, password: String, pinned: String?,
                    cols: Int, rows: Int, command: String, input: AsyncStream<Input>,
                    opened: @escaping (String) async -> Void,
                    output: @escaping (Data) async -> Void) async throws {
        let hostKey = PinnedHostKey(pinned: pinned)
        var settings = SSHClientSettings(host: host, port: port,
                                         authenticationMethod: { .passwordBased(username: user, password: password) },
                                         hostKeyValidator: .custom(hostKey))
        settings.connectTimeout = .seconds(10)

        let client: SSHClient
        do {
            client = try await SSHClient.connect(to: settings)
        } catch {
            if hostKey.refused { throw Failure.hostKeyChanged }
            if case SSHClientError.allAuthenticationOptionsFailed = error { throw Failure.wrongPassword }
            throw error
        }

        let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true, term: "xterm-256color",
            terminalCharacterWidth: cols, terminalRowHeight: rows,
            terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: .init([:]))
        var ended = false
        do {
            try await client.withPTY(pty) { inbound, outbound in
                await opened(hostKey.seen)
                try await outbound.write(ByteBuffer(string: command + "\n"))
                // One writer, so keystrokes arrive in order.
                let writer = Task {
                    for await item in input {
                        switch item {
                        case .data(let data): try await outbound.write(ByteBuffer(bytes: data))
                        case .resize(let c, let r): try await outbound.changeSize(cols: c, rows: r, pixelWidth: 0, pixelHeight: 0)
                        }
                    }
                }
                defer { writer.cancel() }
                for try await chunk in inbound {
                    switch chunk {
                    case .stdout(let b), .stderr(let b): await output(Data(b.readableBytesView))
                    }
                }
                ended = true
            }
        } catch {
            // After a normal end, withPTY fails closing the channel the Mac already closed.
            if !ended {
                try? await client.close()
                throw error
            }
        }
        try? await client.close()
    }
}

private final class PinnedHostKey: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let pinned: String?
    // Written on the network thread before the connection resolves, read after it.
    private(set) var seen = ""
    private(set) var refused = false

    init(pinned: String?) { self.pinned = pinned }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        seen = HostKeyTrust.fingerprint(String(openSSHPublicKey: hostKey))
        if HostKeyTrust.accepts(seen, stored: pinned) {
            validationCompletePromise.succeed(())
        } else {
            refused = true
            validationCompletePromise.fail(SSHShell.Failure.hostKeyChanged)
        }
    }
}
