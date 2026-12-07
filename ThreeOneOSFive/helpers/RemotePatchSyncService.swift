import CryptoKit
import Foundation

struct RemotePatchManifestItem: Codable, Equatable {
    let id: String
    let fileName: String
    let displayName: String
    let gameCategory: String
    let category: String
    let author: String
    let version: Int
    let sha256: String
    let size: Int
    let autoApply: Bool
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, author, version, sha256, size, category
        case fileName = "file_name"
        case displayName = "display_name"
        case gameCategory = "game_category"
        case autoApply = "auto_apply"
        case updatedAt = "updated_at"
    }
}

struct RemotePatchSyncedRecord: Codable, Equatable {
    var serverID: String
    var packageID: UUID
    var version: Int
    var sha256: String
    var displayName: String
    var gameCategory: String
    var category: String
    var author: String
    var autoApply: Bool
    var appliedAutoVersion: Int?
}

struct RemotePatchSyncOutcome: Equatable {
    let downloadedCount: Int
    let autoAppliedCount: Int
    let removedCount: Int
    let totalRemoteCount: Int

    var hasLibraryChanges: Bool {
        downloadedCount > 0 || autoAppliedCount > 0 || removedCount > 0
    }
}

/// Thread-safe cache of remote patch metadata downloaded from ServerKey so
/// `PatchLibraryItem` renders server-assigned name, game, category, and author.
enum RemotePatchCatalog {
    private static let lock = NSLock()
    private static var loadedFromDisk = false
    private static var byPackageID: [UUID: RemotePatchSyncedRecord] = [:]

    static func entry(for packageID: UUID) -> RemotePatchSyncedRecord? {
        lock.lock()
        if !loadedFromDisk {
            loadedFromDisk = true
            let records = RemotePatchSyncService.loadRecordsFromDisk()
            byPackageID = Dictionary(records.map { ($0.packageID, $0) }, uniquingKeysWith: { _, latest in latest })
        }
        let result = byPackageID[packageID]
        lock.unlock()
        return result
    }

    fileprivate static func replaceCache(with records: [RemotePatchSyncedRecord]) {
        lock.lock()
        loadedFromDisk = true
        byPackageID = Dictionary(records.map { ($0.packageID, $0) }, uniquingKeysWith: { _, latest in latest })
        lock.unlock()
    }
}

/// Downloads, updates, and optionally auto-applies `.3105` patch packages published on ServerKey.
enum RemotePatchSyncService {
    private struct ManifestResponse: Codable {
        let ok: Bool
        let patches: [RemotePatchManifestItem]?
        let error: String?
    }

    private static let syncDirName = ".RemoteSync"
    private static let manifestFileName = "manifest.json"
    private static let maximumDownloadBytes = 64 * 1024 * 1024

