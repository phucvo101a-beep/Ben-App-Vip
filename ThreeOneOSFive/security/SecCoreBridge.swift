import CryptoKit
import Darwin
import Foundation
import MachO

struct SecLicenseInfo: Equatable {
    let valid: Bool
    let keyMasked: String
    let expiry: String
    let expiryTs: Int64
    let remainingSeconds: Int64
    let isPermanent: Bool
    let role: String
    let usedDevices: Int
    let maxDevices: Int
}

struct SecPresetStatus: Equatable {
    let bundleID: String
    let fileName: String
    let label: String
    let status: String
    let message: String
}

struct SecAuthResponse {
    let ok: Bool
    let status: String
    let code: String
    let serverOpen: Bool
    let forceUpdate: Bool
    let minVersion: String
    let latestVersion: String
    let downloadURL: String
    let message: String
    let ticket: String
    let pkg: String
    let ver: String
    let fp: String
    let reqNonce: String
    let rawEnvelope: String
    let license: SecLicenseInfo?
    let presetStatuses: [String: SecPresetStatus]

    static func failure(status: String, code: String, message: String) -> SecAuthResponse {
        SecAuthResponse(
            ok: false,
            status: status,
            code: code,
            serverOpen: true,
            forceUpdate: false,
            minVersion: "",
            latestVersion: "",
            downloadURL: "",
            message: message,
            ticket: "",
            pkg: "",
            ver: "",
            fp: "",
            reqNonce: "",
            rawEnvelope: "",
            license: nil,
            presetStatuses: [:]
        )
    }
}

final class SecCoreBridge {
    static let shared = SecCoreBridge()
    static var apiHost: String { GeneratedSecurityConfig.apiHost }

    private typealias FnNoArgRetStr = @convention(c) () -> UnsafeMutablePointer<CChar>?
    private typealias FnStrArgRetStr = @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
    private typealias FnVerifyTicket = @convention(c) (UnsafePointer<CChar>?) -> Int32
    private typealias FnDecryptV4 = @convention(c) (
        UnsafePointer<UInt8>?,
        Int,
        UnsafePointer<CChar>?,
        UnsafeMutablePointer<Int>?
    ) -> UnsafeMutablePointer<UInt8>?
    private typealias FnVoid = @convention(c) () -> Void
    private typealias FnBool = @convention(c) () -> Bool
    private typealias FnFreeStr = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void
    private typealias FnFreeBytes = @convention(c) (UnsafeMutablePointer<UInt8>?, Int) -> Void

    private static let ticketValidMagic: Int32 = 0x3105_5A17

    private let lock = NSLock()
    private var dylibHandle: UnsafeMutableRawPointer?

    private var fnPreflight: FnNoArgRetStr?
    private var fnActivate: FnStrArgRetStr?
    private var fnHeartbeat: FnNoArgRetStr?
    private var fnDecryptV4: FnDecryptV4?
    private var fnVerifyTicket: FnVerifyTicket?
    private var fnWipeSession: FnVoid?
    private var fnDeviceFP: FnNoArgRetStr?
    private var fnTamperDetected: FnBool?
    private var fnFreeString: FnFreeStr?
    private var fnFreeBytes: FnFreeBytes?
    private var fnMenuActivate: FnStrArgRetStr?
    private var fnMenuHeartbeat: FnNoArgRetStr?
    private var fnMenuVerifyTicket: FnVerifyTicket?
    private var fnMenuDecryptV4: FnDecryptV4?
    private var fnMenuWipeSession: FnVoid?

    private init() {
        loadLibraryIfNeeded()
    }

