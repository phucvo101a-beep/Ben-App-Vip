import Foundation

enum PatchGameCategory: String, CaseIterable, Identifiable, Hashable {
    case ffvn
    case ffth
    case ffmax

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ffvn: return "FFVN"
        case .ffth: return "FFTH"
        case .ffmax: return "FFMAX"
        }
    }

    var systemImage: String {
        switch self {
        case .ffvn: return "gamecontroller.fill"
        case .ffth: return "globe.asia.australia.fill"
        case .ffmax: return "bolt.shield.fill"
        }
    }

    var targetBundleID: String {
        switch self {
        case .ffvn: return "com.garena.ffvn"
        case .ffth: return "com.dts.freefireth"
        case .ffmax: return "com.dts.freefiremax"
        }
    }

    var bundledSubdirectory: String {
        switch self {
        case .ffvn: return "BundledPatches"
        case .ffth: return "BundledPatches/FFTH"
        case .ffmax: return "BundledPatches/FFMAX"
        }
    }
}

enum PatchLibraryCategory: String, CaseIterable, Identifiable {
    case aim
    case esp
    case modskin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aim: return "AIM"
        case .esp: return "ESP"
        case .modskin: return "MODSKIN"
        }
    }

    var systemImage: String {
        switch self {
        case .aim: return "scope"
        case .esp: return "eye.fill"
        case .modskin: return "sparkles"
        }
    }
}

enum BundledPatchCatalog {
    struct Entry {
        let gameCategory: PatchGameCategory
        let category: PatchLibraryCategory
        let displayName: String
        let order: Int
    }

