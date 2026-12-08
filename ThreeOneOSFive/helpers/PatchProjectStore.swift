import Foundation

struct PatchStoreAlert: Identifiable {
    let id = UUID()
    let titleKey: String
    let messageKey: String
    var messageArgument: String?
    var rawMessage: String?

    init(
        titleKey: String,
        messageKey: String = "",
        messageArgument: String? = nil,
        rawMessage: String? = nil
    ) {
        self.titleKey = titleKey
        self.messageKey = messageKey
        self.messageArgument = messageArgument
        self.rawMessage = rawMessage
    }

    func message(language: AppLanguage) -> String {
        if let rawMessage, !rawMessage.isEmpty {
            return rawMessage
        }
        if let messageArgument {
            return language.text(messageKey, messageArgument)
        }
        return language.text(messageKey)
    }
}

struct PendingForceRestore: Identifiable {
    let id = UUID()
    let projectID: UUID
    let projectName: String
    let isPrivate: Bool
    let isAuthorCopy: Bool
    let receipt: PatchTransactionReceipt
    let changedPaths: [String]

    func message(language: AppLanguage) -> String {
        guard !isPrivate || isAuthorCopy else {
            return language.text(
                "patch.restore_changed_private_message",
                Int64(changedPaths.count)
            )
        }
        var visiblePaths = changedPaths.prefix(5).joined(separator: "\n")
        if changedPaths.count > 5 {
            visiblePaths += "\n…"
        }
        return language.text(
            "patch.restore_changed_message",
            Int64(changedPaths.count),
            visiblePaths
        )
    }
}

@MainActor
final class PatchProjectStore: ObservableObject {
    @Published private(set) var items: [PatchLibraryItem] = []
    @Published private(set) var activeProjectIDs: Set<UUID> = []
    @Published private(set) var togglingProjectIDs: Set<UUID> = []
    @Published private(set) var applyingOriginalFileIDs: Set<String> = []
    @Published private(set) var loadingGameCategories: Set<PatchGameCategory> = []
    @Published private(set) var loadedGameCategories: Set<PatchGameCategory> = []
    @Published private(set) var isBusy = false
    @Published private(set) var isSyncingRemote = false
    @Published var passwordRequest: PatchPasswordRequest?
    @Published var pendingForceRestore: PendingForceRestore?
    @Published var alert: PatchStoreAlert?
    @Published var unlockErrorKey: String?

    private struct PendingUnlock {
        let data: Data
        let summary: PatchPackageSummary
        let existingURL: URL?
        let origin: PatchPackageOrigin?
    }

    private var pendingUnlock: PendingUnlock?
    private var reloadGeneration = 0
    private var lastRemoteSyncAt: Date = .distantPast

    init() {
        isBusy = true
        reloadGeneration += 1
        let generation = reloadGeneration
        Task.detached(priority: .userInitiated) { [weak self] in
            let loadedItems = PatchProjectLibrary.load(seeding: .ffvn)
            let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
            await self?.finishInitialLoad(loadedItems, activeIDs: activeIDs, generation: generation)
        }
    }

    func reload() {
        reloadGeneration += 1
        let generation = reloadGeneration
        let seededCategories = loadedGameCategories.isEmpty ? [.ffvn] : Array(loadedGameCategories)
        Task.detached(priority: .userInitiated) { [weak self] in
            var loadedItems: [PatchLibraryItem] = []
            for category in seededCategories {
                loadedItems = PatchProjectLibrary.load(seeding: category)
            }
            let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
            await self?.applyReload(loadedItems, activeIDs: activeIDs, generation: generation)
        }
    }

