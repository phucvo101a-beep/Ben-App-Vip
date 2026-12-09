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
    let restoredBundledCount: Int
    let totalRemoteCount: Int

    var hasLibraryChanges: Bool {
        downloadedCount > 0 || autoAppliedCount > 0 || removedCount > 0 || restoredBundledCount > 0
    }
}

/// Thread-safe cache of remote patch metadata, removed bundled filenames, and local deletions.
enum RemotePatchCatalog {
    private static let lock = NSLock()
    private static var loadedFromDisk = false
    private static var byPackageID: [UUID: RemotePatchSyncedRecord] = [:]
    private static var removedBundledSet: Set<String> = []
    private static var locallyDeletedByServerID: [String: Int] = [:]

    private static func ensureLoadedLocked() {
        guard !loadedFromDisk else { return }
        loadedFromDisk = true
        let records = RemotePatchSyncService.loadRecordsFromDisk()
        byPackageID = Dictionary(records.map { ($0.packageID, $0) }, uniquingKeysWith: { _, latest in latest })
        removedBundledSet = Set(RemotePatchSyncService.loadRemovedBundledFromDisk())
        locallyDeletedByServerID = RemotePatchSyncService.loadLocallyDeletedFromDisk()
    }

    static func entry(for packageID: UUID) -> RemotePatchSyncedRecord? {
        lock.lock()
        ensureLoadedLocked()
        let result = byPackageID[packageID]
        lock.unlock()
        return result
    }

    static func removedBundledFilenames() -> Set<String> {
        lock.lock()
        ensureLoadedLocked()
        let result = removedBundledSet
        lock.unlock()
        return result
    }

    static func locallyDeletedVersion(forServerID serverID: String) -> Int? {
        lock.lock()
        ensureLoadedLocked()
        let result = locallyDeletedByServerID[serverID]
        lock.unlock()
        return result
    }

    static func markLocallyDeleted(forPackageID packageID: UUID) {
        lock.lock()
        ensureLoadedLocked()
        if let rec = byPackageID[packageID] {
            locallyDeletedByServerID[rec.serverID] = max(locallyDeletedByServerID[rec.serverID] ?? 0, rec.version)
            RemotePatchSyncService.saveLocallyDeletedToDisk(locallyDeletedByServerID)
        }
        lock.unlock()
    }

    fileprivate static func clearLocallyDeleted(forServerID serverID: String) {
        lock.lock()
        ensureLoadedLocked()
        if locallyDeletedByServerID.removeValue(forKey: serverID) != nil {
            RemotePatchSyncService.saveLocallyDeletedToDisk(locallyDeletedByServerID)
        }
        lock.unlock()
    }

    fileprivate static func updateRemovedBundled(_ filenames: [String]) {
        let clean = Set(filenames.map { URL(fileURLWithPath: $0).lastPathComponent }.filter { !$0.isEmpty })
        lock.lock()
        ensureLoadedLocked()
        removedBundledSet = clean
        RemotePatchSyncService.saveRemovedBundledToDisk(Array(clean).sorted())
        lock.unlock()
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
        let removedBundled: [String]?
        let error: String?

        enum CodingKeys: String, CodingKey {
            case ok, patches, error
            case removedBundled = "removed_bundled"
        }
    }

    private struct ManifestPayload {
        let patches: [RemotePatchManifestItem]
        let removedBundled: [String]?
    }

    private static let syncDirName = ".RemoteSync"
    private static let manifestFileName = "manifest.json"
    private static let removedBundledFileName = "removed_bundled.json"
    private static let locallyDeletedFileName = "locally_deleted.json"
    private static let maximumDownloadBytes = 64 * 1024 * 1024