    private static let specs: [(String, PatchGameCategory, PatchLibraryCategory, String)] = [
        // FFVN — AIM (9 gói, bao gồm AIM BODY)
        ("C62B1B3D-5B63-470C-BEA4-4BD9C77F39C6", .ffvn, .aim, "CÂN CHECK R8 ANTENA"),
        ("96A023B2-24D8-4933-B143-87BBC0E3B42C", .ffvn, .aim, "CÂN CHECK R8"),
        ("4839D542-1456-40D7-92FA-E6806266B49B", .ffvn, .aim, "AIM HEAD ANTENA"),
        ("BF164A61-4897-4459-B7B7-4FC3F1182539", .ffvn, .aim, "AIM HEAD"),
        ("233DAE36-3734-4E2B-8C66-C491B540B4B5", .ffvn, .aim, "AIM DRAG 85% ANTENA"),
        ("5A53E415-D850-4722-ADF3-1FAE7E73F9AB", .ffvn, .aim, "AIM NECK ANTENA"),
        ("C0CA95DF-CD18-4F4A-A3CD-56DA11324716", .ffvn, .aim, "AIM NECK"),
        ("DFC0AF84-76EF-49AF-9945-E8307FAE5C2B", .ffvn, .aim, "AIM DRAG"),
        ("F88B1A0A-E999-423E-88C3-220DF07F6F99", .ffvn, .aim, "AIM BODY"),

        // FFVN — ESP (5 gói)
        ("855F300E-A213-45B6-8A14-D1EFA8D0F7AE", .ffvn, .esp, "ĐỊNH VỊ SÚNG KEO"),
        ("39FDB828-E615-4399-AAB7-7635CC4C8ED2", .ffvn, .esp, "CHAMS NHÂN VẬT"),
        ("D23D6C3D-100A-4620-A2FF-0E340A4D2739", .ffvn, .esp, "ĐỊNH VỊ QUẦN ÁO"),
        ("16A78656-EE0A-41F9-B0FA-5F9F44973BBE", .ffvn, .esp, "ANTENA ESP"),
        ("A7AEB1D1-EEB4-556E-9303-E9644C5A21F1", .ffvn, .esp, "BẦU TRỜI & BẢNG"),

        // FFVN — MODSKIN (17 gói)
        ("7EEDB6F5-3FE1-458C-B3A1-E39D72815AAA", .ffvn, .modskin, "MODSKIN FFVN (1)"),
        ("4070AFA4-A4D2-4758-A7E6-6818FDCD0397", .ffvn, .modskin, "MODSKIN FFVN (2)"),
        ("20FF58CB-D69C-4714-AAC9-23AC249D5A30", .ffvn, .modskin, "MODSKIN FFVN (3)"),
        ("7E0CDA42-4019-4958-A15C-24DCE1751464", .ffvn, .modskin, "MODSKIN FFVN (4)"),
        ("83E9E9A7-67AC-4D87-823D-3778D897551E", .ffvn, .modskin, "MODSKIN FFVN (5)"),
        ("0A71E198-1556-44DE-8BAD-BA75E8BCEE26", .ffvn, .modskin, "MODSKIN ALOK (8)"),
        ("2C3DD07B-C506-41C5-9F61-7FEB5C7ECE0F", .ffvn, .modskin, "MODSKIN ALOK (9)"),
        ("7E064670-4867-4633-984C-BDFA2ECB0638", .ffvn, .modskin, "MODSKIN ALOK (10)"),
        ("F3D16303-DBF6-4C45-8CA2-8FCEB25C5F2E", .ffvn, .modskin, "MODSKIN ALOK (11)"),
        ("EA4C94C3-5138-43B9-BC0C-1224E51932AB", .ffvn, .modskin, "MODSKIN ALOK (12)"),
        ("D56CDD0E-4977-4A76-9123-9BF615D6FF00", .ffvn, .modskin, "MODSKIN ALOK (13)"),
        ("DE2D6B30-FF31-408C-A4ED-8291292880D1", .ffvn, .modskin, "MODSKIN ALOK (14)"),
        ("925050B3-F553-4FF4-B873-14714C818F23", .ffvn, .modskin, "MODSKIN ALOK (15)"),
        ("C406BBD2-CCE4-41A7-BECA-B30E2D2FF4EF", .ffvn, .modskin, "MODSKIN ALOK (16)"),
        ("91809AB9-2E8D-410C-877F-97F4CCC45CA4", .ffvn, .modskin, "MODSKIN ALOK (17)"),
        ("904F273C-EE41-4D64-9DE8-1529C169C793", .ffvn, .modskin, "MODSKIN ALOK (18)"),
        ("C9B1F6A4-8CF3-4953-BE76-417B3B67F14C", .ffvn, .modskin, "MODSKIN ALOK (19)"),

        // FFTH — AIM (8 gói, không có AIM BODY)
        ("212204A3-9A78-43FD-87A3-93BC33D55F96", .ffth, .aim, "CÂN CHECK R8 ANTENA"),
        ("2A07BC72-FE72-4F1B-B283-B03317AB4904", .ffth, .aim, "CÂN CHECK R8"),
        ("122B35E9-CC33-493E-84ED-952CD5827604", .ffth, .aim, "AIM HEAD ANTENA"),
        ("FB26E750-A76E-49DC-9E3C-8E17818F5A2B", .ffth, .aim, "AIM HEAD"),
        ("0EC675D9-D87A-403C-9BBB-5473E8596CB9", .ffth, .aim, "AIM DRAG 85% ANTENA"),
        ("E8D0BCA9-7A53-44E6-8772-FB1BFE3DF1D1", .ffth, .aim, "AIM NECK ANTENA"),
        ("54333D1B-BEB7-4E29-96E5-B2FE32092737", .ffth, .aim, "AIM NECK"),
        ("744D15AD-DEB7-45D1-996F-E657A513D117", .ffth, .aim, "AIM DRAG"),

        // FFTH — ESP (4 gói)
        ("94E62592-83E7-4F75-BAB6-CD02E2B3147A", .ffth, .esp, "ĐỊNH VỊ SÚNG KEO"),
        ("7DEB131B-761D-4DC2-9563-9664249E8D70", .ffth, .esp, "CHAMS NHÂN VẬT"),
        ("805CE88A-0A16-4130-9052-95CEBC80C604", .ffth, .esp, "ĐỊNH VỊ QUẦN ÁO"),
        ("E3706C17-A1BB-4DB8-B99E-C957D0D28FED", .ffth, .esp, "ANTENA ESP"),

        // FFTH — MODSKIN (17 gói đồng bộ từ FFVN sang com.dts.freefireth)
        ("A5B34009-6310-5F9F-AD11-A20080A696D6", .ffth, .modskin, "MODSKIN FFTH (1)"),
        ("DA7FA2A9-304C-508B-83EF-596D975CC8AD", .ffth, .modskin, "MODSKIN FFTH (2)"),
        ("86BED71E-DB60-53D6-9163-FA228462B012", .ffth, .modskin, "MODSKIN FFTH (3)"),
        ("979569B5-9D53-52A5-B799-0AD1EC655E6E", .ffth, .modskin, "MODSKIN FFTH (4)"),
        ("56402E41-F5E6-5D0E-93F3-482C92B0F09A", .ffth, .modskin, "MODSKIN FFTH (5)"),
        ("A567A777-8947-5505-B32A-3A62D006C277", .ffth, .modskin, "MODSKIN ALOK (8)"),
        ("85028239-783D-5624-A7C6-60AFF48EFAC9", .ffth, .modskin, "MODSKIN ALOK (9)"),
        ("3376BE4C-BADB-5C18-BC9F-1E01B94D26BA", .ffth, .modskin, "MODSKIN ALOK (10)"),
        ("CF970984-EE3C-5119-9527-133D567A8BAF", .ffth, .modskin, "MODSKIN ALOK (11)"),
        ("3C67567C-4400-5E6C-AEA4-C1F37DDE4832", .ffth, .modskin, "MODSKIN ALOK (12)"),
        ("838AC786-8C8A-5A8B-A005-95E07A3D7358", .ffth, .modskin, "MODSKIN ALOK (13)"),
        ("8CCE69A9-D0F5-5466-B636-42B45A5F95F9", .ffth, .modskin, "MODSKIN ALOK (14)"),
        ("8CD38A73-90D3-556B-B718-DE3FDBBA5549", .ffth, .modskin, "MODSKIN ALOK (15)"),
        ("E2B84EB0-7C05-58FF-82C6-B0E449F6E332", .ffth, .modskin, "MODSKIN ALOK (16)"),
        ("90815D96-35A7-5059-9938-0679D6903A2B", .ffth, .modskin, "MODSKIN ALOK (17)"),
        ("D192B421-1A3B-5E5E-8140-699C468865D8", .ffth, .modskin, "MODSKIN ALOK (18)"),
        ("66903CD6-0C51-5929-89F6-10444822DFFD", .ffth, .modskin, "MODSKIN ALOK (19)"),

        // FFMAX — AIM (8 gói từ filegocffm, không có AIM BODY)
        ("D60DFF28-7810-4B39-9B16-5AC40E81CD33", .ffmax, .aim, "CÂN CHECK R8 ANTENA"),
        ("BF8471CF-4095-486E-9E40-E5640272EE1D", .ffmax, .aim, "CÂN CHECK R8"),
        ("78CF0D79-D7BF-4965-91B6-846437DCD4CD", .ffmax, .aim, "AIM HEAD ANTENA"),
        ("94895017-EFFC-4C63-8911-B6F977B6DE5B", .ffmax, .aim, "AIM HEAD"),
        ("90CDE3CA-5987-49CD-B2FB-E23E75D1F367", .ffmax, .aim, "AIM DRAG 85% ANTENA"),
        ("8AEDA114-2504-4038-AA80-9D4B9B891CD2", .ffmax, .aim, "AIM NECK ANTENA"),
        ("9DAACE07-BE1B-480B-97FD-BA0D336747C3", .ffmax, .aim, "AIM NECK"),
        ("6A5C8F00-7119-4C60-A1D4-D8FACEE7B612", .ffmax, .aim, "AIM DRAG"),

        // FFMAX — ESP (4 gói từ filegocffm)
        ("9EA99337-AF8C-4019-9AF8-79E21E315035", .ffmax, .esp, "ĐỊNH VỊ SÚNG KEO"),
        ("A9E27032-CF08-42E7-8DDC-6641798303A7", .ffmax, .esp, "CHAMS NHÂN VẬT"),
        ("9E9420B4-8CE1-4E96-9EE9-98671FD598A8", .ffmax, .esp, "ĐỊNH VỊ QUẦN ÁO"),
        ("BC8CA3DE-E85F-4C34-8CC1-44CA0048ACC1", .ffmax, .esp, "ANTENA ESP"),

        // FFMAX — MODSKIN (14 gói từ filegocffm)
        ("012A8D63-7479-4E40-ACEC-4F5F5BFE173E", .ffmax, .modskin, "MODSKIN ALOK"),
        ("D71C774E-B130-4CEA-93B6-1F0DCAD584AA", .ffmax, .modskin, "MODSKIN ALOK (1)"),
        ("736435DF-F4C2-4C8B-97F1-58D5CE2AC44D", .ffmax, .modskin, "MODSKIN ALOK (2)"),
        ("6F0F72A8-6260-4167-BC61-EC62FDD0D382", .ffmax, .modskin, "MODSKIN ALOK (3)"),
        ("378A55D6-EBBD-442D-85E4-86A7F4EE42DE", .ffmax, .modskin, "MODSKIN ALOK (4)"),
        ("8BD92B67-3BB2-4679-AF13-817EAC0E6B7F", .ffmax, .modskin, "MODSKIN ALOK (5)"),
        ("E606A251-2AA3-41E3-91AD-8D74396937FD", .ffmax, .modskin, "MODSKIN ALOK (6)"),
        ("423F0CE8-ACC5-4411-A96D-C0DFED98BD2A", .ffmax, .modskin, "MODSKIN ALOK (7)"),
        ("0F551E77-390C-4CCD-909C-76FC85ED5F72", .ffmax, .modskin, "MODSKIN ALOK (8)"),
        ("1F403FAE-CF00-4D39-B498-CA99484C0398", .ffmax, .modskin, "MODSKIN ALOK (9)"),
        ("A83CCEBA-13C1-45BF-A942-E7758AC59365", .ffmax, .modskin, "MODSKIN ALOK (10)"),
        ("2CE64FD8-DF93-488D-B3ED-FF36764FEF56", .ffmax, .modskin, "MODSKIN ALOK (11)"),
        ("703D0F11-7DEC-403D-9448-E8D436A53443", .ffmax, .modskin, "MODSKIN ALOK (12)"),
        ("C8293857-33B6-4E70-B5E8-98336213B185", .ffmax, .modskin, "MODSKIN ALOK (13)")
    ]

