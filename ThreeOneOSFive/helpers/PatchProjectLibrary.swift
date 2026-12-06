import Foundation

enum PatchLibraryCategory: String, CaseIterable, Identifiable {
    case aim
    case esp
    case modskin
    case menu

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aim: return "AIM"
        case .esp: return "ESP"
        case .modskin: return "MODSKIN"
        case .menu: return "MENU"
        }
    }

    var systemImage: String {
        switch self {
        case .aim: return "scope"
        case .esp: return "eye.fill"
        case .modskin: return "sparkles"
        case .menu: return "slider.horizontal.3"
        }
    }
}

enum BundledPatchCatalog {
    struct Entry {
        let category: PatchLibraryCategory
        let displayName: String
        let order: Int
    }

    private static let entriesByID: [UUID: Entry] = {
        let specs: [(String, PatchLibraryCategory, String)] = [
            // AIM
            ("C62B1B3D-5B63-470C-BEA4-4BD9C77F39C6", .aim, "CÂN CHECK R8 ANTENA"),
            ("96A023B2-24D8-4933-B143-87BBC0E3B42C", .aim, "CÂN CHECK R8"),
            ("BF164A61-4897-4459-B7B7-4FC3F1182539", .aim, "AIM HEAD"),
            ("233DAE36-3734-4E2B-8C66-C491B540B4B5", .aim, "AIM DRAG 85% ANTENA"),
            ("5A53E415-D850-4722-ADF3-1FAE7E73F9AB", .aim, "AIM NECK ANTENA"),
            ("C0CA95DF-CD18-4F4A-A3CD-56DA11324716", .aim, "AIM NECK"),
            ("DFC0AF84-76EF-49AF-9945-E8307FAE5C2B", .aim, "AIM DRAG"),
            ("F88B1A0A-E999-423E-88C3-220DF07F6F99", .aim, "AIM BODY"),

            // ESP
            ("855F300E-A213-45B6-8A14-D1EFA8D0F7AE", .esp, "ĐỊNH VỊ SÚNG KEO"),
            ("B8192D12-7013-4420-8073-794D00FB4200", .esp, "CHAMS NHÂN VẬT"),
            ("16A78656-EE0A-41F9-B0FA-5F9F44973BBE", .esp, "ANTENA ESP"),

            // MODSKIN
            ("7EEDB6F5-3FE1-458C-B3A1-E39D72815AAA", .modskin, "MODSKIN FFVN (1)"),
            ("4070AFA4-A4D2-4758-A7E6-6818FDCD0397", .modskin, "MODSKIN FFVN (2)"),
            ("20FF58CB-D69C-4714-AAC9-23AC249D5A30", .modskin, "MODSKIN FFVN (3)"),
            ("7E0CDA42-4019-4958-A15C-24DCE1751464", .modskin, "MODSKIN FFVN (4)"),
            ("83E9E9A7-67AC-4D87-823D-3778D897551E", .modskin, "MODSKIN FFVN (5)"),
            ("0A71E198-1556-44DE-8BAD-BA75E8BCEE26", .modskin, "MODSKIN ALOK (8)"),
            ("2C3DD07B-C506-41C5-9F61-7FEB5C7ECE0F", .modskin, "MODSKIN ALOK (9)"),
            ("7E064670-4867-4633-984C-BDFA2ECB0638", .modskin, "MODSKIN ALOK (10)"),
            ("F3D16303-DBF6-4C45-8CA2-8FCEB25C5F2E", .modskin, "MODSKIN ALOK (11)"),
            ("EA4C94C3-5138-43B9-BC0C-1224E51932AB", .modskin, "MODSKIN ALOK (12)"),
            ("D56CDD0E-4977-4A76-9123-9BF615D6FF00", .modskin, "MODSKIN ALOK (13)"),
            ("DE2D6B30-FF31-408C-A4ED-8291292880D1", .modskin, "MODSKIN ALOK (14)"),
            ("925050B3-F553-4FF4-B873-14714C818F23", .modskin, "MODSKIN ALOK (15)"),
            ("C406BBD2-CCE4-41A7-BECA-B30E2D2FF4EF", .modskin, "MODSKIN ALOK (16)"),
            ("91809AB9-2E8D-410C-877F-97F4CCC45CA4", .modskin, "MODSKIN ALOK (17)"),
            ("904F273C-EE41-4D64-9DE8-1529C169C793", .modskin, "MODSKIN ALOK (18)"),
            ("C9B1F6A4-8CF3-4953-BE76-417B3B67F14C", .modskin, "MODSKIN ALOK (19)")
        ]
        var result: [UUID: Entry] = [:]
        for (index, spec) in specs.enumerated() {
            if let uuid = UUID(uuidString: spec.0) {
                result[uuid] = Entry(category: spec.1, displayName: spec.2, order: index)
            }
        }
        return result
    }()