    var isNativeLoaded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return dylibHandle != nil && fnPreflight != nil && fnActivate != nil && fnVerifyTicket != nil
    }

    private func loadLibraryIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        if dylibHandle != nil { return }

        var candidates: [String] = []
        if let frameworks = Bundle.main.privateFrameworksPath {
            candidates.append((frameworks as NSString).appendingPathComponent("libsec_core.dylib"))
        }
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent().path {
            candidates.append((execDir as NSString).appendingPathComponent("Frameworks/libsec_core.dylib"))
            candidates.append((execDir as NSString).appendingPathComponent("libsec_core.dylib"))
        }
        candidates.append("@executable_path/Frameworks/libsec_core.dylib")

        for path in candidates {
            if let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                dylibHandle = handle
                break
            }
        }
        guard let handle = dylibHandle else { return }

        fnPreflight = resolve(handle, GeneratedSecurityConfig.symPreflight, as: FnNoArgRetStr.self)
        fnActivate = resolve(handle, GeneratedSecurityConfig.symActivate, as: FnStrArgRetStr.self)
        fnHeartbeat = resolve(handle, GeneratedSecurityConfig.symHeartbeat, as: FnNoArgRetStr.self)
        fnDecryptV4 = resolve(handle, GeneratedSecurityConfig.symDecryptV4, as: FnDecryptV4.self)
        fnVerifyTicket = resolve(handle, GeneratedSecurityConfig.symVerifyTicket, as: FnVerifyTicket.self)
        fnWipeSession = resolve(handle, GeneratedSecurityConfig.symWipeSession, as: FnVoid.self)
        fnDeviceFP = resolve(handle, GeneratedSecurityConfig.symDeviceFP, as: FnNoArgRetStr.self)
        fnTamperDetected = resolve(handle, GeneratedSecurityConfig.symTamperDetected, as: FnBool.self)
        fnFreeString = resolve(handle, GeneratedSecurityConfig.symFreeString, as: FnFreeStr.self)
        fnFreeBytes = resolve(handle, GeneratedSecurityConfig.symFreeBytes, as: FnFreeBytes.self)
        fnMenuActivate = resolve(handle, GeneratedSecurityConfig.symMenuActivate, as: FnStrArgRetStr.self)
        fnMenuHeartbeat = resolve(handle, GeneratedSecurityConfig.symMenuHeartbeat, as: FnNoArgRetStr.self)
        fnMenuVerifyTicket = resolve(handle, GeneratedSecurityConfig.symMenuVerifyTicket, as: FnVerifyTicket.self)
        fnMenuDecryptV4 = resolve(handle, GeneratedSecurityConfig.symMenuDecryptV4, as: FnDecryptV4.self)
        fnMenuWipeSession = resolve(handle, GeneratedSecurityConfig.symMenuWipeSession, as: FnVoid.self)
    }

    private func resolve<T>(_ handle: UnsafeMutableRawPointer, _ symbol: String, as type: T.Type) -> T? {
        guard let ptr = dlsym(handle, symbol) else { return nil }
        return unsafeBitCast(ptr, to: type)
    }

    private func consumeCString(_ ptr: UnsafeMutablePointer<CChar>?) -> String? {
        guard let ptr else { return nil }
        let value = String(cString: ptr)
        fnFreeString?(ptr)
        return value
    }

    func deviceFingerprint() -> String {
        loadLibraryIfNeeded()
        guard let fn = fnDeviceFP else { return "" }
        return consumeCString(fn()) ?? ""
    }

    func wipeSession() {
        loadLibraryIfNeeded()
        fnWipeSession?()
    }

    func tamperDetected() -> Bool {
        loadLibraryIfNeeded()
        guard let fn = fnTamperDetected else { return true }
        return fn()
    }

    func preflight() -> SecAuthResponse {
        loadLibraryIfNeeded()
        _ = verifyMainTextIntegrityCrossCheck()
        guard let fn = fnPreflight else {
            return .failure(
                status: "tampered",
                code: "TAMPER_DETECTED",
                message: "Security core library unavailable."
            )
        }
        guard let jsonText = consumeCString(fn()) else {
            return .failure(status: "network_error", code: "EMPTY_RESPONSE", message: "Empty security core response.")
        }
        return parseResponse(jsonText)
    }

    func activate(licenseKey: String) -> SecAuthResponse {
        activateWith(fnActivate, licenseKey: licenseKey)
    }

    func heartbeat() -> SecAuthResponse {
        heartbeatWith(fnHeartbeat)
    }

    func activateMenu(licenseKey: String) -> SecAuthResponse {
        activateWith(fnMenuActivate, licenseKey: licenseKey)
    }

    func heartbeatMenu() -> SecAuthResponse {
        heartbeatWith(fnMenuHeartbeat)
    }

    func wipeMenuSession() {
        loadLibraryIfNeeded()
        fnMenuWipeSession?()
    }

    func isActiveTicketValid(_ ticket: String) -> Bool {
        verifyTicketWith(fnVerifyTicket, ticket: ticket)
    }

    func isMenuTicketValid(_ ticket: String) -> Bool {
        verifyTicketWith(fnMenuVerifyTicket, ticket: ticket)
    }

    private static let bundleIDCacheLock = NSLock()
    private static var bundleIDCache: [String: String] = [:]

    static func bundleIDHex(forPresetFileName fileName: String) -> String {
        bundleIDCacheLock.lock()
        if let cached = bundleIDCache[fileName] {
            bundleIDCacheLock.unlock()
            return cached
        }
        bundleIDCacheLock.unlock()

        let digest = SHA256.hash(data: Data(("BUNDLE|" + fileName).utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        bundleIDCacheLock.lock()
        bundleIDCache[fileName] = hex
        bundleIDCacheLock.unlock()
        return hex
    }

    func mainExecutableTextHashHex() -> String {
        guard let digest = verifiedMainTextDigest() else { return "" }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func verifiedMainTextDigest() -> [UInt8]? {
        var cDigest = [UInt8](repeating: 0, count: 32)
        var guardMask: UInt32 = 0
        let ok = cDigest.withUnsafeMutableBufferPointer { buf -> Bool in
            guard let base = buf.baseAddress else { return false }
            return p3105_rasp_copy_text_hash_and_guard(base, UInt32(buf.count), &guardMask)
        }
        guard ok, guardMask == 0, let swiftDigest = swiftMainTextSectionDigest() else {
            return nil
        }
        var diff: UInt8 = 0
        for i in 0..<32 {
            diff |= (cDigest[i] ^ swiftDigest[i])
        }
        return diff == 0 ? cDigest : nil
    }

    private func verifyMainTextIntegrityCrossCheck() -> Bool {
        let inlineMask = p3105_rasp_inline_guard()
        return inlineMask == 0 && verifiedMainTextDigest() != nil
    }

    private func swiftMainTextSectionDigest() -> [UInt8]? {
        guard let hdrPtr = _dyld_get_image_header(0) else { return nil }
        let hdr = UnsafeRawPointer(hdrPtr).load(as: mach_header_64.self)
        guard hdr.magic == MH_MAGIC_64 else { return nil }

        let slide = _dyld_get_image_vmaddr_slide(0)
        var cmdPtr = UnsafeRawPointer(hdrPtr).advanced(by: MemoryLayout<mach_header_64>.size)

        for _ in 0..<hdr.ncmds {
            let lc = cmdPtr.load(as: load_command.self)
            guard lc.cmdsize >= MemoryLayout<load_command>.size else { break }
            if lc.cmd == LC_SEGMENT_64 {
                let seg = cmdPtr.load(as: segment_command_64.self)
                let segName = withUnsafeBytes(of: seg.segname) { raw in
                    String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
                }
                if segName == "__TEXT" {
                    var sectPtr = cmdPtr.advanced(by: MemoryLayout<segment_command_64>.size)
                    for _ in 0..<seg.nsects {
                        let sect = sectPtr.load(as: section_64.self)
                        let sectName = withUnsafeBytes(of: sect.sectname) { raw in
                            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
                        }
                        if sectName == "__text", sect.size > 0, sect.size < 64 * 1024 * 1024 {
                            let addr = Int(truncatingIfNeeded: sect.addr) &+ slide
                            guard let textPtr = UnsafeRawPointer(bitPattern: addr) else { return nil }
                            let textData = Data(
                                bytesNoCopy: UnsafeMutableRawPointer(mutating: textPtr),
                                count: Int(sect.size),
                                deallocator: .none
                            )
                            return Array(SHA256.hash(data: textData))
                        }
                        sectPtr = sectPtr.advanced(by: MemoryLayout<section_64>.size)
                    }
                }
            }
            cmdPtr = cmdPtr.advanced(by: Int(lc.cmdsize))
        }
        return nil
    }

    private func activateWith(_ fn: FnStrArgRetStr?, licenseKey: String) -> SecAuthResponse {
        loadLibraryIfNeeded()
        _ = verifyMainTextIntegrityCrossCheck()
        guard let fn else {
            return .failure(
                status: "tampered",
                code: "TAMPER_DETECTED",
                message: "Security core library unavailable."
            )
        }
        let rawPtr = licenseKey.withCString { cstr in
            fn(cstr)
        }
        guard let jsonText = consumeCString(rawPtr) else {
            return .failure(status: "network_error", code: "EMPTY_RESPONSE", message: "Empty activation response.")
        }
        return parseResponse(jsonText)
    }

    private func heartbeatWith(_ fn: FnNoArgRetStr?) -> SecAuthResponse {
        loadLibraryIfNeeded()
        _ = verifyMainTextIntegrityCrossCheck()
        guard let fn else {
            return .failure(
                status: "tampered",
                code: "TAMPER_DETECTED",
                message: "Security core library unavailable."
            )
        }
        guard let jsonText = consumeCString(fn()) else {
            return .failure(status: "network_error", code: "EMPTY_RESPONSE", message: "Empty heartbeat response.")
        }
        return parseResponse(jsonText)
    }

    private func verifyTicketWith(_ verifyFn: FnVerifyTicket?, ticket: String) -> Bool {
        guard !ticket.isEmpty else { return false }
        let seed = GeneratedSecurityConfig.opaqueSeed
        let invariant = ((seed &* seed) &+ seed) & 1
        guard invariant == 0 else { return false }

        loadLibraryIfNeeded()
        guard let verifyFn, !tamperDetected(), verifyMainTextIntegrityCrossCheck() else { return false }
        let code = ticket.withCString { cstr in
            verifyFn(cstr)
        }
        return code == Self.ticketValidMagic
    }

    /// Independently verifies V3 response envelope Ed25519 signature, bundle ID, version, and freshness in Swift.
    func verifyEnvelopeEd25519(response: SecAuthResponse) -> Bool {
        guard !response.rawEnvelope.isEmpty else {
            return !GeneratedSecurityConfig.enforceStrictCrypto
        }
        guard let envData = response.rawEnvelope.data(using: .utf8),
              let env = try? JSONSerialization.jsonObject(with: envData) as? [String: Any] else {
            return false
        }
        guard let v = env["v"] as? Int, v == 3,
              let op = env["op"] as? String,
              let pkg = env["pkg"] as? String,
              let ver = env["ver"] as? String,
              let fp = env["fp"] as? String,
              let reqNonce = env["req_nonce"] as? String,
              let sNonce = env["s_nonce"] as? String,
              let sTs = (env["s_ts"] as? NSNumber)?.int64Value,
              let code = env["code"] as? String,
              let ctB64 = env["ct"] as? String,
              let sigHex = env["sig"] as? String else {
            return false
        }

        let expectedBundleID = Bundle.main.bundleIdentifier ?? ""
        let expectedVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        guard !expectedBundleID.isEmpty,
              pkg == expectedBundleID,
              (expectedVersion.isEmpty || ver == expectedVersion) else {
            return false
        }
        guard op == "preflight" || op == "activate" || op == "heartbeat" else {
            return false
        }
        if !response.reqNonce.isEmpty && reqNonce.lowercased() != response.reqNonce.lowercased() {
            return false
        }
        if !response.fp.isEmpty && fp != response.fp {
            return false
        }

        let now = Int64(Date().timeIntervalSince1970)
        guard abs(now - sTs) <= 300 else {
            return false
        }

        guard let ctData = Data(base64Encoded: ctB64),
              let sigBytes = Data(hexString: sigHex),
              sigBytes.count == 64 else {
            return false
        }

        var pubBytes = [UInt8](repeating: 0, count: 32)
        defer {
            pubBytes.withUnsafeMutableBytes { buf in
                p3105_secure_zero(buf.baseAddress, buf.count)
            }
        }
        let shareA = GeneratedSecurityConfig.ed25519ShareA
        let shareB = GeneratedSecurityConfig.ed25519ShareB
        guard shareA.count == 32, shareB.count == 32 else { return false }
        for i in 0..<32 {
            pubBytes[i] = shareA[i] ^ shareB[i]
        }

        let isZeroPub = pubBytes.allSatisfy { $0 == 0 }
        if isZeroPub {
            return !GeneratedSecurityConfig.enforceStrictCrypto
        }

        let ctHash = Data(SHA256.hash(data: ctData))
        let prefix = "3105-V3-SIG|V3RES|3|\(op)|\(pkg)|\(ver)|\(fp)|\(reqNonce)|\(sNonce)|\(sTs)|\(code)|"
        var msg = Data(prefix.utf8)
        msg.append(ctHash)

        guard let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubBytes) else {
            return false
        }
        return pubKey.isValidSignature(sigBytes, for: msg)
    }

    func decryptV4InRAM(assetData: Data, ticket: String) -> SecureBytes? {
        decryptV4With(fnDecryptV4, ticketValidator: isActiveTicketValid, assetData: assetData, ticket: ticket)
    }

    func decryptMenuV4InRAM(assetData: Data, ticket: String) -> SecureBytes? {
        decryptV4With(fnMenuDecryptV4, ticketValidator: isMenuTicketValid, assetData: assetData, ticket: ticket)
    }

    private func decryptV4With(
        _ fn: FnDecryptV4?,
        ticketValidator: (String) -> Bool,
        assetData: Data,
        ticket: String
    ) -> SecureBytes? {
        guard ticketValidator(ticket), assetData.count >= 48 else { return nil }
        let tagA = GeneratedSecurityConfig.v4TagA
        let tagB = GeneratedSecurityConfig.v4TagB
        guard tagA.count == 4, tagB.count == 4 else { return nil }
        for i in 0..<4 {
            if assetData[i] != (tagA[i] ^ tagB[i]) {
                return nil
            }
        }

        loadLibraryIfNeeded()
        guard let fn else { return nil }
        var outLen = 0
        let outPtr: UnsafeMutablePointer<UInt8>? = assetData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return ticket.withCString { tCstr in
                fn(base, assetData.count, tCstr, &outLen)
            }
        }
        guard let outPtr, outLen > 0 else { return nil }
        defer { fnFreeBytes?(outPtr, outLen) }
        return SecureBytes(bytes: outPtr, count: outLen)
    }

    private func parseResponse(_ jsonText: String) -> SecAuthResponse {
        guard let data = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(status: "crypto_error", code: "BAD_JSON", message: "Invalid security response.")
        }

        var license: SecLicenseInfo?
        if let licDict = root["license"] as? [String: Any] {
            license = SecLicenseInfo(
                valid: (licDict["valid"] as? Bool) ?? false,
                keyMasked: (licDict["key_masked"] as? String) ?? "",
                expiry: (licDict["expiry"] as? String) ?? "",
                expiryTs: (licDict["expiry_ts"] as? NSNumber)?.int64Value ?? 0,
                remainingSeconds: (licDict["remaining_seconds"] as? NSNumber)?.int64Value ?? 0,
                isPermanent: (licDict["is_permanent"] as? Bool) ?? false,
                role: (licDict["role"] as? String) ?? "",
                usedDevices: (licDict["used_devices"] as? NSNumber)?.intValue ?? 0,
                maxDevices: (licDict["max_devices"] as? NSNumber)?.intValue ?? 0
            )
        }

        var presets: [String: SecPresetStatus] = [:]
        if let presetMap = root["preset_statuses"] as? [String: [String: Any]] {
            for (k, p) in presetMap {
                presets[k] = SecPresetStatus(
                    bundleID: (p["bundle_id"] as? String) ?? "",
                    fileName: (p["file_name"] as? String) ?? k,
                    label: (p["label"] as? String) ?? k,
                    status: (p["status"] as? String) ?? "active",
                    message: (p["message"] as? String) ?? ""
                )
            }
        }

        return SecAuthResponse(
            ok: (root["ok"] as? Bool) ?? false,
            status: (root["status"] as? String) ?? "denied",
            code: (root["code"] as? String) ?? "",
            serverOpen: (root["server_open"] as? Bool) ?? true,
            forceUpdate: (root["force_update"] as? Bool) ?? false,
            minVersion: (root["min_version"] as? String) ?? "",
            latestVersion: (root["latest_version"] as? String) ?? "",
            downloadURL: (root["download_url"] as? String) ?? "",
            message: (root["message"] as? String) ?? "",
            ticket: (root["ticket"] as? String) ?? "",
            pkg: (root["pkg"] as? String) ?? "",
            ver: (root["ver"] as? String) ?? "",
            fp: (root["fp"] as? String) ?? "",
            reqNonce: (root["req_nonce"] as? String) ?? "",
            rawEnvelope: (root["raw_envelope"] as? String) ?? "",
            license: license,
            presetStatuses: presets
        )
    }
}

private extension Data {
    init?(hexString: String) {
        let clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0, !clean.isEmpty else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