    static let retiredBundledIDs: Set<UUID> = {
        let oldStrings = [
            "213B10A8-8F0C-4BAB-8614-47181E823144",
            "A2BDF180-601A-4BAF-99F7-1353C3C98EC9",
            "BB5F8386-E13D-40C9-B193-0BE7F207A01C",
            "D67D1053-FC45-4D6E-BE7E-807CED58942F",
            "B64D788F-8138-4044-85C3-720A1298C3A0",
            "5B3136F1-C30B-4791-A033-0D22081BFA36",
            "DBB4B35B-84A4-46B9-8C51-B530A3B5A66C",
            "36428EBB-1C3F-4E67-9703-16C9A63DEDC7",
            "95981D93-AB60-4790-B822-46DBF3CD1060",
            "1348CA81-A252-4D53-92CB-D7807B0AF4A0",
            "A88DFEF4-BC11-48BF-963C-1971A788C520",
            "01D4D010-F82C-40E4-A8CA-ADBAB3CB9E0B",
            "B8192D12-7013-4420-8073-794D00FB4200",
            "0CFA6903-CF34-4FD6-B7D4-CDE12291C5D4"
        ]
        return Set(oldStrings.compactMap { UUID(uuidString: $0) })
    }()

    private static let entriesByID: [UUID: Entry] = {
        var result: [UUID: Entry] = [:]
        for (index, spec) in specs.enumerated() {
            if let uuid = UUID(uuidString: spec.0) {
                result[uuid] = Entry(
                    gameCategory: spec.1,
                    category: spec.2,
                    displayName: spec.3,
                    order: index
                )
            }
        }
        return result
    }()

