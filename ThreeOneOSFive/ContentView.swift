import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var patchDraftCoordinator: PatchDraftCoordinator
    @EnvironmentObject private var patchStore: PatchProjectStore
    @StateObject private var menuAuthManager = MenuAuthManager()
    @State private var tabNavigation: AppTabNavigationState
    @State private var activeUtilitySheet: RootUtilitySheet?

    init() {
#if targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        let initialTab: Int
        if arguments.contains("--simulate-installed-tab")
            || arguments.contains("--simulate-patch-tab") {
            initialTab = AppSection.installed.rawValue
        } else if arguments.contains("--simulate-files-tab") {
            initialTab = AppSection.files.rawValue
        } else {
            initialTab = AppSection.home.rawValue
        }
        _tabNavigation = State(initialValue: AppTabNavigationState(selectedTab: initialTab))
        _activeUtilitySheet = State(
            initialValue: arguments.contains("--simulate-settings") ? .settings : nil
        )
#else
        _tabNavigation = State(initialValue: AppTabNavigationState())
        _activeUtilitySheet = State(initialValue: nil)
#endif
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularLayout
            } else {
                compactLayout
            }
        }
        .tint(AppTheme.accent)
        .preferredColorScheme(.dark)
        .imageScale(.medium)
        .environmentObject(menuAuthManager)
        .onChange(of: patchDraftCoordinator.request?.id) { requestID in
            if requestID != nil { selectSection(AppSection.installed.rawValue) }
        }
        .onChange(of: patchDraftCoordinator.importRequest?.id) { requestID in
            if requestID != nil { selectSection(AppSection.installed.rawValue) }
        }
        .onAppear {
            menuAuthManager.startIfNeeded()
            var updatedNavigation = tabNavigation
            updatedNavigation.reconcileSelection(with: featureVisibility)
            tabNavigation = updatedNavigation
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                menuAuthManager.handleForegroundReturn()
            }
        }
        .sheet(item: $activeUtilitySheet) { sheet in
            switch sheet {
            case .settings:
                SettingsView()
            case .logs:
                LogView()
            }
        }
    }

    private var compactLayout: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(featureVisibility.visibleSections) { section in
                    sectionContent(section)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(selectedVisibleSection == section ? 1 : 0)
                        .allowsHitTesting(selectedVisibleSection == section)
                        .accessibilityHidden(selectedVisibleSection != section)
                        .zIndex(selectedVisibleSection == section ? 1 : 0)
                        .transaction { $0.animation = nil }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            StudioTabBar(
                sections: featureVisibility.visibleSections,
                selectedTab: tabSelection
            )
        }
        .background { AppPageBackground() }
        .patchStorePresentation(patchStore)
    }

    private var regularLayout: some View {
        NavigationSplitView {
            List {
                ForEach(featureVisibility.visibleSections) { section in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectSection(section.rawValue)
                        }
                    } label: {
                        Label(language.text(section.titleKey), systemImage: section.systemImage)
                            .fontWeight(section.rawValue == tabNavigation.selectedTab ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        section.rawValue == tabNavigation.selectedTab
                            ? AppTheme.accent.opacity(0.14)
                            : Color.clear
                    )
                    .accessibilityAddTraits(
                        section.rawValue == tabNavigation.selectedTab ? .isSelected : []
                    )
                }
            }
            .navigationTitle(AppBrand.name)
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 300)
        } detail: {
            sectionContent(selectedVisibleSection)
                .id(selectedVisibleSection.rawValue)
        }
        .navigationSplitViewStyle(.balanced)
        .patchStorePresentation(patchStore)
    }

    @ViewBuilder
    private func sectionContent(_ section: AppSection) -> some View {
        switch section {
        case .home:
            HomeDashboardView(
                isActive: selectedVisibleSection == .home,
                onSelectSection: { selectSection($0.rawValue) },
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        case .installed:
            PatchProjectsView(
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        case .files:
            AppDataBrowserView(
                tabSession: filesTabSession,
                isActive: selectedVisibleSection == .files,
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        }
    }

    private var tabSelection: Binding<Int> {
        Binding(
            get: { tabNavigation.selectedTab },
            set: { selectSection($0) }
        )
    }

    private var filesTabSession: Binding<FilesTabSession> {
        Binding(
            get: { tabNavigation.filesTabs },
            set: { newSession in
                var updatedNavigation = tabNavigation
                updatedNavigation.setFilesTabs(newSession)
                tabNavigation = updatedNavigation
            }
        )
    }

    private func selectSection(_ newSelection: Int) {
        var updatedNavigation = tabNavigation
        updatedNavigation.select(newSelection)
        tabNavigation = updatedNavigation
    }

    private var featureVisibility: FeatureVisibility { FeatureVisibility() }

    private var selectedVisibleSection: AppSection {
        let selected = AppSection(rawValue: tabNavigation.selectedTab)
        return selected.flatMap {
            featureVisibility.isVisible($0) ? $0 : nil
        } ?? .home
    }

    private func openSettings() {
        activeUtilitySheet = .settings
    }

    private func openLogs() {
        activeUtilitySheet = .logs
    }
}

private enum RootUtilitySheet: String, Identifiable {
    case settings
    case logs

    var id: String { rawValue }
}

private struct StudioTabBar: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace
    let sections: [AppSection]
    @Binding var selectedTab: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(sections) { section in
                let isSelected = selectedTab == section.rawValue
                Button {
                    guard !isSelected else { return }
                    selectedTab = section.rawValue
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 14, weight: isSelected ? .bold : .medium))
                            .symbolRenderingMode(.hierarchical)
                        Text(language.text(section.titleKey))
                            .font(.system(size: 9, weight: isSelected ? .bold : .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(isSelected ? Color.white : AppTheme.subduedText.opacity(0.75))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(0.22),
                                            AppTheme.silverGlow.opacity(0.10)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .matchedGeometryEffect(id: "studio-tab-selection", in: selectionNamespace)
                                .overlay {
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.36), lineWidth: 0.9)
                                }
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(AppPressableStyle())
                .accessibilityLabel(language.text(section.titleKey))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: selectedTab)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule()
                        .fill(AppTheme.consoleBackground.opacity(0.82))
                }
                .overlay {
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), AppTheme.silverGlow.opacity(0.10), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                }
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        }
        .padding(.horizontal, 26)
        .padding(.top, 5)
        .padding(.bottom, 4)
    }
}
