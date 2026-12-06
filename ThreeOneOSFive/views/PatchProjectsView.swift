import CryptoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum PatchPackagePickerPolicy {
    static let packageType = UTType(filenameExtension: "3105") ?? .data
    static let allowedContentTypes: [UTType] = [packageType, .data]
    static let copiesSelectedDocument = true
}

private enum WallpaperPackagePickerPolicy {
    static let packageType = UTType(filenameExtension: "tendies") ?? .data
    static let allowedContentTypes: [UTType] = [packageType, .data]
}

struct PatchProjectsView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var draftCoordinator: PatchDraftCoordinator
    @EnvironmentObject private var store: PatchProjectStore
    @EnvironmentObject private var keyAuthManager: KeyAuthManager
    @EnvironmentObject private var menuAuthManager: MenuAuthManager
    @Namespace private var categoryNamespace
    @State private var showCreate = false
    @State private var showImporter = false
    @State private var showWallpaperImporter = false
    @State private var showCleaner = false
    @State private var wallpaperPackages: [WallpaperStagedPackage] = []
    @State private var wallpaperImportFeedback: WallpaperImportFeedback?
    @State private var wallpaperPendingDeletion: WallpaperStagedPackage?
    @State private var isImportingWallpapers = false
    @State private var showSimulatedWallpaperDetail = false
    @State private var simulatedWallpaperDetailGate = OneShotPresentationGate()
    @State private var selectedCategory: PatchLibraryCategory = .aim
    @State private var menuKeyInput: String = ""
    @State private var copiedMenuFP: Bool = false
    @State private var maintenanceFeedback: WallpaperImportFeedback?
    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private var allProjectItems: [PatchLibraryItem] { store.items }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private func projectItems(for category: PatchLibraryCategory) -> [PatchLibraryItem] {
        allProjectItems.filter { $0.category == category }
    }

    private var uncategorizedProjectItems: [PatchLibraryItem] {
        allProjectItems.filter { $0.category == nil }
    }

    private var allWallpaperPackages: [WallpaperStagedPackage] { wallpaperPackages }

    private var hasLocalContent: Bool {
        !store.items.isEmpty || !wallpaperPackages.isEmpty
    }

    init(
        onOpenSettings: @escaping () -> Void = {},
        onOpenLogs: @escaping () -> Void = {}
    ) {
        self.onOpenSettings = onOpenSettings
        self.onOpenLogs = onOpenLogs
#if targetEnvironment(simulator)
        _showCreate = State(
            initialValue: ProcessInfo.processInfo.arguments.contains("--simulate-patch-editor")
        )
#endif
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 13) {
                    AppRowIcon(systemName: "square.stack.3d.up.fill", tint: AppTheme.accent, symbolSize: 20, frameSize: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        StudioEyebrow(text: language.text("projects.eyebrow"))
                        Text(language.text("projects.title"))
                            .font(.system(size: 25, weight: .bold, design: .rounded))
                            .tracking(-0.5)
                            .foregroundStyle(.white)
                        Text(language.text("projects.subtitle"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AppTheme.subduedText)
                    }
                    Spacer(minLength: 4)
                    Text(String(format: "%02d", store.items.count + wallpaperPackages.count))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.07), in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1) }
                }
                .padding(.horizontal, AppTheme.pageInset)
                .padding(.top, 15)
                .padding(.bottom, 9)

                if !allProjectItems.isEmpty {
                    categoryFilterBar
                        .padding(.bottom, 6)
                }

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        if !hasLocalContent && (store.isBusy || isImportingWallpapers) {
                            loadingState
                        } else if !hasLocalContent {
                            emptyState
                        } else {
                            if !allProjectItems.isEmpty || selectedCategory == .menu {
                                let sectionItems = projectItems(for: selectedCategory)
                                if selectedCategory == .menu {
                                    phucvnExeMenuSection(extraItems: sectionItems)
                                        .id(selectedCategory)
                                        .transition(
                                            reduceMotion
                                                ? .opacity
                                                : .opacity.combined(with: .scale(scale: 0.985))
                                        )
                                } else {
                                    VStack(alignment: .leading, spacing: 12) {
                                        categorySectionHeader(
                                            title: selectedCategory.title,
                                            systemImage: selectedCategory.systemImage,
                                            count: sectionItems.count
                                        )
                                        LazyVGrid(columns: gridColumns, spacing: 12) {
                                            ForEach(sectionItems) { item in
                                                itemCard(item)
                                            }
                                        }
                                    }
                                    .id(selectedCategory)
                                    .transition(
                                        reduceMotion
                                            ? .opacity
                                            : .opacity.combined(with: .scale(scale: 0.985))
                                    )
                                }

                                if !uncategorizedProjectItems.isEmpty {
                                    VStack(alignment: .leading, spacing: 12) {
                                        categorySectionHeader(
                                            title: language.text("projects.other_section"),
                                            systemImage: "shippingbox.fill",
                                            count: uncategorizedProjectItems.count
                                        )
                                        LazyVGrid(columns: gridColumns, spacing: 12) {
                                            ForEach(uncategorizedProjectItems) { item in
                                                itemCard(item)
                                            }
                                        }
                                    }
                                }
                            }
                            if !allWallpaperPackages.isEmpty {
                                VStack(alignment: .leading, spacing: 12) {
                                    StudioSectionHeading(
                                        title: language.text("tab.wallpapers"),
                                        detail: "\(allWallpaperPackages.count)"
                                    )
                                    LazyVGrid(columns: gridColumns, spacing: 12) {
                                        ForEach(allWallpaperPackages) { package in
                                            NavigationLink {
                                                InstalledWallpaperPackageDetailView(
                                                    package: package,
                                                    onApplied: reloadWallpaperPackages
                                                )
                                            } label: {
                                                wallpaperCard(package)
                                            }
                                            .buttonStyle(AppPressableStyle())
                                            .contextMenu {
                                                Button(role: .destructive) {
                                                    wallpaperPendingDeletion = package
                                                } label: {
                                                    Label(
                                                        language.text("common.delete"),
                                                        systemImage: "trash"
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        originalFilesSection

                        VStack(alignment: .leading, spacing: 12) {
                            StudioSectionHeading(title: language.text("repository.utilities"))
                            cleanerCard
                        }
                    }
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, AppTheme.pageInset)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
            }
            .background { AppPageBackground() }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground.opacity(0.94), for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showCreate = true
                        } label: {
                            Label(language.text("patch.new"), systemImage: "doc.badge.plus")
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label(language.text("patch.import"), systemImage: "square.and.arrow.down")
                        }
                        Button {
                            showWallpaperImporter = true
                        } label: {
                            Label(
                                language.text("wallpaper.import"),
                                systemImage: "photo.badge.plus"
                            )
                        }
                    } label: {
                        if store.isBusy || isImportingWallpapers {
                            ProgressView()
                        } else {
                            Image(systemName: "plus")
                        }
                    }
                    .disabled(store.isBusy || isImportingWallpapers)
                    .accessibilityLabel(language.text("patch.add"))
                }
                AppUtilityToolbar(
                    language: language,
                    onOpenSettings: onOpenSettings,
                    onOpenLogs: onOpenLogs
                )
            }
            .sheet(isPresented: $showImporter) {
                FileDocumentPicker(
                    allowedContentTypes: PatchPackagePickerPolicy.allowedContentTypes,
                    copiesSelectedDocument: PatchPackagePickerPolicy.copiesSelectedDocument,
                    allowsMultipleSelection: false,
                    onSelection: { result in
                        showImporter = false
                        if case .success(let urls) = result, let url = urls.first {
                            store.importPackage(at: url)
                        }
                    },
                    onCancel: {
                        showImporter = false
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showCreate) {
                PatchProjectEditorView(
                    existingProject: nil,
                    passwordIsProtected: false
                ) { project, password in
                    store.create(project: project, password: password)
                }
            }
            .sheet(isPresented: $showCleaner) {
                CleanerView()
            }
            .sheet(item: $draftCoordinator.request) { request in
                PatchProjectEditorView(
                    existingProject: nil,
                    passwordIsProtected: false,
                    initialDraft: request.draft
                ) { project, password in
                    store.create(project: project, password: password)
                    draftCoordinator.clear()
                }
            }
            .sheet(isPresented: $showWallpaperImporter) {
                FileDocumentPicker(
                    allowedContentTypes: WallpaperPackagePickerPolicy.allowedContentTypes,
                    copiesSelectedDocument: true,
                    allowsMultipleSelection: true,
                    onSelection: { result in
                        showWallpaperImporter = false
                        if case .success(let urls) = result, !urls.isEmpty {
                            importWallpaperPackages(urls)
                        }
                    },
                    onCancel: {
                        showWallpaperImporter = false
                    }
                )
                .ignoresSafeArea()
            }
            .alert(item: $maintenanceFeedback) { feedback in
                Alert(
                    title: Text(language.text(feedback.titleKey)),
                    message: Text(feedback.message),
                    dismissButton: .default(Text(language.text("common.ok")))
                )
            }
            .alert(item: $wallpaperImportFeedback) { feedback in
                Alert(
                    title: Text(language.text(feedback.titleKey)),
                    message: Text(feedback.message),
                    dismissButton: .default(Text(language.text("common.ok")))
                )
            }
            .alert(item: $wallpaperPendingDeletion) { package in
                Alert(
                    title: Text(language.text("wallpaper.delete_title")),
                    message: Text(language.text(
                        "wallpaper.delete_message",
                        package.displayName
                    )),
                    primaryButton: .destructive(
                        Text(language.text("common.delete"))
                    ) {
                        deleteWallpaperPackage(package)
                    },
                    secondaryButton: .cancel(Text(language.text("common.cancel")))
                )
            }
            .onAppear {
                reloadWallpaperPackages()
                consumeExternalImport()
#if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains(
                    "--simulate-wallpaper-detail"
                ), !wallpaperPackages.isEmpty,
                   simulatedWallpaperDetailGate.claim() {
                    DispatchQueue.main.async {
                        showSimulatedWallpaperDetail = true
                    }
                }
#endif
            }
            .navigationDestination(isPresented: $showSimulatedWallpaperDetail) {
                if let package = wallpaperPackages.first {
                    InstalledWallpaperPackageDetailView(
                        package: package,
                        onApplied: reloadWallpaperPackages
                    )
                }
            }
            .onChange(of: draftCoordinator.importRequest?.id) { _ in
                consumeExternalImport()
            }
        }
    }

    private func consumeExternalImport() {
        guard let request = draftCoordinator.importRequest else { return }
        draftCoordinator.clearImport()
        store.importPackage(from: request.source)
    }

    private func wallpaperCard(_ package: WallpaperStagedPackage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                AppRowIcon(
                    systemName: wallpaperSymbol,
                    tint: AppTheme.accentSoft,
                    symbolSize: 18,
                    frameSize: 40
                )
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AppTheme.subduedText)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.055), in: Circle())
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(package.displayName)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                    .multilineTextAlignment(.leading)
                Text(language.text(
                    "wallpaper.package_summary",
                    Int64(package.payload.descriptors.count),
                    ByteCountFormatter.string(
                        fromByteCount: package.payload.totalBytes,
                        countStyle: .file
                    )
                ))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(AppTheme.subduedText)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 122, alignment: .topLeading)
        .padding(14)
        .background(
            LinearGradient(
                colors: [AppTheme.elevatedBackground, AppTheme.consoleBackground],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay { StudioGlassHighlight(cornerRadius: 22, intensity: 0.9) }
        .overlay { AppCardBorder(cornerRadius: 22) }
        .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
    }

    private var cleanerCard: some View {
        Button {
            showCleaner = true
        } label: {
            HStack(spacing: 13) {
                AppRowIcon(
                    systemName: "sparkles",
                    tint: AppTheme.success,
                    symbolSize: 19,
                    frameSize: 44
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("tab.cleaner"))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(language.text("repository.cleaner_subtitle"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.subduedText)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.07), in: Circle())
            }
            .padding(15)
            .background(
                LinearGradient(
                    colors: [AppTheme.elevatedBackground, AppTheme.consoleBackground],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay { StudioGlassHighlight(cornerRadius: 22, intensity: 0.8) }
            .overlay { AppCardBorder(cornerRadius: 22) }
            .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
        }
        .buttonStyle(AppPressableStyle())
    }

    private var originalFilesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AppTheme.accentSoft)
                    Text(language.text("original.section_title"))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .tracking(-0.2)
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 6)
                Button {
                    store.applyAllOriginalFiles()
                } label: {
                    HStack(spacing: 5) {
                        if store.isApplyingAnyOriginalFile {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(AppTheme.pageBackground)
                        }
                        Text(language.text("original.apply_all"))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(AppTheme.pageBackground)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(AppTheme.accent, in: Capsule())
                }
                .buttonStyle(AppPressableStyle())
                .disabled(store.isApplyingAnyOriginalFile)
            }

            VStack(spacing: 10) {
                ForEach(BundledOriginalFile.all) { file in
                    originalFileCard(file)
                }
            }
        }
    }

    private func originalFileCard(_ file: BundledOriginalFile) -> some View {
        let isApplying = store.isApplyingOriginalFile(file.id)
        let sizeText = ByteCountFormatter.string(fromByteCount: file.byteCount, countStyle: .file)

        return HStack(spacing: 12) {
            AppRowIcon(
                systemName: "doc.fill",
                tint: AppTheme.accentSoft,
                symbolSize: 17,
                frameSize: 40
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(file.filename)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)

                Text("\(file.bundleID) · \(sizeText)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AppTheme.subduedText)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                store.applyOriginalFile(file)
            } label: {
                Group {
                    if isApplying {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Text(language.text("original.apply_button"))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
                .frame(minWidth: 66, minHeight: 32)
                .padding(.horizontal, 10)
                .background(
                    AppTheme.info.opacity(0.22),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(AppTheme.info.opacity(0.45), lineWidth: 1)
                }
            }
            .buttonStyle(AppPressableStyle())
            .disabled(store.isApplyingAnyOriginalFile)
        }
        .padding(13)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AppTheme.elevatedBackground, AppTheme.consoleBackground],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay { StudioGlassHighlight(cornerRadius: 20, intensity: 0.8) }
                .overlay { AppCardBorder(cornerRadius: 20) }
                .drawingGroup()
                .shadow(color: .black.opacity(0.20), radius: 8, y: 4)
        }
    }

    private var wallpaperSymbol: String {
        if #available(iOS 18.0, *) {
            return "photo.on.rectangle.angled.fill"
        }
        return "photo.fill.on.rectangle.fill"
    }

    private func reloadWallpaperPackages() {
        wallpaperPackages = WallpaperPackageStore.packages()
    }

    private func deleteWallpaperPackage(_ package: WallpaperStagedPackage) {
        do {
            try WallpaperPackageStore.delete(package)
            reloadWallpaperPackages()
        } catch {
            wallpaperImportFeedback = WallpaperImportFeedback(
                titleKey: "wallpaper.operation_failed",
                message: wallpaperErrorMessage(error)
            )
        }
    }

    private func importWallpaperPackages(_ urls: [URL]) {
        guard !isImportingWallpapers else { return }
        isImportingWallpapers = true
        DispatchQueue.global(qos: .userInitiated).async {
            var imported = 0
            var failures: [String] = []
            for url in urls {
                do {
                    _ = try WallpaperPackageStore.importPackage(from: url)
                    imported += 1
                    log("wallpaper: staged \(url.lastPathComponent)")
                } catch {
                    failures.append(
                        "\(url.lastPathComponent): \(wallpaperErrorMessage(error))"
                    )
                    log("wallpaper: import rejected \(url.lastPathComponent)")
                }
            }
            DispatchQueue.main.async {
                isImportingWallpapers = false
                reloadWallpaperPackages()
                wallpaperImportFeedback = WallpaperImportFeedback(
                    titleKey: failures.isEmpty
                        ? "wallpaper.import_done_title"
                        : "wallpaper.import_result_title",
                    message: failures.isEmpty
                        ? language.text(
                            "wallpaper.import_done_message",
                            Int64(imported)
                        )
                        : failures.joined(separator: "\n")
                )
            }
        }
    }

    private func wallpaperErrorMessage(_ error: Error) -> String {
        if let wallpaperError = error as? WallpaperLabError {
            return language.text(wallpaperError.localizationKey)
        }
        return language.text("wallpaper.error.unknown")
    }

    private var categoryFilterBar: some View {
        HStack(spacing: 6) {
            ForEach(PatchLibraryCategory.allCases) { category in
                let chipCount = category == .menu ? (1 + projectItems(for: .menu).count) : projectItems(for: category).count
                categoryChip(
                    category: category,
                    count: chipCount,
                    isSelected: selectedCategory == category
                ) {
                    guard selectedCategory != category else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        selectedCategory = category
                    }
                }
            }
        }
        .padding(5)
        .background(AppTheme.consoleBackground.opacity(0.9), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(AppTheme.hairline, lineWidth: 1)
        }
        .padding(.horizontal, AppTheme.pageInset)
        .padding(.vertical, 6)
    }

    private func categoryChip(
        category: PatchLibraryCategory,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: category.systemImage)
                        .font(.system(size: 10, weight: .bold))
                    Text(category.title)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text(language.text("projects.pack_count_chip", Int64(count)))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .opacity(isSelected ? 0.78 : 0.68)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? AppTheme.pageBackground : AppTheme.accent)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 5)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(AppTheme.accent)
                        .matchedGeometryEffect(id: "patch-category-pill", in: categoryNamespace)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(AppPressableStyle())
    }

    private func categorySectionHeader(
        title: String,
        systemImage: String,
        count: Int
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(AppTheme.accentSoft)
            Text(title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .tracking(-0.2)
                .foregroundStyle(.white)
            Spacer(minLength: 4)
            Text(language.text("projects.pack_count_header", Int64(count)))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(AppTheme.subduedText)
        }
    }

    private func presetStatus(for item: PatchLibraryItem) -> SecPresetStatus? {
        let bid = SecCoreBridge.bundleIDHex(forPresetFileName: item.packageURL.lastPathComponent)
        return keyAuthManager.presetStatuses[bid]
    }

    @ViewBuilder
    private func phucvnExeMenuSection(extraItems: [PatchLibraryItem]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            categorySectionHeader(
                title: language.text("menu.section_title"),
                systemImage: "slider.horizontal.3",
                count: 1 + extraItems.count
            )

            StudioPanel(padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        AppRowIcon(
                            systemName: menuAuthManager.isUnlocked ? "cpu.fill" : "lock.shield.fill",
                            tint: menuAuthManager.maintenanceMessage != nil
                                ? AppTheme.warning
                                : (menuAuthManager.isUnlocked ? AppTheme.success : AppTheme.accent),
                            symbolSize: 20,
                            frameSize: 44
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text("menu.section_title"))
                                .font(.system(size: 16, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                            Text(language.text("menu.section_subtitle"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(AppTheme.subduedText)
                        }
                        Spacer(minLength: 6)
                        if menuAuthManager.isUnlocked {
                            AppStatusPill(title: language.text("menu.status_unlocked"), tint: AppTheme.success, systemName: "lock.open.fill")
                        } else if menuAuthManager.maintenanceMessage != nil {
                            AppStatusPill(title: language.text("menu.maintenance_badge"), tint: AppTheme.warning, systemName: "wrench.and.screwdriver.fill")
                        }
                    }

                    if let maintMsg = menuAuthManager.maintenanceMessage {
                        Text(maintMsg)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.warning)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Button {
                            menuAuthManager.retry()
                        } label: {
                            Text(language.text("gate.retry_button"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.pageBackground)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(AppPressableStyle())
                    } else if menuAuthManager.isUnlocked, let manifest = menuAuthManager.manifest, let lic = menuAuthManager.licenseInfo {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(lic.keyMasked.isEmpty ? "—" : lic.keyMasked)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                Spacer()
                                Button {
                                    menuAuthManager.logout()
                                } label: {
                                    Text(language.text("gate.switch_key_short"))
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                        .foregroundStyle(AppTheme.danger)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(AppTheme.danger.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(AppPressableStyle())
                            }
                            HStack {
                                Text("\(language.text("gate.remaining_time_label")): ")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(AppTheme.subduedText)
                                Text(menuAuthManager.formattedRemainingTime(language: language))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(AppTheme.success)
                                    .monospacedDigit()
                                Spacer()
                                if lic.maxDevices > 0 {
                                    Text("\(lic.usedDevices)/\(lic.maxDevices)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(AppTheme.accentSoft)
                                }
                            }
                        }
                        .padding(12)
                        .background(AppTheme.elevatedBackground.opacity(0.9), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                        Text(language.text("menu.modules_heading"))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(AppTheme.accentSoft)

                        VStack(spacing: 8) {
                            ForEach(manifest.modules) { mod in
                                let isModOn = menuAuthManager.isModuleEnabled(mod.id)
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(mod.title)
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                            Text(mod.category)
                                                .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                                .foregroundStyle(AppTheme.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppTheme.accent.opacity(0.14), in: Capsule())
                                        }
                                        Text(mod.detail)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(AppTheme.subduedText)
                                    }
                                    Spacer(minLength: 8)
                                    Toggle("", isOn: Binding(
                                        get: { isModOn },
                                        set: { menuAuthManager.setModuleEnabled($0, moduleID: mod.id) }
                                    ))
                                    .labelsHidden()
                                    .tint(AppTheme.success)
                                }
                                .padding(12)
                                .background(AppTheme.elevatedBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(language.text("menu.enter_key_title"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Text(language.text("menu.enter_key_subtitle"))
                                .font(.caption)
                                .foregroundStyle(AppTheme.subduedText)

                            if case .requiresKey(let errMsg) = menuAuthManager.phase, let errMsg, !errMsg.isEmpty {
                                Text(errMsg)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.danger)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(AppTheme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            HStack(spacing: 8) {
                                TextField(language.text("menu.key_placeholder"), text: $menuKeyInput)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(AppTheme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(AppTheme.hairline, lineWidth: 1)
                                    }
                                Button {
                                    if let clip = UIPasteboard.general.string {
                                        menuKeyInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                    }
                                } label: {
                                    Text(language.text("gate.paste_key"))
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(AppTheme.accentSoft)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 11)
                                        .background(AppTheme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(AppPressableStyle())
                            }

                            Button {
                                menuAuthManager.submitKey(menuKeyInput)
                            } label: {
                                HStack(spacing: 8) {
                                    if menuAuthManager.isSubmitting {
                                        ProgressView().tint(AppTheme.pageBackground)
                                    }
                                    Text(language.text("gate.activate_button"))
                                        .font(.subheadline.weight(.bold))
                                }
                                .foregroundStyle(AppTheme.pageBackground)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    menuKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || menuAuthManager.isSubmitting
                                        ? AppTheme.accent.opacity(0.45)
                                        : AppTheme.accent,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                )
                            }
                            .buttonStyle(AppPressableStyle())
                            .disabled(menuKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || menuAuthManager.isSubmitting)

                            if !keyAuthManager.deviceFP.isEmpty {
                                HStack {
                                    Text("\(language.text("gate.device_id_label")): \(keyAuthManager.deviceFP)")
                                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                                        .foregroundStyle(AppTheme.subduedText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Button {
                                        UIPasteboard.general.string = keyAuthManager.deviceFP
                                        copiedMenuFP = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                            copiedMenuFP = false
                                        }
                                    } label: {
                                        Image(systemName: copiedMenuFP ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(copiedMenuFP ? AppTheme.success : AppTheme.accentSoft)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }

            if !extraItems.isEmpty {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(extraItems) { item in
                        itemCard(item)
                    }
                }
            } else {
                Text(language.text("menu.no_custom_files"))
                    .font(.caption)
                    .foregroundStyle(AppTheme.subduedText)
                    .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private func itemCard(_ item: PatchLibraryItem) -> some View {
        let pStatus = presetStatus(for: item)
        let isMaintenance = (pStatus?.status == "maintenance")
        let maintenanceMsg = (pStatus?.message.isEmpty == false)
            ? pStatus!.message
            : language.text("menu.maintenance_blocked")
        if item.isLocked {
            Button { store.requestUnlock(for: item) } label: {
                PatchProjectGridCard(
                    item: item,
                    isApplied: false,
                    isMaintenance: isMaintenance,
                    language: language
                )
            }
            .buttonStyle(AppPressableStyle())
            .contextMenu {
                Button(role: .destructive) {
                    store.delete(item)
                } label: {
                    Label(language.text("common.delete"), systemImage: "trash")
                }
            }
        } else {
            ZStack(alignment: .topTrailing) {
                NavigationLink {
                    PatchProjectDetailView(store: store, projectID: item.id)
                } label: {
                PatchProjectGridCard(
                    item: item,
                    isApplied: store.isApplied(item.id),
                    isMaintenance: isMaintenance,
                    language: language
                )
                }
                .buttonStyle(AppPressableStyle())

                PatchPowerSwitch(
                    isOn: store.isApplied(item.id),
                    isLoading: store.isToggling(item.id),
                    accessibilityLabel: language.text(
                        store.isApplied(item.id)
                            ? "projects.toggle_disable_hint"
                            : "projects.toggle_enable_hint"
                    )
                ) { enabled in
                    if isMaintenance && enabled {
                        maintenanceFeedback = WallpaperImportFeedback(
                            titleKey: "menu.maintenance_badge",
                            message: maintenanceMsg
                        )
                    } else {
                        store.setEnabled(enabled, for: item)
                    }
                }
                .padding(6)
            }
            .contextMenu {
                Button(role: .destructive) {
                    store.delete(item)
                } label: {
                    Label(language.text("common.delete"), systemImage: "trash")
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "shippingbox")
                .font(.system(size: AppTheme.emptyIconSize, weight: .light))
                .foregroundStyle(AppTheme.accent)
            Text(language.text("installed.empty_title"))
                .font(.headline)
            Text(language.text("installed.empty_message"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(language.text("patch.new")) { showCreate = true }
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(language.text("installed.loading"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }


}

private struct WallpaperImportFeedback: Identifiable {
    let id = UUID()
    let titleKey: String
    let message: String
}

private struct PatchProjectGridCard: View {
    let item: PatchLibraryItem
    let isApplied: Bool
    let isMaintenance: Bool
    let language: AppLanguage

    private var iconTint: Color {
        if isMaintenance { return AppTheme.warning }
        if isApplied { return AppTheme.success }
        switch item.category {
        case .aim: return AppTheme.accent
        case .esp: return AppTheme.info
        case .modskin: return AppTheme.accentSoft
        case .menu: return AppTheme.accent
        case nil: return AppTheme.accent
        }
    }

    private var subtitleText: String {
        if isMaintenance {
            return language.text("menu.maintenance_badge")
        }
        if isApplied {
            return language.text("projects.active_with_author", item.displayAuthor ?? AppBrand.author)
        }
        if item.isLocked {
            return language.text("patch.tap_to_unlock")
        }
        if item.project?.isPrivate == true, !item.isAuthorCopy {
            return language.text("patch.private_received")
        }
        let count = (item.project?.rules.count ?? 0) + (item.project?.directories.count ?? 0)
        let author = item.displayAuthor ?? AppBrand.author
        return "\(author) · \(language.text("projects.files_count_short", Int64(count)))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                AppRowIcon(
                    systemName: item.isLocked ? "lock.doc.fill" : (item.category?.systemImage ?? "shippingbox.fill"),
                    tint: iconTint,
                    symbolSize: 18,
                    frameSize: 40
                )
                Spacer(minLength: 64)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName(fallback: language.text("patch.locked_project")))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .tracking(-0.15)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 4) {
                    if isApplied {
                        Circle()
                            .fill(AppTheme.success)
                            .frame(width: 6, height: 6)
                    }
                    Text(subtitleText)
                        .font(.system(size: 9, weight: isApplied ? .bold : .medium))
                        .foregroundStyle(isApplied ? AppTheme.success : AppTheme.subduedText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isApplied
                            ? [Color(red: 0.095, green: 0.165, blue: 0.135), AppTheme.consoleBackground]
                            : [AppTheme.elevatedBackground, AppTheme.consoleBackground],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay { StudioGlassHighlight(cornerRadius: 22, intensity: 0.9) }
                .overlay {
                    if isApplied {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(AppTheme.success.opacity(0.45), lineWidth: 1.2)
                    } else {
                        AppCardBorder(cornerRadius: 22)
                    }
                }
                .drawingGroup()
                .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
        }
    }
}

struct PatchUnlockView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PatchProjectStore
    let request: PatchPasswordRequest
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(language.text("patch.password"), text: $password)
                        .textContentType(.password)
                        .submitLabel(.done)
                        .onSubmit(unlock)
                        .onChange(of: password) { _ in
                            store.clearUnlockError()
                        }
                    if let errorKey = store.unlockErrorKey {
                        Text(language.text(errorKey))
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } footer: {
                    if let origin = request.origin {
                        Text(language.text(
                            "patch.password_repo_contact",
                            origin.repositoryName
                        ))
                    } else {
                        Text(language.text("patch.password_once_message"))
                    }
                }
            }
            .navigationTitle(language.text("patch.unlock"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("patch.unlock"), action: unlock)
                        .disabled(password.isEmpty || store.isBusy)
                }
            }
        }
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        store.unlock(password: password)
    }
}

private struct PatchStorePresentationModifier: ViewModifier {
    @Environment(\.appLanguage) private var language
    @ObservedObject var store: PatchProjectStore

    private var forceRestorePresented: Binding<Bool> {
        Binding(
            get: { store.pendingForceRestore != nil },
            set: { presented in
                if !presented {
                    store.cancelForceRestore()
                }
            }
        )
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $store.passwordRequest, onDismiss: store.cancelUnlock) { request in
                PatchUnlockView(store: store, request: request)
            }
            .alert(item: $store.alert) { alert in
                Alert(
                    title: Text(language.text(alert.titleKey)),
                    message: Text(alert.message(language: language)),
                    dismissButton: .default(Text(language.text("common.ok")))
                )
            }
            .confirmationDialog(
                language.text("patch.restore_changed_title"),
                isPresented: forceRestorePresented,
                titleVisibility: .visible
            ) {
                Button(language.text("patch.restore_changed_action"), role: .destructive) {
                    store.confirmForceRestore()
                }
                Button(language.text("common.cancel"), role: .cancel) {
                    store.cancelForceRestore()
                }
            } message: {
                if let pending = store.pendingForceRestore {
                    Text(pending.message(language: language))
                }
            }
    }
}

extension View {
    func patchStorePresentation(_ store: PatchProjectStore) -> some View {
        modifier(PatchStorePresentationModifier(store: store))
    }
}

private struct PatchProjectDetailView: View {
    @Environment(\.appLanguage) private var language
    @ObservedObject var store: PatchProjectStore
    let projectID: UUID
    @State private var showEditor = false
    @State private var editingRule: PatchRule?
    @State private var showApplyConfirmation = false
    @State private var showRestoreConfirmation = false
    @State private var showChangedRestoreConfirmation = false
    @State private var showResetConfirmation = false
    @State private var restoreChangedPaths: [String] = []
    @State private var isWorking = false
    @State private var actionAlert: PatchStoreAlert?
    @State private var shareRequest: PatchShareRequest?

    private var item: PatchLibraryItem? {
        store.items.first(where: { $0.id == projectID })
    }

    private var receipt: PatchTransactionReceipt? {
        DevicePatchService.latestReceipt(projectID: projectID)
    }

    private var isApplied: Bool {
        store.isApplied(projectID) || receipt != nil
    }

    private var isBusyAny: Bool {
        isWorking || store.isToggling(projectID)
    }

    private var isWorkspaceProject: Bool {
        item?.isWorkspaceSchema ?? false
    }

    var body: some View {
        List {
            if let item, let project = item.project {
                Section(language.text("projects.quick_toggle_section")) {
                    HStack(spacing: 12) {
                        AppRowIcon(
                            systemName: isApplied ? "checkmark.shield.fill" : "power.circle",
                            tint: isApplied ? AppTheme.success : AppTheme.accentSoft,
                            symbolSize: 18,
                            frameSize: 40
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text(isApplied ? "projects.toggle_on_title" : "projects.toggle_off_title"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(language.text("projects.toggle_subtitle"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        PatchPowerSwitch(
                            isOn: isApplied,
                            isLoading: store.isToggling(item.id),
                            accessibilityLabel: language.text(
                                isApplied
                                    ? "projects.toggle_disable_hint"
                                    : "projects.toggle_enable_hint"
                            )
                        ) { enabled in
                            store.setEnabled(enabled, for: item)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if item.category == .modskin, item.canInspectContents {
                    ModSkinPreviewSection(
                        title: item.displayName(fallback: project.name),
                        project: project,
                        isApplied: isApplied
                    )
                }

                Section(language.text("patch.information")) {
                    if let author = item.displayAuthor {
                        patchInfoRow(
                            label: language.text("patch.author"),
                            value: author
                        )
                    }
                    patchInfoRow(label: language.text("patch.privacy")) {
                        Label(
                            language.text(project.isPrivate
                                ? "patch.private"
                                : "patch.public"),
                            systemImage: project.isPrivate
                                ? "eye.slash.fill"
                                : "eye"
                        )
                        .foregroundStyle(project.isPrivate ? AppTheme.accent : Color.secondary)
                    }
                    if let origin = item.origin {
                        patchInfoRow(
                            label: language.text("repository.source"),
                            value: origin.repositoryName
                        )
                    }
                }

                if project.isPrivate && !item.canInspectContents {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(AppTheme.accent)
                            Text(language.text("patch.private_hidden_title"))
                                .font(.headline)
                            Text(language.text("patch.private_hidden_message"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    }
                } else if isWorkspaceProject {
                    Section {
                        ForEach(project.allBundleIdentifiers, id: \.self) { bundleID in
                            Label {
                                Text(bundleID)
                                    .font(.subheadline.monospaced())
                            } icon: {
                                Image(systemName: "app.dashed")
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                        LabeledContent(language.text("patch.files")) {
                            Text("\(project.rules.count)")
                        }
                        LabeledContent(language.text("patch.folders")) {
                            Text("\(project.directories.count)")
                        }
                        if let workspaceURL = item.workspaceURL {
                            NavigationLink {
                                FileBrowserView(
                                    containerPath: workspaceURL.path,
                                    title: project.name,
                                    bundleID: nil
                                )
                            } label: {
                                Label(
                                    language.text("patch.open_workspace"),
                                    systemImage: "folder"
                                )
                            }
                        }
                    } header: {
                        Text(language.text("patch.workspace"))
                    } footer: {
                        Text(language.text("patch.workspace_detail_footer"))
                    }
                } else {
                    Section {
                        ForEach(project.rules) { rule in
                            Button {
                                editingRule = rule
                            } label: {
                                HStack(spacing: 10) {
                                    ruleSummary(rule)
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(language.text("patch.edit_rule_hint"))
                        }
                    } header: {
                        Text(language.text("patch.rules"))
                    } footer: {
                        Text(language.text("patch.legacy_footer"))
                    }
                }

                Section(language.text("patch.password")) {
                    HStack(spacing: 12) {
                        Image(systemName: item.summary.isPasswordProtected ? "lock.fill" : "lock.open")
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 24)
                        Text(language.text(item.summary.isPasswordProtected
                            ? "patch.password_locked"
                            : "patch.no_password"))
                            .font(.subheadline)
                    }
                }

                Section {
                    Button {
                        showApplyConfirmation = true
                    } label: {
                        actionLabel("patch.apply", systemImage: "checkmark.shield.fill")
                    }
                    .disabled(isBusyAny || receipt != nil)

                    if receipt != nil {
                        Button {
                            showResetConfirmation = true
                        } label: {
                            actionLabel("patch.reset", systemImage: "arrow.counterclockwise.circle")
                        }
                        .disabled(isBusyAny)

                        Button(role: .destructive) {
                            showRestoreConfirmation = true
                        } label: {
                            actionLabel("patch.restore", systemImage: "arrow.uturn.backward.circle")
                        }
                        .disabled(isBusyAny)
                    }

                    Button(action: prepareExport) {
                        actionLabel("patch.export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(isBusyAny)
                } footer: {
                    Text(language.text("patch.apply_footer"))
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(item?.displayName(fallback: language.text("patch.title")) ?? language.text("patch.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if isBusyAny {
                    ProgressView()
                } else if !isWorkspaceProject, item?.canInspectContents == true {
                    Button(language.text("patch.edit")) { showEditor = true }
                        .disabled(item?.project == nil)
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            if let item, let project = item.project {
                PatchProjectEditorView(
                    existingProject: project,
                    passwordIsProtected: item.summary.isPasswordProtected
                ) { updatedProject, _ in
                    store.update(project: updatedProject)
                }
            }
        }
        .sheet(item: $editingRule) { rule in
            PatchRuleEditorView(rule: rule) { updatedRule in
                updateRule(updatedRule)
            }
        }
        .confirmationDialog(
            language.text("patch.apply_confirm_title"),
            isPresented: $showApplyConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.apply")) { apply() }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("patch.apply_confirm_message"))
        }
        .confirmationDialog(
            language.text("patch.restore_confirm_title"),
            isPresented: $showRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.restore"), role: .destructive) { prepareRestore() }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("patch.restore_confirm_message"))
        }
        .confirmationDialog(
            language.text("patch.restore_changed_title"),
            isPresented: $showChangedRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.restore_changed_action"), role: .destructive) {
                restore(allowChangedTargets: true)
            }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(changedRestoreMessage)
        }
        .confirmationDialog(
            language.text("patch.reset_confirm_title"),
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.reset"), role: .destructive) { resetToAppliedState() }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("patch.reset_confirm_message"))
        }
        .alert(item: $actionAlert) { alert in
            Alert(
                title: Text(language.text(alert.titleKey)),
                message: Text(alert.message(language: language)),
                dismissButton: .default(Text(language.text("common.ok")))
            )
        }
        .sheet(item: $shareRequest) { request in
            PatchActivityView(items: [request.url])
                .ignoresSafeArea()
        }
    }

    private func actionLabel(_ key: String, systemImage: String) -> some View {
        Label(language.text(key), systemImage: systemImage)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func patchInfoRow(
        label: String,
        value: String
    ) -> some View {
        patchInfoRow(label: label) {
            Text(value)
                .foregroundStyle(.primary)
        }
    }

    private func patchInfoRow<Content: View>(
        label: String,
        @ViewBuilder value: () -> Content
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 16)
            value()
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .padding(.vertical, 5)
    }

    private func ruleSummary(_ rule: PatchRule) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(rule.bundleID)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(rule.relativePath)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Label(rule.replacementFilename, systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(AppTheme.accent)
        }
        .padding(.vertical, 3)
    }

    private func updateRule(_ updatedRule: PatchRule) {
        guard var project = item?.project,
              let index = project.rules.firstIndex(where: { $0.id == updatedRule.id }) else {
            return
        }
        project.rules[index] = updatedRule
        project.updatedAt = Date()
        do {
            try PatchPackageCodec.validate(project)
            store.update(project: project)
        } catch let error as PatchPackageError {
            actionAlert = PatchStoreAlert(
                titleKey: "common.failed",
                messageKey: error.localizationKey,
                messageArgument: error.localizationArgument
            )
        } catch {
            actionAlert = PatchStoreAlert(
                titleKey: "common.failed",
                messageKey: "patch.error.invalid_project"
            )
        }
    }

    private func apply() {
        guard let item, let baseProject = item.project else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                let project = item.isWorkspaceSchema && item.canInspectContents
                    ? try PatchProjectLibrary.synchronizeWorkspace(item: item)
                    : baseProject
                _ = try DevicePatchService.apply(project: project)
                await MainActor.run {
                    store.reload()
                    store.refreshActivationStates()
                    isWorking = false
                    actionAlert = PatchStoreAlert(titleKey: "common.done", messageKey: "patch.applied_message")
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(titleKey: "common.failed", messageKey: "patch.error.apply")
                }
            }
        }
    }

    private func prepareExport() {
        guard let item else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                if item.isWorkspaceSchema, item.canInspectContents {
                    _ = try PatchProjectLibrary.synchronizeWorkspace(item: item)
                }
                await MainActor.run {
                    store.reload()
                    isWorking = false
                    shareRequest = PatchShareRequest(url: item.packageURL)
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: "patch.error.invalid_project"
                    )
                }
            }
        }
    }

    private var changedRestoreMessage: String {
        guard item?.project?.isPrivate != true || item?.isAuthorCopy == true else {
            return language.text(
                "patch.restore_changed_private_message",
                Int64(restoreChangedPaths.count)
            )
        }
        var visiblePaths = restoreChangedPaths.prefix(5).joined(separator: "\n")
        if restoreChangedPaths.count > 5 {
            visiblePaths += "\n…"
        }
        return language.text(
            "patch.restore_changed_message",
            Int64(restoreChangedPaths.count),
            visiblePaths
        )
    }

    private func prepareRestore() {
        guard let receipt else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                let inspection = try DevicePatchService.inspectRestore(receipt: receipt)
                if inspection.changedTargets.isEmpty {
                    try DevicePatchService.restore(receipt: receipt)
                    await MainActor.run {
                        store.refreshActivationStates()
                        isWorking = false
                        actionAlert = PatchStoreAlert(
                            titleKey: "common.done",
                            messageKey: "patch.restored_message"
                        )
                    }
                } else {
                    await MainActor.run {
                        isWorking = false
                        restoreChangedPaths = inspection.changedTargets.map(\.displayPath)
                        showChangedRestoreConfirmation = true
                    }
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: "patch.error.restore"
                    )
                }
            }
        }
    }

    private func restore(allowChangedTargets: Bool) {
        guard let receipt else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                try DevicePatchService.restore(
                    receipt: receipt,
                    allowChangedTargets: allowChangedTargets
                )
                await MainActor.run {
                    store.refreshActivationStates()
                    isWorking = false
                    actionAlert = PatchStoreAlert(titleKey: "common.done", messageKey: "patch.restored_message")
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(titleKey: "common.failed", messageKey: "patch.error.restore")
                }
            }
        }
    }

    private func resetToAppliedState() {
        guard let receipt, let project = item?.project else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                try DevicePatchService.resetToAppliedState(
                    receipt: receipt,
                    project: project
                )
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.done",
                        messageKey: "patch.reset_message"
                    )
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: "patch.error.reset"
                    )
                }
            }
        }
    }

    private func privateErrorKey(for error: PatchPackageError) -> String {
        guard item?.project?.isPrivate == true,
              item?.isAuthorCopy == false else {
            return error.localizationKey
        }
        return "patch.error.private_operation"
    }

    private func privateErrorArgument(for error: PatchPackageError) -> String? {
        guard item?.project?.isPrivate == true,
              item?.isAuthorCopy == false else {
            return error.localizationArgument
        }
        return nil
    }
}

private struct ModSkinInspectionSummary {
    let targetGameLabel: String
    let characterSlotLabel: String
    let totalBytesText: String
    let skinSignature: String
    let previewImages: [UIImage]
}

private enum ModSkinInspector {
    static func summarize(project: PatchProject, language: AppLanguage) -> ModSkinInspectionSummary {
        let bundles = project.allBundleIdentifiers
        let targetGameLabel: String
        if bundles.contains("com.garena.ffvn") {
            targetGameLabel = "Free Fire VN (com.garena.ffvn)"
        } else {
            targetGameLabel = bundles.joined(separator: ", ")
        }

        let joinedNames = project.rules
            .map { $0.relativePath + " " + $0.replacementFilename }
            .joined(separator: " ")
            .lowercased()
        let characterSlotLabel: String
        if joinedNames.contains("character_alok") {
            characterSlotLabel = language.text("modskin.slot_alok")
        } else if joinedNames.contains("avatar") {
            characterSlotLabel = language.text("modskin.slot_avatar")
        } else {
            characterSlotLabel = language.text("modskin.slot_generic")
        }

        let totalBytes = project.rules.reduce(Int64(0)) { $0 + Int64($1.replacementData.count) }
        let totalBytesText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)

        var hasher = SHA256()
        for rule in project.rules {
            hasher.update(data: rule.replacementData)
        }
        let digest = hasher.finalize()
        let skinSignature = digest.prefix(4).map { String(format: "%02X", $0) }.joined()

        let previewImages = project.rules.compactMap { UIImage(data: $0.replacementData) }

        return ModSkinInspectionSummary(
            targetGameLabel: targetGameLabel,
            characterSlotLabel: characterSlotLabel,
            totalBytesText: totalBytesText,
            skinSignature: skinSignature,
            previewImages: previewImages
        )
    }

    static func assetFormatLabel(for data: Data, language: AppLanguage) -> String {
        if data.starts(with: Data("UnityFS".utf8)) {
            let headerChunk = data.prefix(64)
            let rawText = String(decoding: headerChunk, as: UTF8.self)
            let parts = rawText.split(separator: "\0").map(String.init)
            let engine = parts.dropFirst(2).first ?? "Unity"
            return language.text("modskin.format_unity", engine)
        }
        if UIImage(data: data) != nil {
            return language.text("modskin.format_image")
        }
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        return language.text("modskin.format_binary", sizeText)
    }

    static func assetShortDescription(for rule: PatchRule, language: AppLanguage) -> String {
        let lower = rule.replacementFilename.lowercased()
        if lower.contains("character_alok") {
            return language.text("modskin.asset_alok")
        }
        if lower.contains("optionalab_avatar") {
            return language.text("modskin.asset_avatar")
        }
        return rule.replacementFilename
    }

    static func extractedStrings(from data: Data, limit: Int = 24) -> [String] {
        var results: [String] = []
        var seen = Set<String>()
        var current: [UInt8] = []
        let scanSlice = data.prefix(4096)

        func flush() {
            if current.count >= 4 {
                let s = String(bytes: current, encoding: .ascii) ?? ""
                if !s.isEmpty, seen.insert(s).inserted {
                    results.append(s)
                }
            }
            current.removeAll(keepingCapacity: true)
        }

        for byte in scanSlice {
            if (byte >= 48 && byte <= 57)
                || (byte >= 65 && byte <= 90)
                || (byte >= 97 && byte <= 122)
                || byte == 95 || byte == 46 || byte == 45 || byte == 47 {
                current.append(byte)
            } else {
                flush()
                if results.count >= limit { break }
            }
        }
        flush()
        return Array(results.prefix(limit))
    }

    static func hexPreview(from data: Data, byteLimit: Int = 256) -> String {
        let slice = data.prefix(byteLimit)
        var lines: [String] = []
        var offset = 0
        while offset < slice.count {
            let end = min(offset + 16, slice.count)
            let row = slice[offset..<end]
            let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
                .padding(toLength: 47, withPad: " ", startingAt: 0)
            let ascii = row.map { (32...126).contains($0) ? String(UnicodeScalar($0)) : "." }.joined()
            lines.append(String(format: "%04X  ", offset) + hex + "  " + ascii)
            offset += 16
        }
        return lines.joined(separator: "\n")
    }
}

private struct ModSkinPreviewSection: View {
    @Environment(\.appLanguage) private var language
    let title: String
    let project: PatchProject
    let isApplied: Bool

    private var summary: ModSkinInspectionSummary {
        ModSkinInspector.summarize(project: project, language: language)
    }

    var body: some View {
        let info = summary
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AppRowIcon(
                        systemName: "tshirt.fill",
                        tint: AppTheme.success,
                        symbolSize: 19,
                        frameSize: 44
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Text(info.characterSlotLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.accentSoft)
                    }
                    Spacer(minLength: 4)
                    Text("#\(info.skinSignature)")
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(AppTheme.success)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(AppTheme.success.opacity(0.14), in: Capsule())
                }

                if !info.previewImages.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(info.previewImages.enumerated()), id: \.offset) { _, image in
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 112, height: 112)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                }

                VStack(spacing: 10) {
                    if info.previewImages.isEmpty {
                        ModSkin3DStageView(project: project, isApplied: isApplied)
                    }

                    VStack(spacing: 6) {
                        modSkinMetaRow(label: language.text("modskin.target_game"), value: info.targetGameLabel)
                        modSkinMetaRow(
                            label: language.text("modskin.asset_count"),
                            value: "\(language.text("projects.files_count_short", Int64(project.rules.count))) · \(info.totalBytesText)"
                        )
                        modSkinMetaRow(label: language.text("modskin.skin_code"), value: info.skinSignature)
                    }
                    .padding(10)
                    .background(AppTheme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(language.text("modskin.section_title"))
        }
    }

    private func modSkinMetaRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct ModSkinRuleInspectorSheet: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    let rule: PatchRule

    private var sha256Full: String {
        SHA256.hash(data: rule.replacementData)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private var extractedStrings: [String] {
        ModSkinInspector.extractedStrings(from: rule.replacementData)
    }

    var body: some View {
        NavigationStack {
            List {
                if let image = UIImage(data: rule.replacementData) {
                    Section(language.text("modskin.preview_images")) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                Section(language.text("modskin.asset_info")) {
                    LabeledContent(language.text("modskin.asset_type"), value: ModSkinInspector.assetShortDescription(for: rule, language: language))
                    LabeledContent(language.text("modskin.asset_format"), value: ModSkinInspector.assetFormatLabel(for: rule.replacementData, language: language))
                    LabeledContent(
                        language.text("modskin.asset_size"),
                        value: ByteCountFormatter.string(
                            fromByteCount: Int64(rule.replacementData.count),
                            countStyle: .file
                        )
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text(language.text("modskin.target_path"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(rule.bundleID)/\(rule.relativePath)")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SHA-256")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(sha256Full)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                }

                if !extractedStrings.isEmpty {
                    Section(language.text("modskin.header_strings")) {
                        Text(extractedStrings.joined(separator: "  ·  "))
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }

                Section(language.text("modskin.hex_preview")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(ModSkinInspector.hexPreview(from: rule.replacementData))
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(rule.replacementFilename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("common.close")) { dismiss() }
                }
            }
        }
    }
}

private struct PatchPowerSwitch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isOn: Bool
    let isLoading: Bool
    let accessibilityLabel: String
    let onToggle: (Bool) -> Void

    var body: some View {
        Button {
            guard !isLoading else { return }
            onToggle(!isOn)
        } label: {
            ZStack {
                Capsule()
                    .fill(
                        isOn
                            ? LinearGradient(
                                colors: [AppTheme.success, AppTheme.success.opacity(0.82)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            : LinearGradient(
                                colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                isOn ? Color.white.opacity(0.35) : Color.white.opacity(0.18),
                                lineWidth: 1
                            )
                    }

                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    HStack {
                        if isOn { Spacer(minLength: 0) }
                        Circle()
                            .fill(Color.white)
                            .frame(width: 24, height: 24)
                            .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                        if !isOn { Spacer(minLength: 0) }
                    }
                    .padding(.horizontal, 3)
                }
            }
            .frame(width: 52, height: 30)
            .padding(6)
            .contentShape(Rectangle())
            .animation(
                reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78),
                value: isOn
            )
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isOn ? "1" : "0")
    }
}

private struct PatchShareRequest: Identifiable {
    let id = UUID()
    let url: URL
}

private struct PatchActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}