    private static let bundledCounts: [PatchGameCategory: Int] = {
        var counts: [PatchGameCategory: Int] = [:]
        for spec in specs {
            counts[spec.1, default: 0] += 1
        }
        return counts
    }()

    static func bundledCount(for gameCategory: PatchGameCategory) -> Int {
        bundledCounts[gameCategory] ?? 0
    }

    static func entry(for packageID: UUID) -> Entry? {
        entriesByID[packageID]
    }

    static func gameCategory(for item: PatchLibraryItem) -> PatchGameCategory {
        if let entry = entriesByID[item.id] {
            return entry.gameCategory
        }
        if let bundleIDs = item.project?.allBundleIdentifiers {
            if bundleIDs.contains("com.dts.freefireth") {
                return .ffth
            }
            if bundleIDs.contains("com.dts.freefiremax") {
                return .ffmax
            }
            if bundleIDs.contains("com.garena.ffvn") {
                return .ffvn
            }
        }
        let haystack = (item.packageURL.deletingPathExtension().lastPathComponent + " " + (item.project?.name ?? ""))
            .lowercased()
        if haystack.contains("ff_thuong") || haystack.contains("ff thường") || haystack.contains("ffth") {
            return .ffth
        }
        if haystack.contains("ff_max") || haystack.contains("ff max") || haystack.contains("ffmax") {
            return .ffmax
        }
        return .ffvn
    }

