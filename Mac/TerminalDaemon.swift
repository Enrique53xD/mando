#if !APPSTORE  // the sandbox can't host the user's shells; the phone uses SSH instead
import Foundation
import Darwin

// Terminals that survive everything: they live in a separate process (the same executable with
// --terminal-daemon), in its own session, which keeps running even if the iPhone app or the
// Mac app quits. The Mac app connects to it over a local socket (this user only) and passes
// the phone what it asks for. The process exits on its own once no terminals are left.

// MARK: - Local socket

enum TerminalSocket {
    static var path: String {
        if let p = ProcessInfo.processInfo.environment["MACREMOTE_TERMSOCK"] { return p }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacRemote/terminals.sock").path
    }

    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        return addr
    }

    /// Connects to the terminal process; -1 if it isn't running.
    static func connect() -> Int32 {
        guard var addr = address(path) else { return -1 }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { close(fd); return -1 }
        configure(fd)
        return fd
    }

    static func configure(_ fd: Int32) {
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    /// Writes everything (the descriptor may be non-blocking: if it fills up, wait a bit).
    @discardableResult
    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard var p = raw.baseAddress else { return true }
            var left = raw.count
            var waits = 0
            while left > 0 {
                let n = Darwin.write(fd, p, left)
                if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN, waits < 2500 {  // up to ~5 s
                        waits += 1
                        usleep(2000)
                        continue
                    }
                    return false
                }
                p += n
                left -= n
            }
            return true
        }
    }
}

/// Assembles bytes arriving in chunks into complete messages [type][4-byte length][data].
struct FrameReader {
    private var buffer: [UInt8] = []
    private(set) var broken = false

    mutating func feed(_ chunk: ArraySlice<UInt8>) -> [(type: UInt8, body: Data)] {
        buffer.append(contentsOf: chunk)
        var out: [(UInt8, Data)] = []
        var i = 0
        while buffer.count - i >= 5 {
            let len = Int(UInt32(buffer[i + 1]) << 24 | UInt32(buffer[i + 2]) << 16
                          | UInt32(buffer[i + 3]) << 8 | UInt32(buffer[i + 4]))
            guard len < 64 << 20 else { broken = true; break }
            guard buffer.count - i - 5 >= len else { break }
            out.append((buffer[i], Data(buffer[(i + 5)..<(i + 5 + len)])))
            i += 5 + len
        }
        if i > 0 { buffer.removeFirst(i) }
        return out
    }
}

// MARK: - Startup

enum TerminalDaemon {
    static let argument = "--terminal-daemon"

    /// Entry point of the terminal process.
    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGHUP, SIG_IGN)  // quitting the app that launched it must not kill it
        let server = TerminalServer()
        guard server.start() else { exit(1) }
        withExtendedLifetime(server) { dispatchMain() }
    }

    private static var reapers: [DispatchSourceProcess] = []

    /// Launches the terminal process detached from the app (new session, no inherited sockets).
    static func launch() {
        guard let exe = Bundle.main.executablePath else { return }
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attr, &noSignals)

        let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let log = logs.appendingPathComponent("MacRemote-terminals.log").path
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)

        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "MACREMOTE_PORT")
        let cArgs: [UnsafeMutablePointer<CChar>?] = [strdup(exe), strdup(argument), nil]
        let cEnv: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (cArgs + cEnv).forEach { free($0) } }

        var pid: pid_t = 0
        guard posix_spawn(&pid, exe, &actions, &attr, cArgs, cEnv) == 0 else { return }
        // If it exits while the app is still open, don't leave a zombie.
        let reaper = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        reaper.setEventHandler {
            var status: Int32 = 0
            waitpid(pid, &status, WNOHANG)
            reaper.cancel()
        }
        reaper.resume()
        reapers.append(reaper)
    }
}

// MARK: - Server (inside the terminal process)

private func log(_ text: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write("\(stamp) [\(getpid())] \(text)\n".data(using: .utf8)!)
}

/// A terminal: a login shell on its own pseudo-terminal.
private final class Session {
    let id: UInt32
    let pid: pid_t
    let master: Int32
    let created = Date()
    /// Its most recent output, to redraw it when the phone reconnects.
    var history = Data()
    var readSource: DispatchSourceRead?
    var exitSource: DispatchSourceProcess?
    let writeQueue: DispatchQueue