    func syncRemotePatches(
        apiHost: String,
        deviceFP: String,
        licenseKey: String,
        force: Bool = false,
        showFeedback: Bool = false
    ) {
        guard !isSyncingRemote else { return }
        if !force, Date().timeIntervalSince(lastRemoteSyncAt) < 20 {
            return
        }
        isSyncingRemote = true
        lastRemoteSyncAt = Date()
        let currentItems = items
        let seededCategories = loadedGameCategories.isEmpty ? [.ffvn] : Array(loadedGameCategories)

        Task.detached(priority: .utility) { [weak self] in
            do {
                let outcome = try await RemotePatchSyncService.sync(
                    apiHost: apiHost,
                    deviceFP: deviceFP,
                    licenseKey: licenseKey,
                    existingItems: currentItems
                )
                var loadedItems: [PatchLibraryItem] = []
                for category in seededCategories {
                    loadedItems = PatchProjectLibrary.load(seeding: category)
                }
                let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
                await self?.finishRemoteSync(
                    loadedItems: loadedItems,
                    activeIDs: activeIDs,
                    outcome: outcome,
                    showFeedback: showFeedback
                )
            } catch {
                log("remote_patch: sync failed: \(error.localizedDescription)")
                await self?.failRemoteSync(showFeedback: showFeedback)
            }
        }
    }

    private func finishRemoteSync(
        loadedItems: [PatchLibraryItem],
        activeIDs: Set<UUID>,
        outcome: RemotePatchSyncOutcome,
        showFeedback: Bool
    ) {
        isSyncingRemote = false
        reloadGeneration += 1
        items = loadedItems
        activeProjectIDs = activeIDs
        if showFeedback {
            if outcome.hasLibraryChanges {
                let changeTotal = outcome.downloadedCount + outcome.autoAppliedCount + outcome.removedCount + outcome.restoredBundledCount
                alert = PatchStoreAlert(
                    titleKey: "common.done",
                    messageKey: "patch.remote_synced_message",
                    messageArgument: "\(changeTotal)"
                )
            } else {
                alert = PatchStoreAlert(
                    titleKey: "common.done",
                    messageKey: "patch.remote_up_to_date"
                )
            }
        }
    }

    private func failRemoteSync(showFeedback: Bool) {
        isSyncingRemote = false
        if showFeedback {
            present(.remoteImportFailed)
        }
    }

    func isLoadingGameCategory(_ category: PatchGameCategory) -> Bool {
        loadingGameCategories.contains(category)
    }

    func hasLoadedGameCategory(_ category: PatchGameCategory) -> Bool {
        loadedGameCategories.contains(category)
    }

    func loadBundledCategory(_ category: PatchGameCategory) {
        guard !loadedGameCategories.contains(category),
              !loadingGameCategories.contains(category) else {
            return
        }
        loadingGameCategories.insert(category)
        reloadGeneration += 1
        let generation = reloadGeneration
        Task.detached(priority: .userInitiated) { [weak self] in
            let loadedItems = PatchProjectLibrary.load(seeding: category)
            let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
            await self?.finishCategoryLoad(
                category,
                items: loadedItems,
                activeIDs: activeIDs,
                generation: generation
            )
        }
    }

    func isApplied(_ projectID: UUID) -> Bool {
        activeProjectIDs.contains(projectID)
    }

    func isToggling(_ projectID: UUID) -> Bool {
        togglingProjectIDs.contains(projectID)
    }

    func isApplyingOriginalFile(_ fileID: String) -> Bool {
        applyingOriginalFileIDs.contains(fileID)
    }

    var isApplyingAnyOriginalFile: Bool {
        !applyingOriginalFileIDs.isEmpty
    }

    func applyOriginalFile(_ file: BundledOriginalFile) {
        applyOriginalFiles([file])
    }

    func applyAllOriginalFiles(for gameCategory: PatchGameCategory = .ffvn) {
        applyOriginalFiles(BundledOriginalFile.files(for: gameCategory))
    }