    static func sync(
        apiHost: String,
        deviceFP: String,
        licenseKey: String,
        existingItems: [PatchLibraryItem]
    ) async throws -> RemotePatchSyncOutcome {
        let cleanHost = apiHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else {
            return RemotePatchSyncOutcome(downloadedCount: 0, autoAppliedCount: 0, removedCount: 0, totalRemoteCount: 0)
        }

        let bundleID = Bundle.main.bundleIdentifier ?? "com.apple.mobile.MobileHouseArrest"
        let manifest = try await fetchManifest(
            host: cleanHost,
            bundleID: bundleID,
            deviceFP: deviceFP,
            licenseKey: licenseKey
        )

        var records = loadRecordsFromDisk()
        var existingByPackageID = Dictionary(existingItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteIDs = Set(manifest.map(\.id))

        let removedCount = removeStaleRecords(
            records: &records,
            keepingServerIDs: remoteIDs,
            existingByPackageID: &existingByPackageID
        )

        var downloadedCount = 0
        var autoAppliedCount = 0
        var updatedRecords: [RemotePatchSyncedRecord] = []

        for remote in manifest {
            let oldRecord = records.first(where: { $0.serverID == remote.id })
            let existingItem = oldRecord.flatMap { existingByPackageID[$0.packageID] }
            let needsDownload = oldRecord == nil
                || oldRecord?.sha256.caseInsensitiveCompare(remote.sha256) != .orderedSame
                || existingItem == nil

            if needsDownload {
                let data = try await downloadPackage(
                    host: cleanHost,
                    patchID: remote.id,
                    bundleID: bundleID,
                    deviceFP: deviceFP,
                    licenseKey: licenseKey,
                    expectedSHA256: remote.sha256
                )
                let summary = try PatchPackageCodec.inspect(data)
                if let prev = oldRecord, prev.packageID != summary.packageID {
                    cleanupLocalPackage(packageID: prev.packageID, existingItem: existingByPackageID[prev.packageID])
                    existingByPackageID.removeValue(forKey: prev.packageID)
                }

                let wasApplied = DevicePatchService.latestReceipt(projectID: summary.packageID) != nil
                if let receipt = DevicePatchService.latestReceipt(projectID: summary.packageID) {
                    try? DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
                }

                let decoded = try decodeRemotePackage(data: data, summary: summary)
                if let decoded {
                    try PatchProjectLibrary.installImportedPackage(
                        data: data,
                        decoded: decoded,
                        summary: summary,
                        existingURL: existingByPackageID[summary.packageID]?.packageURL
                    )
                } else {
                    _ = try PatchProjectLibrary.save(
                        data: data,
                        projectName: remote.displayName,
                        existingURL: existingByPackageID[summary.packageID]?.packageURL
                    )
                }
                downloadedCount += 1

                var appliedVersion = oldRecord?.appliedAutoVersion
                let shouldAutoApply = wasApplied || remote.autoApply
                if shouldAutoApply, let project = decoded?.project {
                    if tryApplySilently(project: project, name: remote.displayName) {
                        autoAppliedCount += 1
                        appliedVersion = remote.version
                    }
                }

                updatedRecords.append(RemotePatchSyncedRecord(
                    serverID: remote.id,
                    packageID: summary.packageID,
                    version: remote.version,
                    sha256: remote.sha256,
                    displayName: remote.displayName,
                    gameCategory: remote.gameCategory,
                    category: remote.category,
                    author: remote.author,
                    autoApply: remote.autoApply,
                    appliedAutoVersion: appliedVersion
                ))
            } else if var kept = oldRecord {
                kept.version = remote.version
                kept.displayName = remote.displayName
                kept.gameCategory = remote.gameCategory
                kept.category = remote.category
                kept.author = remote.author
                kept.autoApply = remote.autoApply

                if remote.autoApply,
                   kept.appliedAutoVersion != remote.version,
                   DevicePatchService.latestReceipt(projectID: kept.packageID) == nil,
                   let project = existingItem?.project {
                    if tryApplySilently(project: project, name: remote.displayName) {
                        autoAppliedCount += 1
                        kept.appliedAutoVersion = remote.version
                    }
                }
                updatedRecords.append(kept)
            }
        }

        saveRecordsToDisk(updatedRecords)
        RemotePatchCatalog.replaceCache(with: updatedRecords)

        return RemotePatchSyncOutcome(
            downloadedCount: downloadedCount,
            autoAppliedCount: autoAppliedCount,
            removedCount: removedCount,
            totalRemoteCount: manifest.count
        )
    }

    private static func decodeRemotePackage(
        data: Data,
        summary: PatchPackageSummary
    ) throws -> DecodedPatchPackage? {
        if let contentKey = try PatchKeyStore.load(for: summary) {
            return try PatchPackageCodec.decode(data, contentKey: contentKey)
        }
        if summary.isPasswordProtected {
            return nil
        }
        return try PatchPackageCodec.decode(data, password: nil)
    }

    private static func tryApplySilently(project: PatchProject, name: String) -> Bool {
        do {
            _ = try DevicePatchService.apply(project: project)
            log("remote_patch: auto-applied \(name)")
            return true
        } catch {
            log("remote_patch: skipped auto-apply for \(name): \(error.localizedDescription)")
            return false
        }
    }

    private static func removeStaleRecords(
        records: inout [RemotePatchSyncedRecord],
        keepingServerIDs: Set<String>,
        existingByPackageID: inout [UUID: PatchLibraryItem]
    ) -> Int {
        var removed = 0
        records.removeAll { rec in
            guard !keepingServerIDs.contains(rec.serverID) else { return false }
            cleanupLocalPackage(packageID: rec.packageID, existingItem: existingByPackageID[rec.packageID])
            existingByPackageID.removeValue(forKey: rec.packageID)
            removed += 1
            return true
        }
        return removed
    }

    private static func cleanupLocalPackage(packageID: UUID, existingItem: PatchLibraryItem?) {
        if let receipt = DevicePatchService.latestReceipt(projectID: packageID) {
            try? DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
        }
        if let existingItem {
            try? PatchProjectLibrary.delete(existingItem)
        }
    }

    private static func fetchManifest(
        host: String,
        bundleID: String,
        deviceFP: String,
        licenseKey: String
    ) async throws -> [RemotePatchManifestItem] {
        guard let url = URL(string: "https://\(host)/api_v2.php?action=remote_patches_manifest") else {
            throw PatchPackageError.remoteImportFailed
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "pkg": bundleID,
            "fp": deviceFP,
            "key": licenseKey
        ])
        let (data, httpResp) = try await postJSON(url: url, body: body)
        guard (200..<300).contains(httpResp.statusCode) else {
            throw PatchPackageError.remoteImportFailed
        }
        let decoded = try JSONDecoder().decode(ManifestResponse.self, from: data)
        guard decoded.ok else {
            throw PatchPackageError.remoteImportFailed
        }
        return decoded.patches ?? []
    }