    static let historyLimit = 512 * 1024

    init(id: UInt32, pid: pid_t, master: Int32) {
        self.id = id
        self.pid = pid
        self.master = master
        writeQueue = DispatchQueue(label: "macremote.terminal.\(id).write")
    }

    func remember(_ data: Data) {
        history.append(data)
        guard history.count > Session.historyLimit + 64 * 1024 else { return }
        // Cut at a newline so we don't start in the middle of an escape sequence.
        var cut = history.count - Session.historyLimit
        if let nl = history[(history.startIndex + cut)...].firstIndex(of: 0x0A) { cut = nl + 1 - history.startIndex }
        history = Data(history.dropFirst(cut))
    }

    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        var ws = winsize(ws_row: UInt16(min(rows, 1000)), ws_col: UInt16(min(cols, 1000)), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &ws)
    }

    var info: TerminalInfo {
        TerminalInfo(id: id, title: foregroundName, directory: directory, created: created)
    }

    /// Name of the foreground program (zsh, vim, claude...).
    private var foregroundName: String {
        let group = tcgetpgrp(master)
        var name = [CChar](repeating: 0, count: 256)
        if group > 0, proc_name(group, &name, UInt32(name.count)) > 0 { return String(cString: name) }
        if proc_name(pid, &name, UInt32(name.count)) > 0 { return String(cString: name) }
        return "terminal"
    }

    /// The shell's current directory, with ~ in place of the home folder.
    private var directory: String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

/// A connected Mac app client (one per connected phone).
private final class Peer {
    let fd: Int32
    var reader = FrameReader()
    var source: DispatchSourceRead?
    /// Terminals whose output gets sent to it.
    var attached = Set<UInt32>()
    private let writeQueue = DispatchQueue(label: "macremote.terminal.peer.write")

    init(fd: Int32) { self.fd = fd }

    func send(_ event: TerminalEvent) {
        guard let data = Wire.json(.terminal, event) else { return }
        writeQueue.async { TerminalSocket.writeAll(self.fd, data) }
    }

    func closeAfterWrites() {
        writeQueue.async { close(self.fd) }
    }
}

private final class TerminalServer {
    private let queue = DispatchQueue(label: "macremote.terminals")
    private var listenSource: DispatchSourceRead?
    private var idleTimer: DispatchSourceTimer?
    private var sessions: [UInt32: Session] = [:]
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var nextID: UInt32 = 1
    private let started = Date()

    func start() -> Bool {
        let path = TerminalSocket.path
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        // One is already running: don't clobber it.
        let probe = TerminalSocket.connect()
        if probe >= 0 {
            close(probe)
            log("a terminal process is already running; exiting")
            return false
        }
        unlink(path)
        guard var addr = TerminalSocket.address(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        let oldMask = umask(0o077)  // only this user can open the socket
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(oldMask)
        guard rc == 0, listen(fd, 16) == 0 else {
            log("couldn't open \(path): \(String(cString: strerror(errno)))")
            close(fd)
            return false
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [unowned self] in self.accept(fd) }
        src.resume()
        listenSource = src

        // With no terminals and nobody connected there's no point in running.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 20, repeating: 10)
        timer.setEventHandler { [unowned self] in
            guard self.sessions.isEmpty, self.peers.isEmpty else { return }
            log("no terminals; exiting")
            unlink(path)
            exit(0)
        }
        timer.resume()
        idleTimer = timer
        log("listening on \(path)")
        return true
    }

    // MARK: App connections

    private func accept(_ listenFD: Int32) {
        let fd = Darwin.accept(listenFD, nil, nil)
        guard fd >= 0 else { return }
        // Only processes from this same user.
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { close(fd); return }
        TerminalSocket.configure(fd)
        let peer = Peer(fd: fd)
        let key = ObjectIdentifier(peer)
        peers[key] = peer
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [unowned self] in
            var buf = [UInt8](repeating: 0, count: 64 * 1024)
            let n = read(fd, &buf, buf.count)
            if n < 0, errno == EAGAIN || errno == EINTR { return }
            guard n > 0 else { return self.drop(key) }
            for frame in peer.reader.feed(buf[0..<n]) {
                guard let request = try? JSONDecoder().decode(TerminalRequest.self, from: frame.body) else { continue }
                self.handle(request, from: peer)
            }
            if peer.reader.broken { self.drop(key) }
        }
        src.setCancelHandler { peer.closeAfterWrites() }
        src.resume()
        peer.source = src
    }

