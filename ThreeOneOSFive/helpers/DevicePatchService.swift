import CryptoKit
import Darwin
import Foundation

struct BundledOriginalFile: Identifiable, Equatable {
    let filename: String
    let bundleID: String
    let relativePath: String

    var id: String { filename }

    var bundleURL: URL? {
        Bundle.main.url(forResource: filename, withExtension: nil, subdirectory: "OriginalFiles")
            ?? Bundle.main.url(forResource: filename, withExtension: nil)
    }

    var byteCount: Int64 {
        guard let url = bundleURL,
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else {
            return 0
        }
        return Int64(size)
    }

    static let all: [BundledOriginalFile] = [
        BundledOriginalFile(
            filename: "assetindexer.U6Zffc4YIR3DslNj3cXvYGAqz58~3D",
            bundleID: "com.garena.ffvn",
            relativePath: "Documents/contentcache/Compulsory/ios/gameassetbundles/avatar/assetindexer.U6Zffc4YIR3DslNj3cXvYGAqz58~3D"
        ),
        BundledOriginalFile(
            filename: "optionalavatarres_commonab_shader.BNrjwQsbTrqz6jACY9i6FB6DyYI~3D",
            bundleID: "com.garena.ffvn",
            relativePath: "Documents/contentcache/Optional/ios/optionalavatarres/gameassetbundles/optionalavatarres_commonab_shader.BNrjwQsbTrqz6jACY9i6FB6DyYI~3D"
        ),
        BundledOriginalFile(
            filename: "shaders.P0K3UG2TfecMBhWMMV~2Fu8ReudIk~3D",
            bundleID: "com.garena.ffvn",
            relativePath: "Documents/contentcache/Optional/ios/gameassetbundles/shaders.P0K3UG2TfecMBhWMMV~2Fu8ReudIk~3D"
        )
    ]
}

