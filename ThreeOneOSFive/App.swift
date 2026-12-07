import SwiftUI

@main
struct ThreeOneOSFiveApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var keyAuthManager = KeyAuthManager()
    @StateObject private var languageStore = LanguageSettingsStore()
    @StateObject private var patchDraftCoordinator = PatchDraftCoordinator()
    @StateObject private var fileOperationCoordinator = FileOperationCoordinator()
    @StateObject private var patchStore = PatchProjectStore()
    @State private var showOnboarding = OnboardingStore.shouldShow()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        p3105_rasp_bootstrap()
        setupLogCapture()
        log("app: Ben App Vip launching — iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) \(AppInfo.machineName)")
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if case .unlocked(let ticket) = keyAuthManager.phase,
                   SecCoreBridge.shared.isActiveTicketValid(ticket) {
                    ZStack {
                        ContentView()
                            .environmentObject(appState)
                            .environmentObject(keyAuthManager)
                            .environmentObject(languageStore)
                            .environmentObject(patchDraftCoordinator)
                            .environmentObject(fileOperationCoordinator)
                            .environmentObject(patchStore)
                            .environment(\.appLanguage, languageStore.language)
                            .environment(\.locale, languageStore.language.locale)
                            .opacity(showOnboarding ? 0 : 1)
                            .allowsHitTesting(!showOnboarding)

                        if showOnboarding {
                            OnboardingView {
                                OnboardingStore.markCompleted()
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                    showOnboarding = false
                                }
                                appState.detectSupport()
                            }
                            .environmentObject(languageStore)
                            .environment(\.appLanguage, languageStore.language)
                            .environment(\.locale, languageStore.language.locale)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .scale(scale: 0.98))
                            )
                            .zIndex(1)
                        }
                    }
                    .onAppear {
                        if !showOnboarding {
                            appState.detectSupport()
                        }
                        triggerRemotePatchSync()
                    }
                    .onOpenURL { url in
                        patchDraftCoordinator.presentImport(url)
                    }
                } else {
                    KeyGatekeeperView(manager: keyAuthManager)
                        .environment(\.appLanguage, languageStore.language)
                        .environment(\.locale, languageStore.language.locale)
                }
            }
            .onAppear {
                keyAuthManager.startIfNeeded()
            }
            .onChange(of: keyAuthManager.phase) { phase in
                if case .unlocked = phase {
                    triggerRemotePatchSync()
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    keyAuthManager.handleForegroundReturn()
                    if case .unlocked = keyAuthManager.phase {
                        triggerRemotePatchSync()
                    }
                    if !showOnboarding {
                        appState.detectSupport()
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    private func triggerRemotePatchSync() {
        guard case .unlocked(let ticket) = keyAuthManager.phase,
              SecCoreBridge.shared.isActiveTicketValid(ticket) else {
            return
        }
        patchStore.syncRemotePatches(
            apiHost: SecCoreBridge.apiHost,
            deviceFP: keyAuthManager.deviceFP,
            licenseKey: KeychainLicenseVault.loadLicenseKey() ?? ""
        )
    }
}

class AppState: ObservableObject {
    @Published var exploitStatus: ExploitStatus = .notStarted
    @Published var unsupportedMessage: String?
    @Published var kernelExploitRunning = false

    private var autoRunAttempted = false

    var kernelExploitApplicable: Bool {
        KernelExploit.isApplicable(
            major: AppInfo.versionTuple.major,
            minor: AppInfo.versionTuple.minor,
            patch: AppInfo.versionTuple.patch,
            build: AppInfo.osBuild
        )
    }

    var isSupported: Bool { unsupportedMessage == nil }

    func detectSupport() {
        let v = AppInfo.versionTuple
        let supported = ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--simulate-access") {
            exploitStatus = .success(method: "Simulator preview")
        }
#endif

        unsupportedMessage = supported ? nil : "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))"
        if let unsupportedMessage {
            exploitStatus = .unsupported(unsupportedMessage)
            return
        }

        let applicable = KernelExploit.isApplicable(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
        guard applicable else {
            if ExploitSupportPolicy.supportsWorseQuery(
                major: v.major,
                minor: v.minor,
                patch: v.patch,
                build: AppInfo.osBuild
            ) {
                exploitStatus = .success(method: "worse_query")
                WQWarmupAccess()
            }
            return
        }

        refreshKernelExploitStatus()
        maybeAutoRunKernelExploit()
    }

    private func maybeAutoRunKernelExploit() {
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed,
              !autoRunAttempted else { return }
        autoRunAttempted = true
        log("app: starting kernel exploit automatically")
        runKernelExploitIfNeeded()
    }

    private func refreshKernelExploitStatus() {
        guard !kernelExploitRunning else { return }

        // iOS < 26: kernel R/W success persists (no sandbox probe)
        // iOS >= 26: verify full sandbox escape is still active
        if KernelExploit.requiresSandboxEscape {
            if KernelExploit.hasSandboxAccess() {
                if !exploitStatus.isSuccess {
                    exploitStatus = .success(method: "kexploit")
                    log("app: existing sandbox access is still active; skipping kernel exploit")
                }
            } else if exploitStatus.isSuccess {
                exploitStatus = .notStarted
                log("app: sandbox access is no longer active")
            }
        }
    }

    func runKernelExploitIfNeeded() {
        refreshKernelExploitStatus()
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        kernelExploitRunning = true
        exploitStatus = .notStarted
        log("app: running kernel exploit on background...")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = KernelExploit.run()
            DispatchQueue.main.async {
                self.kernelExploitRunning = false
                if ok {
                    self.exploitStatus = .success(method: "kexploit")
                    if KernelExploit.requiresSandboxEscape {
                        log("app: kernel exploit success — sandbox access verified")
                    } else {
                        log("app: kernel exploit success — kernel access active")
                    }
                } else {
                    self.exploitStatus = .failed(method: "kexploit", code: -1)
                    log("app: kernel exploit failed — relaunch the app before retrying")
                }
            }
        }
    }
}