    static func entry(for packageID: UUID) -> Entry? {
        entriesByID[packageID]
    }

    static func category(for item: PatchLibraryItem) -> PatchLibraryCategory? {
        if let entry = entriesByID[item.id] {
            return entry.category
        }
        let haystack = (item.packageURL.deletingPathExtension().lastPathComponent + " " + (item.project?.name ?? ""))
            .lowercased()
        if haystack.contains("phucvn exe") || haystack.contains("menu") {
            return .menu
        }
        if haystack.contains("modskin") {
            return .modskin
        }
        if haystack.contains("aim") || haystack.contains("can_check") || haystack.contains("cân check") {
            return .aim
        }
        if haystack.contains("dinhvi") || haystack.contains("chams") || haystack.contains("antena") || haystack.contains("esp") {
            return .esp
        }
        return nil
    }
}

struct PatchLibraryItem: Identifiable {
    let summary: PatchPackageSummary
    var project: PatchProject?
    var contentKey: Data?
    var packageURL: URL
    let isAuthorCopy: Bool
    let origin: PatchPackageOrigin?

    var id: UUID { summary.packageID }
    var isLocked: Bool { project == nil }
    var isWorkspaceSchema: Bool {
        PatchPackageCodec.isWorkspaceSchemaVersion(summary.schemaVersion)
    }
    var category: PatchLibraryCategory? {
        BundledPatchCatalog.category(for: self)
    }
    func displayName(fallback: String) -> String {
        BundledPatchCatalog.entry(for: id)?.displayName ?? project?.name ?? fallback
    }
    var displayAuthor: String? {
        if BundledPatchCatalog.entry(for: id) != nil {
            return "PHUCVN"
        }
        guard let author = project?.author, !author.isEmpty else { return nil }
        return author
    }
    var canInspectContents: Bool {
        guard let project else { return false }
        return PatchProjectAccessPolicy.canInspectContents(
            project: project,
            isAuthorCopy: isAuthorCopy
        )
    }
    var workspaceURL: URL? {
        guard canInspectContents else { return nil }
        return PatchWorkspaceService.workspaceURL(projectID: id)
    }
}

struct PatchPasswordRequest: Identifiable {
    let summary: PatchPackageSummary
    let origin: PatchPackageOrigin?
    var id: UUID { summary.packageID }

    init(summary: PatchPackageSummary, origin: PatchPackageOrigin? = nil) {
        self.summary = summary
        self.origin = origin
    }
}

enum PatchProjectLibrary {
    private static let authorCopiesDirectoryName = ".AuthorCopies"
    private static let originsDirectoryName = ".Origins"
    private static let bundledSeededDirectoryName = ".BundledSeeded"
    private static let bundledPatchesSubdirectory = "BundledPatches"

    private struct CachedPackageEntry {
        let fileSize: Int?
        let modifiedAt: Date?
        let isAuthorCopy: Bool
        let item: PatchLibraryItem
    }

    private static let cacheLock = NSLock()
    private static var cachedPackagesByPath: [String: CachedPackageEntry] = [:]
    private static var hasSeededInSession = false