    private func drop(_ key: ObjectIdentifier) {
        guard let peer = peers.removeValue(forKey: key) else { return }
        peer.source?.cancel()
    }

    private func handle(_ request: TerminalRequest, from peer: Peer) {
        switch request {
        case .list:
            peer.send(.list(sortedInfo()))
        case .create(let cols, let rows):
            guard let s = spawn(cols: cols, rows: rows) else {
                return peer.send(.error("Couldn't open the terminal: \(String(cString: strerror(errno)))"))
            }
            peer.send(.created(s.info))
        case .attach(let id, let cols, let rows):
            guard let s = sessions[id] else { return peer.send(.exited(id: id)) }
            s.resize(cols: cols, rows: rows)
            peer.attached.insert(id)
            peer.send(.replay(id: id, data: s.history))
        case .detach(let id):
            peer.attached.remove(id)
        case .input(let id, let data):
            guard let s = sessions[id] else { return }
            s.writeQueue.async { TerminalSocket.writeAll(s.master, data) }
        case .resize(let id, let cols, let rows):
            sessions[id]?.resize(cols: cols, rows: rows)
        case .close(let id):
            guard let s = sessions[id] else { return peer.send(.exited(id: id)) }
            // Like closing the window: HUP to the shell and whatever it runs; if ignored, KILL.
            killpg(s.pid, SIGHUP)
            kill(s.pid, SIGHUP)
            queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard self?.sessions[id] != nil else { return }
                killpg(s.pid, SIGKILL)
                kill(s.pid, SIGKILL)
            }
        }
    }

    private func sortedInfo() -> [TerminalInfo] {
        sessions.values.sorted { $0.id < $1.id }.map(\.info)
    }

    // MARK: Terminals

    private func spawn(cols: Int, rows: Int) -> Session? {
        let shell: String = {
            if let pw = getpwuid(getuid()), let s = pw.pointee.pw_shell, access(s, X_OK) == 0 { return String(cString: s) }
            return "/bin/zsh"
        }()
        let home = NSHomeDirectory()

        var env = ProcessInfo.processInfo.environment
        for k in ["MACREMOTE_PORT", "MACREMOTE_TERMSOCK", "XPC_SERVICE_NAME", "__CFBundleIdentifier"] { env.removeValue(forKey: k) }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "MacRemote"
        env["HOME"] = home
        env["SHELL"] = shell
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        if let pw = getpwuid(getuid()), let name = pw.pointee.pw_name {
            env["USER"] = String(cString: name)
            env["LOGNAME"] = String(cString: name)
        }

        // Everything the child uses is prepared before fork: afterward, only safe calls.
        let argv0 = "-" + (shell as NSString).lastPathComponent  // login shell (reads .zprofile)
        let cShell = strdup(shell)
        let cHome = strdup(home)
        let cArgs: [UnsafeMutablePointer<CChar>?] = [strdup(argv0), nil]
        let cEnv: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { ([cShell, cHome] + cArgs + cEnv).forEach { free($0) } }

        var defaultAction = sigaction()
        defaultAction.__sigaction_u.__sa_handler = SIG_DFL
        sigemptyset(&defaultAction.sa_mask)
        defaultAction.sa_flags = 0
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        var ws = winsize(ws_row: UInt16(max(rows, 5)), ws_col: UInt16(max(cols, 20)), ws_xpixel: 0, ws_ypixel: 0)
        var master: Int32 = -1

        let pid = forkpty(&master, nil, nil, &ws)
        if pid < 0 { return nil }
        if pid == 0 {
            // Ignored and blocked signals survive exec: the shell needs them back to normal.
            var number: Int32 = 1
            while number < NSIG {
                if number != SIGKILL && number != SIGSTOP { _ = sigaction(number, &defaultAction, nil) }
                number += 1
            }
            _ = sigprocmask(SIG_SETMASK, &emptyMask, nil)
            _ = chdir(cHome)
            _ = cArgs.withUnsafeBufferPointer { a in
                cEnv.withUnsafeBufferPointer { e in execve(cShell, a.baseAddress, e.baseAddress) }
            }
            _exit(127)
        }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)

        let id = nextID
        nextID += 1
        let s = Session(id: id, pid: pid, master: master)
        sessions[id] = s

        let reader = DispatchSource.makeReadSource(fileDescriptor: master, queue: queue)
        reader.setEventHandler { [unowned self] in
            if !self.drain(s) { reader.cancel() }  // EIO: nobody has the terminal open anymore
        }
        reader.resume()
        s.readSource = reader

        let exitWatch = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        exitWatch.setEventHandler { [unowned self] in self.finish(s) }
        exitWatch.resume()
        s.exitSource = exitWatch
        log("terminal \(id) opened (pid \(pid), \(shell))")
        return s
    }

    /// Reads everything available and distributes it. Returns false if the terminal has closed.
    @discardableResult
    private func drain(_ s: Session) -> Bool {
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(s.master, &buf, buf.count)
            if n > 0 {
                let data = Data(buf[0..<n])
                s.remember(data)
                for peer in peers.values where peer.attached.contains(s.id) {
                    peer.send(.output(id: s.id, data: data))
                }
                if n < buf.count { return true }
                continue
            }
            if n < 0, errno == EAGAIN || errno == EINTR { return true }
            return false
        }
    }

    private func finish(_ s: Session) {
        guard sessions[s.id] === s else { return }
        var status: Int32 = 0
        waitpid(s.pid, &status, WNOHANG)
        drain(s)  // the last thing it wrote before exiting
        sessions[s.id] = nil
        s.readSource?.cancel()
        s.exitSource?.cancel()
        s.writeQueue.async { close(s.master) }
        // Whatever it left running in the background on that terminal ends too.
        killpg(s.pid, SIGHUP)
        for peer in peers.values {
            peer.attached.remove(s.id)
            peer.send(.exited(id: s.id))
        }
        log("terminal \(s.id) closed")
    }
}

