import Foundation
import Network

/// Type of each message on the TCP connection. Format: [type 1 byte][length 4 bytes big endian][data].
enum WireType: UInt8 {
    case command = 0      // RemoteCommand as JSON
    case host = 1         // HostMessage as JSON
    case videoFormat = 2  // H.264 parameters (SPS, PPS)
    case videoFrame = 3   // [1 byte: is keyframe][NALUs in AVCC format]
    case audio = 4        // PCM 48 kHz, stereo, interleaved Int16 (little endian)
    case terminal = 5     // TerminalEvent as JSON (Mac -> phone, and terminal process -> Mac app)
}

/// Fixed format of the audio sent over the network.
enum WireAudio {
    static let sampleRate = 48_000.0
    static let channels = 2
}

enum Wire {
    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true  // the mouse doesn't wait for packets to be batched
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let p = NWParameters(tls: nil, tcp: tcp)
        p.includePeerToPeer = true
        return p
    }

    static func frame(_ type: WireType, _ payload: Data) -> Data {
        var d = Data(capacity: payload.count + 5)
        d.append(type.rawValue)
        d.append(contentsOf: withUnsafeBytes(of: UInt32(payload.count).bigEndian, Array.init))
        d.append(payload)
        return d
    }

    static func json<T: Encodable>(_ type: WireType, _ value: T) -> Data? {
        (try? JSONEncoder().encode(value)).map { frame(type, $0) }
    }

    /// Reads messages in a loop until the connection closes. Unknown types are ignored.
    static func receive(on c: NWConnection, handler: @escaping (WireType, Data) -> Void, closed: @escaping () -> Void) {
        c.receive(minimumIncompleteLength: 5, maximumLength: 5) { header, _, _, error in
            guard let header, header.count == 5, error == nil else { return closed() }
            let bytes = [UInt8](header)
            let length = Int(bytes[1...4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            guard length < 64 << 20 else { return closed() }
            let deliver = { (body: Data) in
                if let type = WireType(rawValue: bytes[0]) { handler(type, body) }
                receive(on: c, handler: handler, closed: closed)
            }
            guard length > 0 else { return deliver(Data()) }
            c.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                guard let body, body.count == length, error == nil else { return closed() }
                deliver(body)
            }
        }
    }

    // MARK: Video parameters: list of [length 4 bytes][bytes]

    static func packParameterSets(_ sets: [Data]) -> Data {
        sets.reduce(into: Data()) { d, s in
            d.append(contentsOf: withUnsafeBytes(of: UInt32(s.count).bigEndian, Array.init))
            d.append(s)
        }
    }

    static func unpackParameterSets(_ data: Data) -> [Data] {
        let b = [UInt8](data)
        var sets: [Data] = []
        var i = 0
        while i + 4 <= b.count {
            let n = Int(b[i..<i + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            i += 4
            guard i + n <= b.count else { break }
            sets.append(Data(b[i..<i + n]))
            i += n
        }
        return sets
    }
}