    static func sync(
        apiHost: String,
        deviceFP: String,
        licenseKey: String,
        existingItems: [PatchLibraryItem]
    ) async throws -> RemotePatchSyncOutcome {
        let cleanHost = apiHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else {
            return RemotePatchSyncOutcome(downloadedCount: 0, autoAppliedCount: 0, removedCount: 0, restoredBundledCount: 0, totalRemoteCount: 0)
        }

        let bundleID = Bundle.main.bundleIdentifier ?? "com.apple.mobile.MobileHouseArrest"
        let payload = try await fetchManifest(
            host: cleanHost,
            bundleID: bundleID,
            deviceFP: deviceFP,
            licenseKey: licenseKey
        )
        let manifest = payload.patches

        let currentDiskItems = PatchProjectLibrary.load()
        let mergedSource = currentDiskItems.isEmpty ? existingItems : currentDiskItems
        var existingByPackageID = Dictionary(mergedSource.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var records = loadRecordsFromDisk()
        let remoteIDs = Set(manifest.map(\.id))

        var removedCount = removeStaleRecords(
            records: &records,
            keepingServerIDs: remoteIDs,
            existingByPackageID: &existingByPackageID
        )

        var restoredBundledCount = 0
        if let serverRemovedBundled = payload.removedBundled {
            let previousRemoved = RemotePatchCatalog.removedBundledFilenames()
            let cleanNewRemoved = Set(serverRemovedBundled.map { URL(fileURLWithPath: $0).lastPathComponent }.filter { !$0.isEmpty })
            RemotePatchCatalog.updateRemovedBundled(Array(cleanNewRemoved))

            let activeRemoteRecordPackageIDs = Set(records.map(\.packageID))
            if cleanNewRemoved.contains("__ALL__") {
                for (pkgID, localItem) in Array(existingByPackageID) {
                    if BundledPatchCatalog.entry(for: pkgID) != nil,
                       !activeRemoteRecordPackageIDs.contains(pkgID) {
                        cleanupLocalPackage(packageID: pkgID, existingItem: localItem)
                        existingByPackageID.removeValue(forKey: pkgID)
                        removedCount += 1
                    }
                }
            }
            for filename in cleanNewRemoved where filename != "__ALL__" {
                if let pkgID = PatchProjectLibrary.bundledPackageID(forFilename: filename),
                   !activeRemoteRecordPackageIDs.contains(pkgID),
                   let localItem = existingByPackageID[pkgID] {
                    cleanupLocalPackage(packageID: pkgID, existingItem: localItem)
                    existingByPackageID.removeValue(forKey: pkgID)
                    removedCount += 1
                }
            }

            let reEnabled = previousRemoved.subtracting(cleanNewRemoved).filter { $0 != "__ALL__" }
            let liftedRemoveAll = previousRemoved.contains("__ALL__") && !cleanNewRemoved.contains("__ALL__")
            if !reEnabled.isEmpty || liftedRemoveAll {
                for filename in reEnabled {
                    PatchProjectLibrary.clearBundledSeedMarker(forFilename: filename)
                }
                PatchProjectLibrary.resetBundledSeedSession()
                restoredBundledCount = max(reEnabled.count, liftedRemoveAll ? 1 : 0)
            }
        }

        var downloadedCount = 0
        var autoAppliedCount = 0
        var updatedRecords: [RemotePatchSyncedRecord] = []

        for remote in manifest {
            if let deletedVersion = RemotePatchCatalog.locallyDeletedVersion(forServerID: remote.id) {
                if remote.version > deletedVersion {
                    RemotePatchCatalog.clearLocallyDeleted(forServerID: remote.id)
                } else {
                    continue
                }
            }

            let oldRecord = records.first(where: { $0.serverID == remote.id })
            let existingItem = oldRecord.flatMap { existingByPackageID[$0.packageID] }
            let needsDownload = oldRecord == nil
                || oldRecord?.sha256.caseInsensitiveCompare(remote.sha256) != .orderedSame
                || existingItem == nil

            if needsDownload {
                do {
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
                            existingURL: existingByPackageID[summary.packageID]?.packageURL,
                            allowOverlappingTargets: true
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
                        if tryApplySilently(project: project, name: remote.displayName, existingItems: Array(existingByPackageID.values)) {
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
                } catch {
                    log("remote_patch: failed syncing \(remote.displayName) (\(remote.fileName)): \(error.localizedDescription)")
                    if let oldRecord {
                        updatedRecords.append(oldRecord)
                    }
                }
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
                    if tryApplySilently(project: project, name: remote.displayName, existingItems: Array(existingByPackageID.values)) {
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
            restoredBundledCount: restoredBundledCount,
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

    private static func tryApplySilently(
        project: PatchProject,
        name: String,
        existingItems: [PatchLibraryItem]
    ) -> Bool {
        let targetKeys = Set(project.rules.map { $0.bundleID + "\0" + $0.relativePath })
        let targetBundleIDs = Set(project.rules.map(\.bundleID))
        for item in existingItems where item.id != project.id {
            guard let receipt = DevicePatchService.latestReceipt(projectID: item.id) else { continue }
            let receiptBundles = (try? PatchTransaction.requiredBundleIdentifiers(for: receipt)) ?? []
            guard !Set(receiptBundles).isDisjoint(with: targetBundleIDs) else { continue }
            if let journalData = try? Data(contentsOf: receipt.journalURL),
               let plist = try? PropertyListSerialization.propertyList(from: journalData, options: [], format: nil) as? [String: Any],
               let records = plist["records"] as? [[String: Any]] {
                let touchesTarget = records.contains { record in
                    guard let b = record["bundleID"] as? String,
                          let r = record["relativePath"] as? String else { return false }
                    return targetKeys.contains(b + "\0" + r)
                }
                if touchesTarget {
                    try? DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
                }
            }
        }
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
    ) async throws -> ManifestPayload {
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
        return ManifestPayload(
            patches: decoded.patches ?? [],
            removedBundled: decoded.removedBundled
        )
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
        guard let url = try? syncFileURL(named: manifestFileName),
              let data = try? JSONEncoder().encode(records) else {
            return
        }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func loadRemovedBundledFromDisk() -> [String] {
        guard let url = try? syncFileURL(named: removedBundledFileName),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return list
    }

    fileprivate static func saveRemovedBundledToDisk(_ filenames: [String]) {
        guard let url = try? syncFileURL(named: removedBundledFileName),
              let data = try? JSONEncoder().encode(filenames) else {
            return
        }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func loadLocallyDeletedFromDisk() -> [String: Int] {
        guard let url = try? syncFileURL(named: locallyDeletedFileName),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return [:]
        }
        return dict
    }

    fileprivate static func saveLocallyDeletedToDisk(_ dict: [String: Int]) {
        guard let url = try? syncFileURL(named: locallyDeletedFileName),
              let data = try? JSONEncoder().encode(dict) else {
            return
        }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private static func manifestFileURL(fileManager: FileManager = .default) throws -> URL {
        try syncFileURL(named: manifestFileName, fileManager: fileManager)
    }

    private static func syncFileURL(named fileName: String, fileManager: FileManager = .default) throws -> URL {
        let root = try PatchProjectLibrary.packageRootURL(fileManager: fileManager)
            .appendingPathComponent(syncDirName, isDirectory: true)
        if !fileManager.fileExists(atPath: root.path) {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }
        return root.appendingPathComponent(fileName)
    }
}