enum DevicePatchService {
    static func apply(project: PatchProject) throws -> PatchTransactionReceipt {
        let bundleIDs = orderedBundleIdentifiers(in: project)
        return try withResolvedContainers(bundleIDs: bundleIDs) { roots in
            try PatchTransaction.apply(
                project: project,
                backupRoot: try PatchProjectLibrary.backupRootURL(),
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func inspectRestore(receipt: PatchTransactionReceipt) throws -> PatchRestoreInspection {
        let bundleIDs = try PatchTransaction.requiredBundleIdentifiers(for: receipt)
        return try withResolvedContainers(bundleIDs: bundleIDs) { roots in
            try PatchTransaction.inspectRestore(
                receipt: receipt,
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func restore(
        receipt: PatchTransactionReceipt,
        allowChangedTargets: Bool = false
    ) throws {
        let bundleIDs = try PatchTransaction.requiredBundleIdentifiers(for: receipt)
        try withResolvedContainers(bundleIDs: bundleIDs) { roots in
            try PatchTransaction.restore(
                receipt: receipt,
                allowChangedTargets: allowChangedTargets,
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func resetToAppliedState(
        receipt: PatchTransactionReceipt,
        project: PatchProject
    ) throws {
        let bundleIDs = try PatchTransaction.requiredBundleIdentifiers(for: receipt)
        try withResolvedContainers(bundleIDs: bundleIDs) { roots in
            try PatchTransaction.resetToAppliedState(
                receipt: receipt,
                fallbackProject: project,
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func latestReceipt(projectID: UUID) -> PatchTransactionReceipt? {
        guard let backupRoot = try? PatchProjectLibrary.backupRootURL() else { return nil }
        return PatchTransaction.latestReceipt(projectID: projectID, backupRoot: backupRoot)
    }

    private static func orderedBundleIdentifiers(in project: PatchProject) -> [String] {
        project.allBundleIdentifiers
    }

    private static func withResolvedContainers<T>(
        bundleIDs: [String],
        operation: ([String: URL]) throws -> T
    ) throws -> T {
        var roots: [String: URL] = [:]

        for bundleID in bundleIDs {
            guard let path = ContainerStore.resolveAppContainerPath(bundleID: bundleID),
                  ContainerStore.isApplicationContainerPath(path) else {
                throw PatchPackageError.targetAppUnavailable(bundleID)
            }
            roots[bundleID] = PatchPathValidator.canonicalFileURL(URL(fileURLWithPath: path, isDirectory: true))
        }
        return try operation(roots)
    }

    static func applyOriginalFiles(
        _ files: [BundledOriginalFile],
        activeProjectIDs: [UUID],
        fileManager: FileManager = .default
    ) throws {
        guard !files.isEmpty else { return }

        var payloads: [(file: BundledOriginalFile, data: Data)] = []
        for file in files {
            guard let url = file.bundleURL,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                throw PatchPackageError.invalidProject
            }
            payloads.append((file, data))
        }

        let bundleIDs = Array(Set(files.map(\.bundleID)))
        var roots: [String: URL] = [:]
        var grants: [Int64] = []
        defer {
            for handle in grants where handle >= 0 {
                bad_query_release(handle)
            }
        }

        for bundleID in bundleIDs {
            guard let path = ContainerStore.resolveAppContainerPath(bundleID: bundleID),
                  ContainerStore.isApplicationContainerPath(path) else {
                throw PatchPackageError.targetAppUnavailable(bundleID)
            }
            let grant = ContainerStore.grantContainerAccess(path)
            if grant >= 0 {
                grants.append(grant)
            }
            roots[bundleID] = PatchPathValidator.canonicalFileURL(URL(fileURLWithPath: path, isDirectory: true))
        }

        // Clear any active patch receipts targeting these paths so toggles stay consistent.
        let targetKeys = Set(files.map { $0.bundleID + "\0" + $0.relativePath })
        for projectID in activeProjectIDs {
            guard let receipt = latestReceipt(projectID: projectID) else { continue }
            let receiptTargets = (try? PatchTransaction.requiredBundleIdentifiers(for: receipt)) ?? []
            if !Set(receiptTargets).isDisjoint(with: bundleIDs),
               let journalData = try? Data(contentsOf: receipt.journalURL),
               let plist = try? PropertyListSerialization.propertyList(from: journalData, options: [], format: nil) as? [String: Any],
               let records = plist["records"] as? [[String: Any]] {
                let touchesTarget = records.contains { record in
                    guard let b = record["bundleID"] as? String,
                          let r = record["relativePath"] as? String else { return false }
                    return targetKeys.contains(b + "\0" + r)
                }
                if touchesTarget {
                    try? restore(receipt: receipt, allowChangedTargets: true)
                }
            }
        }

        for (file, data) in payloads {
            guard let root = roots[file.bundleID] else {
                throw PatchPackageError.targetAppUnavailable(file.bundleID)
            }
            let target = try PatchPathValidator.resolveContainedTargetURL(
                relativePath: file.relativePath,
                containerRoot: root
            )
            let parent = target.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: parent.path) {
                try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            if fileManager.fileExists(atPath: target.path) {
                let values = try target.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard values.isSymbolicLink != true, values.isDirectory != true else {
                    throw PatchPackageError.symbolicLinkUnsupported
                }
            }
            try writeOriginalAtomically(data, to: target, fileManager: fileManager)
        }
    }

    private static func writeOriginalAtomically(
        _ data: Data,
        to target: URL,
        fileManager: FileManager
    ) throws {
        let staging = target.deletingLastPathComponent()
            .appendingPathComponent(".3105-orig-\(UUID().uuidString)")
        var attributes: [FileAttributeKey: Any] = [:]
        if let current = try? fileManager.attributesOfItem(atPath: target.path) {
            if let permissions = current[.posixPermissions] { attributes[.posixPermissions] = permissions }
            if let protection = current[.protectionKey] { attributes[.protectionKey] = protection }
        }
        guard fileManager.createFile(atPath: staging.path, contents: data, attributes: attributes) else {
            throw PatchPackageError.applyFailed
        }
        defer { try? fileManager.removeItem(at: staging) }
        let handle = try FileHandle(forWritingTo: staging)
        try handle.synchronize()
        try handle.close()
        guard rename(staging.path, target.path) == 0 else {
            throw PatchPackageError.applyFailed
        }
    }
}