    static func packageRootURL(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = base.appendingPathComponent("PatchProjects", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func backupRootURL(fileManager: FileManager = .default) throws -> URL {
        let root = try packageRootURL(fileManager: fileManager)
            .appendingPathComponent("Backups", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func load(fileManager: FileManager = .default) -> [PatchLibraryItem] {
        seedBundledPackagesIfNeeded(fileManager: fileManager)
        guard let root = try? packageRootURL(fileManager: fileManager),
              let urls = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
              ) else { return [] }

        var byID: [UUID: PatchLibraryItem] = [:]
        var activePaths = Set<String>()
        for url in urls where url.pathExtension.lowercased() == "3105" {
            let path = url.path
            activePaths.insert(path)
            let resourceValues = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let fileSize = resourceValues?.fileSize
            let modifiedAt = resourceValues?.contentModificationDate

            if let cached = cachedItem(
                forPath: path,
                fileSize: fileSize,
                modifiedAt: modifiedAt,
                fileManager: fileManager
            ) {
                byID[cached.summary.packageID] = cached
                continue
            }

            do {
                let data = try readPackage(at: url)
                let summary = try PatchPackageCodec.inspect(data)
                let decoded: DecodedPatchPackage?
                if let contentKey = try PatchKeyStore.load(for: summary) {
                    decoded = try PatchPackageCodec.decode(data, contentKey: contentKey)
                } else if summary.isPasswordProtected {
                    decoded = nil
                } else {
                    decoded = try PatchPackageCodec.decode(data, password: nil)
                }
                let authorCopy = isAuthorCopy(
                    packageID: summary.packageID,
                    fileManager: fileManager
                )
                let item = PatchLibraryItem(
                    summary: summary,
                    project: decoded?.project,
                    contentKey: decoded?.contentKey,
                    packageURL: url,
                    isAuthorCopy: authorCopy,
                    origin: loadOrigin(
                        packageID: summary.packageID,
                        fileManager: fileManager
                    )
                )
                if item.isWorkspaceSchema, let project = decoded?.project {
                    if PatchProjectAccessPolicy.shouldMaterializeWorkspace(
                        project: project,
                        isAuthorCopy: authorCopy
                    ) {
                        do {
                            _ = try PatchWorkspaceService.ensureWorkspace(for: project)
                        } catch {
                            log("patch: workspace unavailable for \(project.id.uuidString)")
                        }
                    } else {
                        try? PatchWorkspaceService.deleteWorkspace(
                            projectID: project.id,
                            fileManager: fileManager
                        )
                    }
                }
                storeCachedItem(
                    item,
                    forPath: path,
                    fileSize: fileSize,
                    modifiedAt: modifiedAt,
                    isAuthorCopy: authorCopy
                )
                byID[summary.packageID] = item
            } catch {
                log("patch: skipped invalid local package \(url.lastPathComponent)")
            }
        }
        pruneCache(keepingPaths: activePaths)
        return byID.values.sorted { lhs, rhs in
            let lhsOrder = BundledPatchCatalog.entry(for: lhs.id)?.order
            let rhsOrder = BundledPatchCatalog.entry(for: rhs.id)?.order
            switch (lhsOrder, rhsOrder) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return (lhs.project?.updatedAt ?? .distantPast) > (rhs.project?.updatedAt ?? .distantPast)
            }
        }
    }

    static func readPackage(at url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isDirectory != true,
              values.isSymbolicLink != true,
              values.isRegularFile == true else {
            throw PatchPackageError.invalidProject
        }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    static func save(
        data: Data,
        projectName: String,
        existingURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let destination: URL
        if let existingURL {
            destination = existingURL
        } else {
            let root = try packageRootURL(fileManager: fileManager)
            destination = nextAvailablePackageURL(
                in: root,
                baseName: sanitizedFilename(projectName),
                fileManager: fileManager
            )
        }
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        invalidateCache(forPath: destination.path)
        return destination
    }

    static func markAsAuthorCopy(
        packageID: UUID,
        fileManager: FileManager = .default
    ) throws {
        let root = try authorCopiesRootURL(fileManager: fileManager)
        try Data().write(
            to: root.appendingPathComponent(packageID.uuidString),
            options: [.atomic, .completeFileProtection]
        )
    }

    static func isAuthorCopy(
        packageID: UUID,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let root = try? authorCopiesRootURL(fileManager: fileManager) else {
            return false
        }
        return fileManager.fileExists(
            atPath: root.appendingPathComponent(packageID.uuidString).path
        )
    }

    static func overlappingTargetPath(
        in project: PatchProject,
        excludingPackageID: UUID,
        fileManager: FileManager = .default
    ) -> String? {
        var occupied = Set<String>()
        for item in load(fileManager: fileManager) where item.id != excludingPackageID {
            guard let other = item.project else { continue }
            for rule in other.rules {
                occupied.insert(rule.bundleID + "\0" + rule.relativePath)
            }
        }
        for rule in project.rules {
            let key = rule.bundleID + "\0" + rule.relativePath
            if occupied.contains(key) {
                return rule.bundleID + "/" + rule.relativePath
            }
        }
        return nil
    }

    static func installImportedPackage(
        data: Data,
        decoded: DecodedPatchPackage,
        summary: PatchPackageSummary,
        existingURL: URL?,
        origin: PatchPackageOrigin? = nil,
        fileManager: FileManager = .default
    ) throws {
        let authorCopy = isAuthorCopy(
            packageID: summary.packageID,
            fileManager: fileManager
        )
        if let occupiedPath = overlappingTargetPath(
            in: decoded.project,
            excludingPackageID: summary.packageID,
            fileManager: fileManager
        ) {
            if decoded.project.isPrivate, !authorCopy {
                throw PatchPackageError.privateOperationFailed
            }
            throw PatchPackageError.targetOccupied(occupiedPath)
        }
        let previousData = try existingURL.map { try readPackage(at: $0) }
        let originURL = try originFileURL(
            packageID: summary.packageID,
            fileManager: fileManager
        )
        let previousOriginData = try? Data(contentsOf: originURL)
        var savedURL: URL?
        do {
            if let origin {
                try saveOrigin(origin, to: originURL)
            }
            savedURL = try save(
                data: data,
                projectName: decoded.project.name,
                existingURL: existingURL,
                fileManager: fileManager
            )
            if summary.schemaVersion >= 2 {
                if PatchProjectAccessPolicy.shouldMaterializeWorkspace(
                    project: decoded.project,
                    isAuthorCopy: authorCopy
                ) {
                    _ = try PatchWorkspaceService.replaceWorkspace(
                        with: decoded.project,
                        fileManager: fileManager
                    )
                } else {
                    try PatchWorkspaceService.deleteWorkspace(
                        projectID: decoded.project.id,
                        fileManager: fileManager
                    )
                }
            } else {
                try? PatchWorkspaceService.deleteWorkspace(
                    projectID: decoded.project.id,
                    fileManager: fileManager
                )
            }
        } catch {
            if let previousData, let existingURL {
                try? previousData.write(
                    to: existingURL,
                    options: [.atomic, .completeFileProtection]
                )
            } else if let savedURL, fileManager.fileExists(atPath: savedURL.path) {
                try? fileManager.removeItem(at: savedURL)
            }
            if let previousOriginData {
                try? previousOriginData.write(
                    to: originURL,
                    options: [.atomic, .completeFileProtection]
                )
            } else if origin != nil, fileManager.fileExists(atPath: originURL.path) {
                try? fileManager.removeItem(at: originURL)
            }
            throw error
        }
    }

    static func delete(_ item: PatchLibraryItem, fileManager: FileManager = .default) throws {
        let backupRoot = try backupRootURL(fileManager: fileManager)
        guard PatchTransaction.latestReceipt(
            projectID: item.id,
            backupRoot: backupRoot,
            fileManager: fileManager
        ) == nil else {
            throw PatchPackageError.activePatchCannotBeDeleted
        }
        if fileManager.fileExists(atPath: item.packageURL.path) {
            try fileManager.removeItem(at: item.packageURL)
        }
        invalidateCache(forPath: item.packageURL.path)
        try? PatchWorkspaceService.deleteWorkspace(projectID: item.id, fileManager: fileManager)
        try? PatchKeyStore.delete(for: item.summary)
        if let originURL = try? originFileURL(
            packageID: item.id,
            fileManager: fileManager
        ), fileManager.fileExists(atPath: originURL.path) {
            try? fileManager.removeItem(at: originURL)
        }
        if let marker = try? authorCopyMarkerURL(
            packageID: item.id,
            fileManager: fileManager
        ), fileManager.fileExists(atPath: marker.path) {
            try? fileManager.removeItem(at: marker)
        }
    }

    static func synchronizeWorkspace(
        item: PatchLibraryItem,
        fileManager: FileManager = .default
    ) throws -> PatchProject {
        guard item.isWorkspaceSchema,
              item.canInspectContents,
              let baseProject = item.project,
              let contentKey = item.contentKey else {
            throw PatchPackageError.invalidProject
        }
        let workspace = try PatchWorkspaceService.ensureWorkspace(
            for: baseProject,
            fileManager: fileManager
        )
        let project = try PatchWorkspaceService.snapshot(
            baseProject: baseProject,
            workspaceURL: workspace,
            fileManager: fileManager
        )
        let original = try readPackage(at: item.packageURL)
        let updated = try PatchPackageCodec.update(
            original,
            project: project,
            contentKey: contentKey,
            schemaVersion: PatchPackageCodec.latestSchemaVersion
        )
        _ = try save(
            data: updated,
            projectName: project.name,
            existingURL: item.packageURL,
            fileManager: fileManager
        )
        return project
    }

    /// Copies any `.3105` packages bundled inside the app into `PatchProjects` once per filename.
    static func seedBundledPackagesIfNeeded(fileManager: FileManager = .default) {
        if fileManager === FileManager.default {
            cacheLock.lock()
            let alreadySeeded = hasSeededInSession
            cacheLock.unlock()
            if alreadySeeded { return }
        }

        let bundledURLs = (
            Bundle.main.urls(forResourcesWithExtension: "3105", subdirectory: bundledPatchesSubdirectory) ?? []
        ) + (
            Bundle.main.urls(forResourcesWithExtension: "3105", subdirectory: nil) ?? []
        )
        guard !bundledURLs.isEmpty,
              let root = try? packageRootURL(fileManager: fileManager),
              let seededRoot = try? bundledSeededRootURL(fileManager: fileManager) else {
            return
        }

        var seenFilenames = Set<String>()
        var pendingURLs: [(url: URL, filename: String, markerURL: URL)] = []
        for bundledURL in bundledURLs {
            let filename = bundledURL.lastPathComponent
            guard seenFilenames.insert(filename).inserted else { continue }
            let markerURL = seededRoot.appendingPathComponent(filename)
            if !fileManager.fileExists(atPath: markerURL.path) {
                pendingURLs.append((bundledURL, filename, markerURL))
            }
        }

        guard !pendingURLs.isEmpty else {
            if fileManager === FileManager.default {
                cacheLock.lock()
                hasSeededInSession = true
                cacheLock.unlock()
            }
            return
        }

        var existingIDs = Set<UUID>()
        if let existingURLs = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) {
            for url in existingURLs where url.pathExtension.lowercased() == "3105" {
                if let data = try? readPackage(at: url),
                   let summary = try? PatchPackageCodec.inspect(data) {
                    existingIDs.insert(summary.packageID)
                }
            }
        }

        for entry in pendingURLs {
            do {
                let data = try readPackage(at: entry.url)
                let summary = try PatchPackageCodec.inspect(data)
                if !existingIDs.contains(summary.packageID) {
                    let rawBaseName = (entry.filename as NSString).deletingPathExtension
                    let destination = nextAvailablePackageURL(
                        in: root,
                        baseName: rawBaseName.isEmpty ? "Patch" : rawBaseName,
                        fileManager: fileManager
                    )
                    try data.write(to: destination, options: [.atomic, .completeFileProtection])
                    invalidateCache(forPath: destination.path)
                    existingIDs.insert(summary.packageID)
                }
                try Data().write(to: entry.markerURL, options: [.atomic, .completeFileProtection])
            } catch {
                log("patch: failed to seed bundled package \(entry.filename)")
            }
        }

        if fileManager === FileManager.default {
            cacheLock.lock()
            hasSeededInSession = true
            cacheLock.unlock()
        }
    }

    private static func cachedItem(
        forPath path: String,
        fileSize: Int?,
        modifiedAt: Date?,
        fileManager: FileManager
    ) -> PatchLibraryItem? {
        cacheLock.lock()
        let entry = cachedPackagesByPath[path]
        cacheLock.unlock()
        guard let entry,
              entry.fileSize == fileSize,
              entry.modifiedAt == modifiedAt else {
            return nil
        }
        let authorCopy = isAuthorCopy(packageID: entry.item.id, fileManager: fileManager)
        guard entry.isAuthorCopy == authorCopy else {
            return nil
        }
        if entry.item.isLocked, (try? PatchKeyStore.load(for: entry.item.summary)) != nil {
            return nil
        }
        return entry.item
    }

    private static func storeCachedItem(
        _ item: PatchLibraryItem,
        forPath path: String,
        fileSize: Int?,
        modifiedAt: Date?,
        isAuthorCopy: Bool
    ) {
        cacheLock.lock()
        cachedPackagesByPath[path] = CachedPackageEntry(
            fileSize: fileSize,
            modifiedAt: modifiedAt,
            isAuthorCopy: isAuthorCopy,
            item: item
        )
        cacheLock.unlock()
    }

    private static func invalidateCache(forPath path: String) {
        cacheLock.lock()
        cachedPackagesByPath.removeValue(forKey: path)
        cacheLock.unlock()
    }

    private static func pruneCache(keepingPaths activePaths: Set<String>) {
        cacheLock.lock()
        cachedPackagesByPath = cachedPackagesByPath.filter { activePaths.contains($0.key) }
        cacheLock.unlock()
    }

    private static func nextAvailablePackageURL(
        in root: URL,
        baseName: String,
        fileManager: FileManager
    ) -> URL {
        var candidate = root.appendingPathComponent(baseName).appendingPathExtension("3105")
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(baseName)-\(suffix)").appendingPathExtension("3105")
            suffix += 1
        }
        return candidate
    }

    private static func bundledSeededRootURL(
        fileManager: FileManager
    ) throws -> URL {
        let root = try packageRootURL(fileManager: fileManager)
            .appendingPathComponent(bundledSeededDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func sanitizedFilename(_ rawName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let scalars = rawName.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" }
        let result = String(scalars)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(80)
        return result.isEmpty ? "Patch" : String(result)
    }

    private static func authorCopiesRootURL(
        fileManager: FileManager
    ) throws -> URL {
        let root = try packageRootURL(fileManager: fileManager)
            .appendingPathComponent(authorCopiesDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func authorCopyMarkerURL(
        packageID: UUID,
        fileManager: FileManager
    ) throws -> URL {
        try authorCopiesRootURL(fileManager: fileManager)
            .appendingPathComponent(packageID.uuidString)
    }

    private static func originsRootURL(fileManager: FileManager) throws -> URL {
        let root = try packageRootURL(fileManager: fileManager)
            .appendingPathComponent(originsDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func originFileURL(
        packageID: UUID,
        fileManager: FileManager
    ) throws -> URL {
        try originsRootURL(fileManager: fileManager)
            .appendingPathComponent(packageID.uuidString)
            .appendingPathExtension("plist")
    }

    private static func loadOrigin(
        packageID: UUID,
        fileManager: FileManager
    ) -> PatchPackageOrigin? {
        guard let url = try? originFileURL(
            packageID: packageID,
            fileManager: fileManager
        ), let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? PropertyListDecoder().decode(PatchPackageOrigin.self, from: data)
    }

    private static func saveOrigin(
        _ origin: PatchPackageOrigin,
        to url: URL
    ) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(origin).write(
            to: url,
            options: [.atomic, .completeFileProtection]
        )
    }
}