// MARK: - Mac app side

/// The Mac app's connection to the terminal process while a phone is using it.
/// Launches the process if it isn't running.
final class TerminalLink {
    /// TerminalEvent as JSON, passed to the phone as is.
    var onEvent: ((Data) -> Void)?

    private let queue = DispatchQueue(label: "macremote.terminal.link")
    private let readQueue = DispatchQueue(label: "macremote.terminal.link.read")
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var closed = false

    func send(_ request: TerminalRequest) {
        guard let data = Wire.json(.command, request) else { return }
        queue.async {
            guard !self.closed else { return }
            if self.fd < 0 { self.connect() }
            guard self.fd >= 0 else { return }
            if !TerminalSocket.writeAll(self.fd, data) { self.disconnected() }
        }
    }

    func close() {
        queue.async {
            self.closed = true
            self.source?.cancel()
            self.source = nil
            self.fd = -1
        }
    }

    private func connect() {
        var fd = TerminalSocket.connect()
        if fd < 0 {
            TerminalDaemon.launch()
            for _ in 0..<60 where fd < 0 {
                usleep(50_000)
                fd = TerminalSocket.connect()
            }
        }
        guard fd >= 0 else {
            return emit(.error("Couldn't start the Mac's terminal service."))
        }
        self.fd = fd
        var reader = FrameReader()
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: readQueue)
        src.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 64 * 1024)
            let n = read(fd, &buf, buf.count)
            if n < 0, errno == EAGAIN || errno == EINTR { return }
            guard n > 0 else {
                src.cancel()
                self?.queue.async { self?.disconnected() }
                return
            }
            for frame in reader.feed(buf[0..<n]) where frame.type == WireType.terminal.rawValue {
                self?.onEvent?(frame.body)
            }
        }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        source = src
    }

    /// The terminal process went away (killed by hand or crashed).
    private func disconnected() {
        guard fd >= 0 else { return }
        source?.cancel()
        source = nil
        fd = -1
        if !closed { emit(.list([])) }
    }

    private func emit(_ event: TerminalEvent) {
        if let data = try? JSONEncoder().encode(event) { onEvent?(data) }
    }
}
#endif
