import Foundation

enum ExploitSupportPolicy {
    static let verifiedIOS17Range = "17.0–17.7.x"
    static let verifiedIOS18Range = "18.0–18.7.1"
    static let verifiedIOS26Range = "26.0–26.7.2"
    static let verifiedIOS27Range = "27.0–27.3 beta 1"

    static let verifiedIOS27Builds: [(label: String, build: String)] = [
        ("27.0 Beta 1", "24A5355q"),
        ("27.0 Beta 2", "24A5370h"),
        ("27.0 Beta 3 · PB 1", "24A5380h"),
        ("27.0 Beta 4 · PB 2", "24A5390f"),
        ("27.0.1", "24A350"),
        ("27.2.1", "24B85"),
        ("27.3 Beta 1", "24C5037i")
    ]

    /// Matches `WQWorseQueryPatchedBuild` in WQFiles: Apple patched `worse_query`
    /// in iOS 27.3 beta 2 (`24C5049d`). Pre-24C5049 betas (e.g. 27.3 beta 1 `24C5037i`)
    /// and all earlier trains/majors remain supported.
    static func isWorseQueryPatched(build: String) -> Bool {
        let bytes = Array(build.utf8)
        var index = 0

        var major = 0
        var majorDigits = 0
        while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57 {
            major = major * 10 + Int(bytes[index] - 48)
            majorDigits += 1
            index += 1
        }
        guard majorDigits > 0, index < bytes.count,
              bytes[index] >= 65, bytes[index] <= 90 else {
            return false
        }
        let train = bytes[index]
        index += 1

        var number = 0
        var numberDigits = 0
        while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57, numberDigits < 6 {
            number = number * 10 + Int(bytes[index] - 48)
            numberDigits += 1
            index += 1
        }
        guard numberDigits > 0 else { return false }

        if major != 24 { return major > 24 }
        if train != 67 /* 'C' */ { return train > 67 }
        return !(number >= 5000 && number < 5049)
    }

    static func supportsKernelExploit(major: Int, minor: Int, patch: Int) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        if major == 17 {
            return minor <= 7
        }

        if major == 18 {
            return minor < 7 || (minor == 7 && patch <= 1)
        }

        if major == 26 {
            return minor == 0
        }

        return false
    }

    static func supportsWorseQuery(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        if major == 26 {
            return minor < 7 || (minor == 7 && patch <= 2)
        }

        if major == 27 {
            if isWorseQueryPatched(build: build) {
                return false
            }
            if minor < 3 {
                return true
            }
            if minor == 3, patch == 0 {
                return build.hasPrefix("24C5") && !isWorseQueryPatched(build: build)
            }
            return false
        }

        return false
    }

    static func isSupported(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        supportsKernelExploit(major: major, minor: minor, patch: patch)
            || supportsWorseQuery(major: major, minor: minor, patch: patch, build: build)
    }
}
