import CryptoKit
import Foundation

/// Trust on first use for the Mac's SSH host key.
enum HostKeyTrust {
    /// Same format as `ssh-keygen -lf`, from a "ssh-ed25519 AAAA..." line.
    static func fingerprint(_ openSSHKey: String) -> String {
        let parts = openSSHKey.split(separator: " ")
        let blob = parts.count > 1 ? Data(base64Encoded: String(parts[1])) : nil
        let hash = SHA256.hash(data: blob ?? Data(openSSHKey.utf8))
        return "SHA256:" + Data(hash).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    /// Only the first key ever seen, or the same one again.
    static func accepts(_ fingerprint: String, stored: String?) -> Bool {
        stored == nil || stored == fingerprint
    }
}