    private func applyOriginalFiles(_ files: [BundledOriginalFile]) {
        let ids = Set(files.map(\.id))
        guard applyingOriginalFileIDs.isDisjoint(with: ids) else { return }
        applyingOriginalFileIDs.formUnion(ids)
        let currentItems = items
        let currentActiveIDs = Array(activeProjectIDs)

        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try DevicePatchService.applyOriginalFiles(
                    files,
                    activeProjectIDs: currentActiveIDs
                )
                let refreshedActive = Self.computeActiveProjectIDs(from: currentItems)
                await self?.finishApplyOriginalFiles(
                    ids: ids,
                    activeIDs: refreshedActive,
                    count: files.count
                )
            } catch let error as PatchPackageError {
                await self?.failApplyOriginalFiles(ids: ids, error: error)
            } catch {
                await self?.failApplyOriginalFiles(ids: ids, error: .applyFailed)
            }
        }
    }

    private func finishApplyOriginalFiles(
        ids: Set<String>,
        activeIDs: Set<UUID>,
        count: Int
    ) {
        applyingOriginalFileIDs.subtract(ids)
        activeProjectIDs = activeIDs
        alert = PatchStoreAlert(
            titleKey: "common.done",
            messageKey: count > 1 ? "original.applied_all_message" : "original.applied_one_message"
        )
    }

    private func failApplyOriginalFiles(
        ids: Set<String>,
        error: PatchPackageError
    ) {
        applyingOriginalFileIDs.subtract(ids)
        present(error)
    }

    func refreshActivationStates() {
        let currentItems = items
        Task.detached(priority: .userInitiated) { [weak self] in
            let activeIDs = Self.computeActiveProjectIDs(from: currentItems)
            await MainActor.run {
                self?.activeProjectIDs = activeIDs
            }
        }
    }

    func setEnabled(_ enabled: Bool, for item: PatchLibraryItem) {
        guard !togglingProjectIDs.contains(item.id),
              let baseProject = item.project else {
            return
        }
        togglingProjectIDs.insert(item.id)
        let projectID = item.id
        let projectName = item.displayName(fallback: baseProject.name)
        let isPrivate = baseProject.isPrivate
        let isAuthorCopy = item.isAuthorCopy
        let shouldSyncWorkspace = item.isWorkspaceSchema && item.canInspectContents

        Task.detached(priority: .userInitiated) { [weak self] in
            if enabled {
                do {
                    let project = shouldSyncWorkspace
                        ? try PatchProjectLibrary.synchronizeWorkspace(item: item)
                        : baseProject
                    _ = try DevicePatchService.apply(project: project)
                    let refreshedItems = shouldSyncWorkspace ? PatchProjectLibrary.load() : nil
                    await self?.finishToggleApply(
                        projectID: projectID,
                        refreshedItems: refreshedItems
                    )
                } catch let error as PatchPackageError {
                    await self?.failToggle(
                        projectID: projectID,
                        isPrivate: isPrivate,
                        isAuthorCopy: isAuthorCopy,
                        error: error
                    )
                } catch {
                    await self?.failToggle(
                        projectID: projectID,
                        isPrivate: isPrivate,
                        isAuthorCopy: isAuthorCopy,
                        error: .applyFailed
                    )
                }
            } else {
                guard let receipt = DevicePatchService.latestReceipt(projectID: projectID) else {
                    await self?.finishToggleRestore(projectID: projectID, showAlert: false)
                    return
                }
                do {
                    let inspection = try DevicePatchService.inspectRestore(receipt: receipt)
                    if inspection.changedTargets.isEmpty {
                        try DevicePatchService.restore(receipt: receipt)
                        await self?.finishToggleRestore(projectID: projectID, showAlert: true)
                    } else {
                        let changedPaths = inspection.changedTargets.map(\.displayPath)
                        await self?.requestForceRestore(
                            PendingForceRestore(
                                projectID: projectID,
                                projectName: projectName,
                                isPrivate: isPrivate,
                                isAuthorCopy: isAuthorCopy,
                                receipt: receipt,
                                changedPaths: changedPaths
                            )
                        )
                    }
                } catch let error as PatchPackageError {
                    await self?.failToggle(
                        projectID: projectID,
                        isPrivate: isPrivate,
                        isAuthorCopy: isAuthorCopy,
                        error: error
                    )
                } catch {
                    await self?.failToggle(
                        projectID: projectID,
                        isPrivate: isPrivate,
                        isAuthorCopy: isAuthorCopy,
                        error: .restoreFailed
                    )
                }
            }
        }
    }

    func confirmForceRestore() {
        guard let pending = pendingForceRestore else { return }
        pendingForceRestore = nil
        togglingProjectIDs.insert(pending.projectID)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try DevicePatchService.restore(
                    receipt: pending.receipt,
                    allowChangedTargets: true
                )
                await self?.finishToggleRestore(projectID: pending.projectID, showAlert: true)
            } catch let error as PatchPackageError {
                await self?.failToggle(
                    projectID: pending.projectID,
                    isPrivate: pending.isPrivate,
                    isAuthorCopy: pending.isAuthorCopy,
                    error: error
                )
            } catch {
                await self?.failToggle(
                    projectID: pending.projectID,
                    isPrivate: pending.isPrivate,
                    isAuthorCopy: pending.isAuthorCopy,
                    error: .restoreFailed
                )
            }
        }
    }

    func cancelForceRestore() {
        pendingForceRestore = nil
    }

    private func finishInitialLoad(
        _ loadedItems: [PatchLibraryItem],
        activeIDs: Set<UUID>,
        generation: Int
    ) {
        loadedGameCategories.insert(.ffvn)
        guard generation == reloadGeneration else { return }
        items = loadedItems
        activeProjectIDs = activeIDs
        isBusy = false
    }

    private func finishCategoryLoad(
        _ category: PatchGameCategory,
        items loadedItems: [PatchLibraryItem],
        activeIDs: Set<UUID>,
        generation: Int
    ) {
        loadingGameCategories.remove(category)
        loadedGameCategories.insert(category)
        guard generation >= reloadGeneration || items.count <= loadedItems.count else { return }
        items = loadedItems
        activeProjectIDs = activeIDs
    }

    private func applyReload(
        _ loadedItems: [PatchLibraryItem],
        activeIDs: Set<UUID>,
        generation: Int
    ) {
        guard generation == reloadGeneration else { return }
        items = loadedItems
        activeProjectIDs = activeIDs
    }

    func create(project: PatchProject, password: String?) {
        runOperation(successMessageKey: "patch.created_message") {
            let encoded = try PatchPackageCodec.encodeNew(project: project, password: password)
            let summary = try PatchPackageCodec.inspect(encoded.data)
            let workspace = try PatchWorkspaceService.createWorkspace(for: project)
            var savedURL: URL?
            do {
                if summary.isPasswordProtected {
                    try PatchKeyStore.store(encoded.contentKey, for: summary)
                }
                savedURL = try PatchProjectLibrary.save(
                    data: encoded.data,
                    projectName: project.name
                )
                try PatchProjectLibrary.markAsAuthorCopy(packageID: project.id)
            } catch {
                try? FileManager.default.removeItem(at: workspace)
                if let savedURL {
                    try? FileManager.default.removeItem(at: savedURL)
                }
                try? PatchKeyStore.delete(for: summary)
                throw error
            }
        }
    }

    func update(project: PatchProject) {
        guard let item = items.first(where: { $0.id == project.id }),
              let contentKey = item.contentKey else {
            present(.invalidProject)
            return
        }
        runOperation(successMessageKey: "patch.updated_message") {
            let original = try PatchProjectLibrary.readPackage(at: item.packageURL)
            let updated = try PatchPackageCodec.update(
                original,
                project: project,
                contentKey: contentKey,
                schemaVersion: PatchPackageCodec.latestSchemaVersion
            )
            _ = try PatchProjectLibrary.save(
                data: updated,
                projectName: project.name,
                existingURL: item.packageURL
            )
        }
    }

    func importPackage(at sourceURL: URL) {
        guard !isBusy else { return }
        isBusy = true
        let hasAccess = sourceURL.startAccessingSecurityScopedResource()
        Task.detached(priority: .userInitiated) { [weak self] in
            defer {
                if hasAccess { sourceURL.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try PatchProjectLibrary.readPackage(at: sourceURL)
                let summary = try PatchPackageCodec.inspect(data)
                let existingURL = await self?.existingPackageURL(for: summary.packageID)
                if let pending = try Self.persistImportedPackage(
                    data: data,
                    summary: summary,
                    existingURL: existingURL
                ) {
                    await self?.requestPassword(pending: pending)
                } else {
                    let loadedItems = PatchProjectLibrary.load()
                    let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
                    await self?.finishOperation(
                        loadedItems: loadedItems,
                        activeIDs: activeIDs,
                        successMessageKey: "patch.imported_message"
                    )
                }
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.unsupportedFormat)
            }
        }
    }

    @discardableResult
    func importPackage(
        data: Data,
        password: String? = nil,
        origin: PatchPackageOrigin? = nil
    ) -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let summary = try PatchPackageCodec.inspect(data)
                let existingURL = await self?.existingPackageURL(for: summary.packageID)
                if let pending = try Self.persistImportedPackage(
                    data: data,
                    summary: summary,
                    existingURL: existingURL,
                    password: password,
                    origin: origin
                ) {
                    await self?.requestPassword(pending: pending)
                } else {
                    let loadedItems = PatchProjectLibrary.load()
                    let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
                    await self?.finishOperation(
                        loadedItems: loadedItems,
                        activeIDs: activeIDs,
                        successMessageKey: "patch.imported_message"
                    )
                }
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.unsupportedFormat)
            }
        }
        return true
    }

    func presentImportError(_ error: PatchPackageError) {
        present(error)
    }

    func importPackage(from source: PatchImportSource) {
        switch source {
        case .file(let url):
            importPackage(at: url)
        case .remote(let url):
            importPackage(fromRemoteURL: url)
        case .invalid:
            present(.invalidImportLink)
        }
    }

    private func importPackage(fromRemoteURL remoteURL: URL) {
        guard !isBusy,
              PatchImportRoute.validatedRemoteURL(remoteURL) != nil else {
            if !isBusy { present(.invalidImportLink) }
            return
        }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 60
                configuration.timeoutIntervalForResource = 600
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }

                let (temporaryURL, response) = try await session.download(from: remoteURL)
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                guard let response = response as? HTTPURLResponse,
                      (200..<300).contains(response.statusCode),
                      let finalURL = response.url,
                      PatchImportRoute.validatedRemoteURL(finalURL) != nil else {
                    throw PatchPackageError.remoteImportFailed
                }

                let data = try PatchProjectLibrary.readPackage(at: temporaryURL)
                let summary = try PatchPackageCodec.inspect(data)
                let existingURL = await self?.existingPackageURL(for: summary.packageID)
                if let pending = try Self.persistImportedPackage(
                    data: data,
                    summary: summary,
                    existingURL: existingURL
                ) {
                    await self?.requestPassword(pending: pending)
                } else {
                    let loadedItems = PatchProjectLibrary.load()
                    let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
                    await self?.finishOperation(
                        loadedItems: loadedItems,
                        activeIDs: activeIDs,
                        successMessageKey: "patch.imported_message"
                    )
                }
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.remoteImportFailed)
            }
        }
    }

    func requestUnlock(for item: PatchLibraryItem) {
        guard item.isLocked, !isBusy else { return }
        do {
            let data = try PatchProjectLibrary.readPackage(at: item.packageURL)
            pendingUnlock = PendingUnlock(
                data: data,
                summary: item.summary,
                existingURL: item.packageURL,
                origin: item.origin
            )
            passwordRequest = PatchPasswordRequest(
                summary: item.summary,
                origin: item.origin
            )
        } catch let error as PatchPackageError {
            present(error)
        } catch {
            present(.unsupportedFormat)
        }
    }

    func unlock(password: String) {
        guard let pending = pendingUnlock, !isBusy else { return }
        isBusy = true
        unlockErrorKey = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let decoded = try PatchPackageCodec.decode(pending.data, password: password)
                try PatchKeyStore.store(decoded.contentKey, for: pending.summary)
                do {
                    try PatchProjectLibrary.installImportedPackage(
                        data: pending.data,
                        decoded: decoded,
                        summary: pending.summary,
                        existingURL: pending.existingURL,
                        origin: pending.origin
                    )
                } catch {
                    try? PatchKeyStore.delete(for: pending.summary)
                    throw error
                }
                await self?.clearPendingUnlock()
                let loadedItems = PatchProjectLibrary.load()
                let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
                await self?.finishOperation(
                    loadedItems: loadedItems,
                    activeIDs: activeIDs,
                    successMessageKey: "patch.unlocked_message"
                )
            } catch let error as PatchPackageError {
                await self?.failUnlock(error)
            } catch {
                await self?.failUnlock(.invalidPasswordOrCorruptedPackage)
            }
        }
    }

    func cancelUnlock() {
        clearPendingUnlock()
        isBusy = false
    }

    func clearUnlockError() {
        unlockErrorKey = nil
    }

    func delete(_ item: PatchLibraryItem) {
        do {
            try PatchProjectLibrary.delete(item)
            RemotePatchCatalog.markLocallyDeleted(forPackageID: item.id)
            activeProjectIDs.remove(item.id)
            items.removeAll { $0.id == item.id }
            reload()
        } catch let error as PatchPackageError {
            present(error)
        } catch {
            present(.invalidProject)
        }
    }

    func synchronizeWorkspace(projectID: UUID, reportsSuccess: Bool = false) {
        guard let item = items.first(where: { $0.id == projectID }),
              item.isWorkspaceSchema,
              !isBusy else { return }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                _ = try PatchProjectLibrary.synchronizeWorkspace(item: item)
                let loadedItems = PatchProjectLibrary.load()
                let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
                await self?.finishWorkspaceSynchronization(
                    loadedItems: loadedItems,
                    activeIDs: activeIDs,
                    reportsSuccess: reportsSuccess
                )
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.invalidProject)
            }
        }
    }

    private func finishWorkspaceSynchronization(
        loadedItems: [PatchLibraryItem],
        activeIDs: Set<UUID>,
        reportsSuccess: Bool
    ) {
        reloadGeneration += 1
        items = loadedItems
        activeProjectIDs = activeIDs
        isBusy = false
        if reportsSuccess {
            alert = PatchStoreAlert(
                titleKey: "common.done",
                messageKey: "patch.workspace_synced_message"
            )
        }
    }

    private func runOperation(
        successMessageKey: String,
        operation: @escaping () throws -> Void
    ) {
        guard !isBusy else { return }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try operation()
                let loadedItems = PatchProjectLibrary.load()
                let activeIDs = Self.computeActiveProjectIDs(from: loadedItems)
                await self?.finishOperation(
                    loadedItems: loadedItems,
                    activeIDs: activeIDs,
                    successMessageKey: successMessageKey
                )
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.invalidProject)
            }
        }
    }

    private func requestPassword(pending: PendingUnlock) {
        pendingUnlock = pending
        passwordRequest = PatchPasswordRequest(
            summary: pending.summary,
            origin: pending.origin
        )
        isBusy = false
    }

    private func existingPackageURL(for packageID: UUID) -> URL? {
        items.first(where: { $0.id == packageID })?.packageURL
    }

    private nonisolated static func persistImportedPackage(
        data: Data,
        summary: PatchPackageSummary,
        existingURL: URL?,
        password: String? = nil,
        origin: PatchPackageOrigin? = nil
    ) throws -> PendingUnlock? {
        if let key = try PatchKeyStore.load(for: summary) {
            let decoded = try PatchPackageCodec.decode(data, contentKey: key)
            try PatchProjectLibrary.installImportedPackage(
                data: data,
                decoded: decoded,
                summary: summary,
                existingURL: existingURL,
                origin: origin
            )
            return nil
        }
        if summary.isPasswordProtected {
            guard let password else {
                return PendingUnlock(
                    data: data,
                    summary: summary,
                    existingURL: existingURL,
                    origin: origin
                )
            }
            let decoded = try PatchPackageCodec.decode(data, password: password)
            try PatchKeyStore.store(decoded.contentKey, for: summary)
            do {
                try PatchProjectLibrary.installImportedPackage(
                    data: data,
                    decoded: decoded,
                    summary: summary,
                    existingURL: existingURL,
                    origin: origin
                )
            } catch {
                try? PatchKeyStore.delete(for: summary)
                throw error
            }
            return nil
        }
        let decoded = try PatchPackageCodec.decode(data, password: nil)
        try PatchProjectLibrary.installImportedPackage(
            data: data,
            decoded: decoded,
            summary: summary,
            existingURL: existingURL,
            origin: origin
        )
        return nil
    }

    private func clearPendingUnlock() {
        pendingUnlock = nil
        passwordRequest = nil
        unlockErrorKey = nil
    }

    private func finishOperation(
        loadedItems: [PatchLibraryItem],
        activeIDs: Set<UUID>,
        successMessageKey: String
    ) {
        reloadGeneration += 1
        items = loadedItems
        activeProjectIDs = activeIDs
        isBusy = false
        alert = PatchStoreAlert(titleKey: "common.done", messageKey: successMessageKey)
    }

    private func finishToggleApply(
        projectID: UUID,
        refreshedItems: [PatchLibraryItem]?
    ) {
        if let refreshedItems {
            reloadGeneration += 1
            items = refreshedItems
        }
        togglingProjectIDs.remove(projectID)
        activeProjectIDs.insert(projectID)
        alert = PatchStoreAlert(titleKey: "common.done", messageKey: "patch.applied_message")
    }

    private func finishToggleRestore(
        projectID: UUID,
        showAlert: Bool
    ) {
        togglingProjectIDs.remove(projectID)
        activeProjectIDs.remove(projectID)
        if showAlert {
            alert = PatchStoreAlert(titleKey: "common.done", messageKey: "patch.restored_message")
        }
    }

    private func requestForceRestore(_ pending: PendingForceRestore) {
        togglingProjectIDs.remove(pending.projectID)
        pendingForceRestore = pending
    }

    private func failToggle(
        projectID: UUID,
        isPrivate: Bool,
        isAuthorCopy: Bool,
        error: PatchPackageError
    ) {
        togglingProjectIDs.remove(projectID)
        if isPrivate && !isAuthorCopy {
            alert = PatchStoreAlert(
                titleKey: "common.failed",
                messageKey: "patch.error.private_operation"
            )
        } else {
            present(error)
        }
    }

    private nonisolated static func computeActiveProjectIDs(
        from items: [PatchLibraryItem]
    ) -> Set<UUID> {
        var active = Set<UUID>()
        for item in items where DevicePatchService.latestReceipt(projectID: item.id) != nil {
            active.insert(item.id)
        }
        return active
    }

    private func failOperation(_ error: PatchPackageError) {
        isBusy = false
        present(error)
    }

    private func failUnlock(_ error: PatchPackageError) {
        isBusy = false
        // Keep the password sheet open so the user can retry.
        // Presenting an alert while dismissing the sheet swallows the message.
        if case .invalidPasswordOrCorruptedPackage = error {
            unlockErrorKey = "patch.error.wrong_password"
        } else {
            unlockErrorKey = error.localizationKey
        }
    }

    private func present(_ error: PatchPackageError) {
        alert = PatchStoreAlert(
            titleKey: "common.failed",
            messageKey: error.localizationKey,
            messageArgument: error.localizationArgument
        )
    }
}