    private static func downloadPackage(
        host: String,
        patchID: String,
        bundleID: String,
        deviceFP: String,
        licenseKey: String,
        expectedSHA256: String
    ) async throws -> Data {
        guard let url = URL(string: "https://\(host)/api_v2.php?action=remote_patch_download") else {
            throw PatchPackageError.remoteImportFailed
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "pkg": bundleID,
            "fp": deviceFP,
            "key": licenseKey,
            "id": patchID
        ])
        let (data, httpResp) = try await postJSON(url: url, body: body)
        guard (200..<300).contains(httpResp.statusCode),
              !data.isEmpty,
              data.count <= maximumDownloadBytes else {
            throw PatchPackageError.remoteImportFailed
        }
        let actualSHA = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if !expectedSHA256.isEmpty, actualSHA.caseInsensitiveCompare(expectedSHA256) != .orderedSame {
            throw PatchPackageError.remoteImportFailed
        }
        return data
    }

    private static func postJSON(url: URL, body: Data) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("BenAppVip/2.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            throw PatchPackageError.remoteImportFailed
        }
        return (data, httpResp)
    }

    static func loadRecordsFromDisk() -> [RemotePatchSyncedRecord] {
        guard let url = try? manifestFileURL(),
              let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([RemotePatchSyncedRecord].self, from: data) else {
            return []
        }
        return records
    }

    private static func saveRecordsToDisk(_ records: [RemotePatchSyncedRecord]) {
        guard let url = try? manifestFileURL(),
              let data = try? JSONEncoder().encode(records) else {
            return
        }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private static func manifestFileURL(fileManager: FileManager = .default) throws -> URL {
        let root = try PatchProjectLibrary.packageRootURL(fileManager: fileManager)
            .appendingPathComponent(syncDirName, isDirectory: true)
        if !fileManager.fileExists(atPath: root.path) {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }
        return root.appendingPathComponent(manifestFileName)
    }
}