    static func category(for item: PatchLibraryItem) -> PatchLibraryCategory? {
        if let entry = entriesByID[item.id] {
            return entry.category
        }
        let haystack = (item.packageURL.deletingPathExtension().lastPathComponent + " " + (item.project?.name ?? ""))
            .lowercased()
        if haystack.contains("modskin") {
            return .modskin
        }
        if haystack.contains("aim") || haystack.contains("can_check") || haystack.contains("cân check") {
            return .aim
        }
        if haystack.contains("dinhvi") || haystack.contains("định vị") || haystack.contains("chams") || haystack.contains("antena") || haystack.contains("esp") {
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
    var gameCategory: PatchGameCategory {
        if let remote = RemotePatchCatalog.entry(for: id),
           let parsed = PatchGameCategory(rawValue: remote.gameCategory) {
            return parsed
        }
        if let entry = BundledPatchCatalog.entry(for: id) {
            return entry.gameCategory
        }
        return BundledPatchCatalog.gameCategory(for: self)
    }
    var category: PatchLibraryCategory? {
        if let remote = RemotePatchCatalog.entry(for: id),
           let parsed = PatchLibraryCategory(rawValue: remote.category) {
            return parsed
        }
        if let entry = BundledPatchCatalog.entry(for: id) {
            return entry.category
        }
        return BundledPatchCatalog.category(for: self)
    }
    func displayName(fallback: String) -> String {
        RemotePatchCatalog.entry(for: id)?.displayName
            ?? BundledPatchCatalog.entry(for: id)?.displayName
            ?? project?.name
            ?? fallback
    }
    func displayName(fallback: String, language: AppLanguage) -> String {
        PatchNameLocalizer.localize(displayName(fallback: fallback), language: language)
    }
    var displayAuthor: String? {
        if let remoteAuthor = RemotePatchCatalog.entry(for: id)?.author, !remoteAuthor.isEmpty {
            return remoteAuthor
        }
        if BundledPatchCatalog.entry(for: id) != nil {
            return "BEN APP VIP"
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
    private static var seededGameCategoriesInSession = Set<PatchGameCategory>()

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

    static func load(
        seeding gameCategory: PatchGameCategory = .ffvn,
        fileManager: FileManager = .default
    ) -> [PatchLibraryItem] {
        seedBundledPackagesIfNeeded(for: gameCategory, fileManager: fileManager)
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
        allowOverlappingTargets: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        let authorCopy = isAuthorCopy(
            packageID: summary.packageID,
            fileManager: fileManager
        )
        if !allowOverlappingTargets,
           let occupiedPath = overlappingTargetPath(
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
        if let receipt = PatchTransaction.latestReceipt(
            projectID: item.id,
            backupRoot: backupRoot,
            fileManager: fileManager
        ) {
            if fileManager === FileManager.default {
                do {
                    try DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
                } catch {
                    let receiptBackupDir = backupRoot.appendingPathComponent(item.id.uuidString, isDirectory: true)
                    if fileManager.fileExists(atPath: receiptBackupDir.path) {
                        try? fileManager.removeItem(at: receiptBackupDir)
                    }
                }
            } else {
                throw PatchPackageError.activePatchCannotBeDeleted
            }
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

    /// Copies `.3105` packages for the requested game category into `PatchProjects` once per filename.
    static func seedBundledPackagesIfNeeded(
        for gameCategory: PatchGameCategory = .ffvn,
        fileManager: FileManager = .default
    ) {
        if fileManager === FileManager.default {
            cacheLock.lock()
            let alreadySeeded = seededGameCategoriesInSession.contains(gameCategory)
            cacheLock.unlock()
            if alreadySeeded { return }
        }

        let bundledURLs: [URL]
        switch gameCategory {
        case .ffvn:
            bundledURLs = (
                Bundle.main.urls(forResourcesWithExtension: "3105", subdirectory: bundledPatchesSubdirectory) ?? []
            ) + (
                Bundle.main.urls(forResourcesWithExtension: "3105", subdirectory: "BundledPatches/FFVN") ?? []
            ) + (
                Bundle.main.urls(forResourcesWithExtension: "3105", subdirectory: nil) ?? []
            )
        case .ffth, .ffmax:
            bundledURLs = Bundle.main.urls(
                forResourcesWithExtension: "3105",
                subdirectory: gameCategory.bundledSubdirectory
            ) ?? []
        }
        guard !bundledURLs.isEmpty,
              let root = try? packageRootURL(fileManager: fileManager),
              let seededRoot = try? bundledSeededRootURL(fileManager: fileManager) else {
            return
        }

        let removedFilenames = RemotePatchCatalog.removedBundledFilenames()
        let removeAllBundled = removedFilenames.contains("__ALL__")
        var seenFilenames = Set<String>()
        var pendingURLs: [(url: URL, filename: String, markerURL: URL, data: Data, summary: PatchPackageSummary)] = []
        for bundledURL in bundledURLs {
            let filename = bundledURL.lastPathComponent
            guard seenFilenames.insert(filename).inserted else { continue }
            if removeAllBundled || removedFilenames.contains(filename) {
                continue
            }
            let markerURL = seededRoot.appendingPathComponent(filename)
            let markerExists = fileManager.fileExists(atPath: markerURL.path)
            guard let data = try? readPackage(at: bundledURL),
                  let summary = try? PatchPackageCodec.inspect(data) else {
                continue
            }
            if markerExists {
                let recordedText = (try? String(contentsOf: markerURL, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if UUID(uuidString: recordedText) == summary.packageID {
                    continue
                }
            }
            pendingURLs.append((bundledURL, filename, markerURL, data, summary))
        }

        guard !pendingURLs.isEmpty else {
            if fileManager === FileManager.default {
                cacheLock.lock()
                seededGameCategoriesInSession.insert(gameCategory)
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
                    if BundledPatchCatalog.retiredBundledIDs.contains(summary.packageID) {
                        try? fileManager.removeItem(at: url)
                        invalidateCache(forPath: url.path)
                    } else {
                        existingIDs.insert(summary.packageID)
                    }
                }
            }
        }

        for entry in pendingURLs {
            do {
                if !existingIDs.contains(entry.summary.packageID) {
                    let rawBaseName = (entry.filename as NSString).deletingPathExtension
                    let destination = nextAvailablePackageURL(
                        in: root,
                        baseName: rawBaseName.isEmpty ? "Patch" : rawBaseName,
                        fileManager: fileManager
                    )
                    try entry.data.write(to: destination, options: [.atomic, .completeFileProtection])
                    invalidateCache(forPath: destination.path)
                    existingIDs.insert(entry.summary.packageID)
                }
                let markerData = Data(entry.summary.packageID.uuidString.utf8)
                try markerData.write(to: entry.markerURL, options: [.atomic, .completeFileProtection])
            } catch {
                log("patch: failed to seed bundled package \(entry.filename)")
            }
        }

        if fileManager === FileManager.default {
            cacheLock.lock()
            seededGameCategoriesInSession.insert(gameCategory)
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

    static func resetBundledSeedSession() {
        cacheLock.lock()
        seededGameCategoriesInSession.removeAll()
        cacheLock.unlock()
    }

    static func clearBundledSeedMarker(forFilename filename: String, fileManager: FileManager = .default) {
        let clean = URL(fileURLWithPath: filename).lastPathComponent
        guard !clean.isEmpty,
              let seededRoot = try? bundledSeededRootURL(fileManager: fileManager) else {
            return
        }
        let markerURL = seededRoot.appendingPathComponent(clean)
        if fileManager.fileExists(atPath: markerURL.path) {
            try? fileManager.removeItem(at: markerURL)
        }
    }

    static func bundledPackageID(forFilename filename: String, fileManager: FileManager = .default) -> UUID? {
        let clean = URL(fileURLWithPath: filename).lastPathComponent
        guard !clean.isEmpty else { return nil }
        if let seededRoot = try? bundledSeededRootURL(fileManager: fileManager) {
            let markerURL = seededRoot.appendingPathComponent(clean)
            if let text = try? String(contentsOf: markerURL, encoding: .utf8) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let uuid = UUID(uuidString: trimmed) {
                    return uuid
                }
            }
        }
        let subdirs: [String?] = [bundledPatchesSubdirectory, "BundledPatches/FFVN", "BundledPatches/FFTH", "BundledPatches/FFMAX", nil]
        for subdir in subdirs {
            if let url = Bundle.main.url(forResource: clean, withExtension: nil, subdirectory: subdir),
               let data = try? readPackage(at: url),
               let summary = try? PatchPackageCodec.inspect(data) {
                return summary.packageID
            }
        }
        return nil
    }
}

enum PatchNameLocalizer {
    private static let englishRules: [(String, String)] = [
        ("CÂN CHECK R8 ANTENA", "BALANCED CHECK R8 ANTENNA"),
        ("CAN CHECK R8 ANTENA", "BALANCED CHECK R8 ANTENNA"),
        ("CÂN CHECK R8", "BALANCED CHECK R8"),
        ("CAN CHECK R8", "BALANCED CHECK R8"),
        ("CÂN CHECK", "BALANCED CHECK"),
        ("AIM DRAG 85% ANTENA", "AIM DRAG 85% ANTENNA"),
        ("AIM HEAD ANTENA", "AIM HEAD ANTENNA"),
        ("AIM NECK ANTENA", "AIM NECK ANTENNA"),
        ("ĐỊNH VỊ SÚNG KEO", "GUN & GLOOWALL ESP"),
        ("DINH VI SUNG KEO", "GUN & GLOOWALL ESP"),
        ("DINHVI SUNG KEO", "GUN & GLOOWALL ESP"),
        ("CHAMS NHÂN VẬT", "CHARACTER CHAMS"),
        ("CHAMS NHAN VAT", "CHARACTER CHAMS"),
        ("ĐỊNH VỊ QUẦN ÁO", "OUTFIT ESP"),
        ("DINH VI QUAN AO", "OUTFIT ESP"),
        ("ANTENA ESP", "ANTENNA ESP"),
        ("BẦU TRỜI & BẢNG", "SKY & SIGNBOARD"),
        ("BAU TROI & BANG", "SKY & SIGNBOARD"),
        ("XUYÊN TƯỜNG", "WALLHACK"),
        ("KHÔNG GIẬT", "NO RECOIL"),
        ("NHÂN VẬT", "CHARACTER"),
        ("QUẦN ÁO", "OUTFIT"),
        ("SÚNG KEO", "GUN & GLOOWALL"),
        ("BẦU TRỜI", "SKY"),
        ("CẬP NHẬT", "UPDATED"),
        ("BẢN MỚI", "NEW VER"),
        ("ĐỊNH VỊ", "ESP"),
        ("DINHVI", "ESP"),
        ("MODSKIN", "MOD SKIN"),
        ("ANTENA", "ANTENNA"),
        ("SÚNG", "GUN"),
        ("BẢNG", "SIGNBOARD"),
        ("NHẸ", "LIGHT"),
        ("MẠNH", "STRONG"),
        ("SIÊU", "ULTRA"),
        ("KEO", "GLOOWALL")
    ]

    private static let koreanRules: [(String, String)] = [
        ("CÂN CHECK R8 ANTENA", "밸런스 체크 R8 안테나"),
        ("CAN CHECK R8 ANTENA", "밸런스 체크 R8 안테나"),
        ("CÂN CHECK R8", "밸런스 체크 R8"),
        ("CAN CHECK R8", "밸런스 체크 R8"),
        ("CÂN CHECK", "밸런스 체크"),
        ("AIM DRAG 85% ANTENA", "에임 드래그 85% 안테나"),
        ("AIM HEAD ANTENA", "에임 헤드 안테나"),
        ("AIM NECK ANTENA", "에임 넥 안테나"),
        ("AIM HEAD", "에임 헤드"),
        ("AIM NECK", "에임 넥"),
        ("AIM DRAG", "에임 드래그"),
        ("AIM BODY", "에임 바디"),
        ("ĐỊNH VỊ SÚNG KEO", "총기 · 글루월 위치"),
        ("DINH VI SUNG KEO", "총기 · 글루월 위치"),
        ("DINHVI SUNG KEO", "총기 · 글루월 위치"),
        ("CHAMS NHÂN VẬT", "캐릭터 참스"),
        ("CHAMS NHAN VAT", "캐릭터 참스"),
        ("ĐỊNH VỊ QUẦN ÁO", "의상 위치 ESP"),
        ("DINH VI QUAN AO", "의상 위치 ESP"),
        ("ANTENA ESP", "안테나 ESP"),
        ("BẦU TRỜI & BẢNG", "하늘 & 표지판"),
        ("BAU TROI & BANG", "하늘 & 표지판"),
        ("MOD SKIN", "모드스킨"),
        ("MODSKIN", "모드스킨"),
        ("XUYÊN TƯỜNG", "월핵"),
        ("KHÔNG GIẬT", "무반동"),
        ("NHÂN VẬT", "캐릭터"),
        ("QUẦN ÁO", "의상"),
        ("SÚNG KEO", "총기 · 글루월"),
        ("BẦU TRỜI", "하늘"),
        ("CẬP NHẬT", "업데이트"),
        ("BẢN MỚI", "신버전"),
        ("ĐỊNH VỊ", "위치 ESP"),
        ("DINHVI", "위치 ESP"),
        ("ANTENNA", "안테나"),
        ("ANTENA", "안테나"),
        ("CHAMS", "참스"),
        ("HEAD", "헤드"),
        ("NECK", "넥"),
        ("BODY", "바디"),
        ("DRAG", "드래그"),
        ("AIM", "에임"),
        ("ALOK", "알록"),
        ("SÚNG", "총기"),
        ("BẢNG", "표지판"),
        ("ĐẦU", "헤드"),
        ("CỔ", "넥"),
        ("THÂN", "바디"),
        ("NHẸ", "라이트"),
        ("MẠNH", "강력"),
        ("SIÊU", "울트라"),
        ("KEO", "글루월")
    ]

    private static let vietnameseRules: [(String, String)] = [
        ("DINHVI SUNG KEO", "ĐỊNH VỊ SÚNG KEO"),
        ("DINH VI SUNG KEO", "ĐỊNH VỊ SÚNG KEO"),
        ("DINH VI QUAN AO", "ĐỊNH VỊ QUẦN ÁO"),
        ("CHAMS NHAN VAT", "CHAMS NHÂN VẬT"),
        ("BAU TROI & BANG", "BẦU TRỜI & BẢNG"),
        ("CAN CHECK R8", "CÂN CHECK R8"),
        ("CHARACTER CHAMS", "CHAMS NHÂN VẬT"),
        ("ANTENNA", "ANTENA")
    ]

    static func localize(_ rawName: String, language: AppLanguage) -> String {
        var result = rawName
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return rawName }

        let rules: [(String, String)]
        switch language {
        case .english:
            rules = englishRules
        case .korean:
            rules = koreanRules
        case .vietnamese:
            rules = vietnameseRules
        }

        for (source, replacement) in rules {
            result = result.replacingOccurrences(
                of: source,
                with: replacement,
                options: [.caseInsensitive]
            )
        }
        return result
    }
}
