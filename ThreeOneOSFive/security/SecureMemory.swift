import Foundation
import Security

func secureWipeData(_ data: inout Data) {
    if !data.isEmpty {
        data.withUnsafeMutableBytes { buf in
            p3105_secure_zero(buf.baseAddress, buf.count)
        }
    }
    data.removeAll(keepingCapacity: false)
}

/// Heap-allocated sensitive buffer guaranteed to be scrubbed via volatile writes on wipe/deinit.
final class SecureBytes {
    private var pointer: UnsafeMutablePointer<UInt8>?
    private(set) var count: Int

    init(bytes: UnsafePointer<UInt8>, count: Int) {
        if count > 0 {
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
            buf.initialize(from: bytes, count: count)
            self.pointer = buf
            self.count = count
        } else {
            self.pointer = nil
            self.count = 0
        }
    }

    convenience init(data: Data) {
        if data.isEmpty {
            var empty: UInt8 = 0
            self.init(bytes: &empty, count: 0)
        } else {
            self.init(bytes: data.withUnsafeBytes { raw -> UnsafePointer<UInt8> in
                raw.bindMemory(to: UInt8.self).baseAddress!
            }, count: data.count)
        }
    }

    func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        guard let pointer, count > 0 else {
            return try body(UnsafeRawBufferPointer(start: nil, count: 0))
        }
        return try body(UnsafeRawBufferPointer(start: pointer, count: count))
    }

    func toDataCopy() -> Data {
        guard let pointer, count > 0 else { return Data() }
        return Data(bytes: pointer, count: count)
    }

    func wipe() {
        guard let ptr = pointer else { return }
        if count > 0 {
            p3105_secure_zero(ptr, count)
        }
        ptr.deallocate()
        pointer = nil
        count = 0
    }

    deinit {
        wipe()
    }
}

/// Keychain vault storing ONLY raw license key strings (never offline unlock flags or cached tickets).
enum KeychainLicenseVault {
    private static let service = "com.apple.mobile.MobileHouseArrest.license-vault"
    private static let account = "active_license_key"
    private static let menuAccount = "active_menu_phucvn_exe_key"

    static func saveLicenseKey(_ key: String) { saveKey(key, account: account) }
    static func loadLicenseKey() -> String? { loadKey(account: account) }
    static func clearLicenseKey() { clearKey(account: account) }

    static func saveMenuKey(_ key: String) { saveKey(key, account: menuAccount) }
    static func loadMenuKey() -> String? { loadKey(account: menuAccount) }
    static func clearMenuKey() { clearKey(account: menuAccount) }

    private static func saveKey(_ key: String, account: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        var mutable = data
        defer { secureWipeData(&mutable) }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let status = SecItemUpdate(baseQuery as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func loadKey(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, var data = result as? Data else { return nil }
        defer { secureWipeData(&data) }
        let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (key?.isEmpty == false) ? key : nil
    }

    private static func clearKey(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
