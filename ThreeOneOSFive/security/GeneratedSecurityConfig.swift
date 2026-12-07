import Foundation

/// Build-time security constants & dynamic C-ABI symbols.
/// In CI release builds, `scripts/obfuscate_build.py` regenerates this file with fresh
/// per-build XOR shares, masked symbol names, and randomized obfuscation tokens.
enum GeneratedSecurityConfig {
    static let enforceStrictCrypto: Bool = false
    static let opaqueSeed: UInt64 = 0x5A17_3105_CAFE_BEEF
    static let apiHost: String = "zypherle.shop"

    // 32-byte server Ed25519 public key split across two XOR shares
    static let ed25519ShareA: [UInt8] = [UInt8](repeating: 0, count: 32)
    static let ed25519ShareB: [UInt8] = [UInt8](repeating: 0, count: 32)

    // 4-byte V4 container header tag split across two XOR shares
    static let v4TagA: [UInt8] = [0x9D, 0x7A, 0x41, 0xE3]
    static let v4TagB: [UInt8] = [0x00, 0x00, 0x00, 0x00]

    // Dynamic C-ABI export names resolved via dlsym
    static let symPreflight: String = "sec_core_preflight"
    static let symActivate: String = "sec_core_activate"
    static let symHeartbeat: String = "sec_core_heartbeat"
    static let symDecryptV4: String = "sec_core_decrypt_v4"
    static let symVerifyTicket: String = "sec_core_verify_ticket"
    static let symWipeSession: String = "sec_core_wipe_session"
    static let symDeviceFP: String = "sec_core_device_fp"
    static let symTamperDetected: String = "sec_core_tamper_detected"
    static let symFreeString: String = "sec_core_free_string"
    static let symFreeBytes: String = "sec_core_free_bytes"
    static let symMenuActivate: String = "sec_core_menu_activate"
    static let symMenuHeartbeat: String = "sec_core_menu_heartbeat"
    static let symMenuVerifyTicket: String = "sec_core_menu_verify_ticket"
    static let symMenuDecryptV4: String = "sec_core_menu_decrypt_v4"
    static let symMenuWipeSession: String = "sec_core_menu_wipe_session"

    @inline(never)
    static func _d(_ encoded: [UInt8], mask: UInt8) -> String {
        var decoded = encoded.map { $0 ^ mask }
        defer {
            decoded.withUnsafeMutableBytes { buf in
                p3105_secure_zero(buf.baseAddress, buf.count)
            }
        }
        return String(bytes: decoded, encoding: .utf8) ?? ""
    }
}
