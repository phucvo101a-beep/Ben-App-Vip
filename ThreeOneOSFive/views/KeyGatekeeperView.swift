import SwiftUI

enum GateTimeFormatter {
    static func clampedRemainingSeconds(until expiresAt: Date?, now: Date = Date()) -> Int64 {
        guard let expiresAt else { return 0 }
        let raw = expiresAt.timeIntervalSince(now).rounded(.down)
        guard raw.isFinite, raw > 0 else { return 0 }
        let maxSafe = Double(Int64.max / 2)
        return raw >= maxSafe ? Int64.max / 2 : Int64(raw)
    }

    static func format(remainingSeconds: Int64, isPermanent: Bool, language: AppLanguage) -> String {
        if isPermanent {
            return language.text("gate.permanent_label")
        }
        let secs = max(0, remainingSeconds)
        let days = secs / 86_400
        let hours = (secs % 86_400) / 3_600
        let mins = (secs % 3_600) / 60
        let remSecs = secs % 60
        let clock = String(format: "%02d:%02d:%02d", Int(hours), Int(mins), Int(remSecs))
        if days > 0 {
            return "\(days) \(language.text("gate.days_short")) · \(clock)"
        }
        return clock
    }
}

/// Self-updating countdown label isolated from parent view hierarchies so 1s ticks never re-render tabs or scroll views.
struct LiveLicenseCountdownText: View {
    let expiresAt: Date?
    let isPermanent: Bool
    let language: AppLanguage

    var body: some View {
        if isPermanent {
            Text(language.text("gate.permanent_label"))
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = GateTimeFormatter.clampedRemainingSeconds(until: expiresAt, now: context.date)
                Text(GateTimeFormatter.format(
                    remainingSeconds: remaining,
                    isPermanent: false,
                    language: language
                ))
            }
        }
    }
}

struct MenuModuleSpec: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let detail: String
    let category: String
    let defaultEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, detail, category
        case defaultEnabled = "default_enabled"
    }
}

struct MenuV4Manifest: Codable, Equatable {
    let schema: Int
    let menuName: String
    let presetFile: String
    let targetGame: String
    let version: String
    let modules: [MenuModuleSpec]

    enum CodingKeys: String, CodingKey {
        case schema, version, modules
        case menuName = "menu_name"
        case presetFile = "preset_file"
        case targetGame = "target_game"
    }
}

enum SecurityGatePhase: Equatable {
    case checking
    case connectionError(String)
    case serverClosed(String)
    case deviceBanned(String)
    case forceUpdate(message: String, minVersion: String, latestVersion: String, downloadURL: String)
    case tampered(String)
    case requiresKey(message: String?)
    case unlocked(ticket: String)
}

@MainActor
final class KeyAuthManager: ObservableObject {
    @Published var phase: SecurityGatePhase = .checking
    @Published var licenseInfo: SecLicenseInfo?
    @Published var deviceFP: String = ""
    @Published private(set) var licenseExpiresAt: Date?
    @Published var isSubmitting: Bool = false
    @Published var presetStatuses: [String: SecPresetStatus] = [:]

    private var watchdogTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var started = false
    private var isHeartbeatInFlight = false
    private var lastForegroundHeartbeatAt: Date = .distantPast

    func startIfNeeded() {
        guard !started else { return }
        started = true
        bootstrap()
    }

    func retry() {
        bootstrap()
    }

    func handleForegroundReturn() {
        guard started else {
            startIfNeeded()
            return
        }
        switch phase {
        case .unlocked(let ticket):
            if !SecCoreBridge.shared.isActiveTicketValid(ticket) {
                lockWithSessionWipe(message: nil)
                bootstrap()
                return
            }
            if !isHeartbeatInFlight, Date().timeIntervalSince(lastForegroundHeartbeatAt) >= 10 {
                lastForegroundHeartbeatAt = Date()
                Task { await performHeartbeat() }
            }
        case .checking:
            break
        default:
            bootstrap()
        }
    }

    func submitKey(_ rawKey: String) {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        Task {
            await performActivation(key: trimmed, isAuto: false)
        }
    }

    func logout() {
        KeychainLicenseVault.clearLicenseKey()
        lockWithSessionWipe(message: nil)
    }

    func formattedRemainingTime(language: AppLanguage, now: Date = Date()) -> String {
        if licenseInfo?.isPermanent == true {
            return language.text("gate.permanent_label")
        }
        let secs = GateTimeFormatter.clampedRemainingSeconds(until: licenseExpiresAt, now: now)
        return GateTimeFormatter.format(
            remainingSeconds: secs,
            isPermanent: false,
            language: language
        )
    }

    private func bootstrap() {
        cancelTimers()
        phase = .checking
        startWatchdog()

        Task {
            let fp = await Task.detached(priority: .userInitiated) {
                SecCoreBridge.shared.deviceFingerprint()
            }.value
            if self.deviceFP != fp {
                self.deviceFP = fp
            }

            if SecCoreBridge.shared.tamperDetected() {
                self.cancelWatchdog()
                self.lockWithSessionWipe(tamperMessage: "Runtime environment integrity check failed.")
                return
            }

            let resp = await Task.detached(priority: .userInitiated) {
                SecCoreBridge.shared.preflight()
            }.value
            self.cancelWatchdog()

            if !resp.ok {
                self.handleNonOkResponse(resp, isAuto: true)
                return
            }

            guard SecCoreBridge.shared.verifyEnvelopeEd25519(response: resp) else {
                self.lockWithSessionWipe(tamperMessage: "Server response signature verification failed.")
                return
            }

            self.presetStatuses = resp.presetStatuses

            if let terminalPhase = self.terminalPhase(from: resp) {
                self.lockSessionOnly()
                self.phase = terminalPhase
                return
            }

            if let savedKey = KeychainLicenseVault.loadLicenseKey(), !savedKey.isEmpty {
                await self.performActivation(key: savedKey, isAuto: true)
            } else {
                self.phase = .requiresKey(message: nil)
            }
        }
    }

    private func performActivation(key: String, isAuto: Bool) async {
        defer { isSubmitting = false }
        let resp = await Task.detached(priority: .userInitiated) {
            SecCoreBridge.shared.activate(licenseKey: key)
        }.value

        if !resp.ok {
            handleNonOkResponse(resp, isAuto: isAuto)
            return
        }

        guard SecCoreBridge.shared.verifyEnvelopeEd25519(response: resp) else {
            lockWithSessionWipe(tamperMessage: "Server signature forgery detected.")
            return
        }

        if presetStatuses != resp.presetStatuses {
            presetStatuses = resp.presetStatuses
        }

        if let terminalPhase = terminalPhase(from: resp) {
            lockSessionOnly()
            phase = terminalPhase
            return
        }

        let isAuthorized = resp.status == "ok"
            && resp.serverOpen
            && !resp.forceUpdate
            && (resp.license?.valid == true)
            && !resp.ticket.isEmpty
            && SecCoreBridge.shared.isActiveTicketValid(resp.ticket)

        if isAuthorized {
            KeychainLicenseVault.saveLicenseKey(key)
            if licenseInfo != resp.license {
                licenseInfo = resp.license
            }
            if resp.license?.isPermanent == true {
                licenseExpiresAt = nil
            } else {
                let secs = min(max(0, resp.license?.remainingSeconds ?? 0), Int64.max / 2)
                licenseExpiresAt = Date().addingTimeInterval(TimeInterval(secs))
            }
            phase = .unlocked(ticket: resp.ticket)
            lastForegroundHeartbeatAt = Date()
            startHeartbeatLoop()
            startCountdownLoop()
        } else {
            if isAuto {
                KeychainLicenseVault.clearLicenseKey()
            }
            lockWithSessionWipe(message: resp.message.isEmpty ? nil : resp.message)
        }
    }

    private func performHeartbeat() async {
        guard !isHeartbeatInFlight else { return }
        guard case .unlocked(let currentTicket) = phase else { return }
        if !SecCoreBridge.shared.isActiveTicketValid(currentTicket) {
            lockWithSessionWipe(message: nil)
            return
        }
        isHeartbeatInFlight = true
        lastForegroundHeartbeatAt = Date()
        defer { isHeartbeatInFlight = false }

        let resp = await Task.detached(priority: .utility) {
            SecCoreBridge.shared.heartbeat()
        }.value

        lastForegroundHeartbeatAt = Date()

        if !resp.ok {
            if resp.status == "tampered" || resp.code == "TAMPER_DETECTED" {
                lockWithSessionWipe(tamperMessage: resp.message)
            } else if resp.code == "NO_SESSION" {
                lockWithSessionWipe(message: resp.message)
            }
            return
        }

        guard SecCoreBridge.shared.verifyEnvelopeEd25519(response: resp) else {
            lockWithSessionWipe(tamperMessage: "Heartbeat signature verification failed.")
            return
        }

        if presetStatuses != resp.presetStatuses {
            presetStatuses = resp.presetStatuses
        }

        if let terminalPhase = terminalPhase(from: resp) {
            lockSessionOnly()
            phase = terminalPhase
            return
        }

        let stillValid = resp.status == "ok"
            && resp.serverOpen
            && !resp.forceUpdate
            && (resp.license?.valid == true)
            && !resp.ticket.isEmpty
            && SecCoreBridge.shared.isActiveTicketValid(resp.ticket)

        if stillValid {
            if licenseInfo != resp.license {
                licenseInfo = resp.license
            }
            if resp.license?.isPermanent == true {
                licenseExpiresAt = nil
            } else {
                let secs = min(max(0, resp.license?.remainingSeconds ?? 0), Int64.max / 2)
                licenseExpiresAt = Date().addingTimeInterval(TimeInterval(secs))
            }
            if case .unlocked(let prevTicket) = phase, prevTicket == resp.ticket {
                // Keep view identity steady when ticket is unchanged.
            } else {
                phase = .unlocked(ticket: resp.ticket)
            }
        } else {
            KeychainLicenseVault.clearLicenseKey()
            lockWithSessionWipe(message: resp.message.isEmpty ? nil : resp.message)
        }
    }

    private func terminalPhase(from resp: SecAuthResponse) -> SecurityGatePhase? {
        if resp.status == "tampered" || resp.code == "TAMPER_DETECTED" {
            return .tampered(resp.message)
        }
        if resp.status == "device_banned" || resp.code == "DEVICE_BANNED" {
            return .deviceBanned(resp.message)
        }
        if !resp.serverOpen || resp.status == "server_closed" || resp.code == "SERVER_CLOSED" {
            return .serverClosed(resp.message)
        }
        if resp.forceUpdate || resp.status == "force_update" || resp.code == "FORCE_UPDATE" {
            return .forceUpdate(
                message: resp.message,
                minVersion: resp.minVersion,
                latestVersion: resp.latestVersion,
                downloadURL: resp.downloadURL
            )
        }
        return nil
    }

    private func handleNonOkResponse(_ resp: SecAuthResponse, isAuto: Bool) {
        if resp.status == "tampered" || resp.code == "TAMPER_DETECTED" {
            lockWithSessionWipe(tamperMessage: resp.message)
            return
        }
        if resp.status == "network_error" || resp.status == "crypto_error" {
            lockSessionOnly()
            phase = .connectionError(resp.message)
            return
        }
        if isAuto {
            KeychainLicenseVault.clearLicenseKey()
        }
        lockWithSessionWipe(message: resp.message.isEmpty ? nil : resp.message)
    }

    private func lockSessionOnly() {
        cancelHeartbeatAndCountdown()
        SecCoreBridge.shared.wipeSession()
        licenseInfo = nil
        licenseExpiresAt = nil
    }

    private func lockWithSessionWipe(message: String?) {
        lockSessionOnly()
        phase = .requiresKey(message: message)
    }

    private func lockWithSessionWipe(tamperMessage: String) {
        lockSessionOnly()
        phase = .tampered(tamperMessage)
    }

    private func startWatchdog() {
        cancelWatchdog()
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if case .checking = self.phase {
                self.phase = .connectionError("Timed out verifying security status.")
            }
        }
    }

    private func cancelWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = nil
    }

    private func startHeartbeatLoop() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                guard !Task.isCancelled, let self else { break }
                await self.performHeartbeat()
            }
        }
    }

    private func startCountdownLoop() {
        countdownTask?.cancel()
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                guard case .unlocked = self.phase else { break }
                if self.licenseInfo?.isPermanent == true {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    continue
                }
                guard let expiresAt = self.licenseExpiresAt else {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    continue
                }
                let remaining = expiresAt.timeIntervalSinceNow
                if remaining <= 0 {
                    KeychainLicenseVault.clearLicenseKey()
                    self.lockWithSessionWipe(message: nil)
                    break
                }
                let sleepSec = min(max(remaining, 1.0), 30.0)
                try? await Task.sleep(nanoseconds: UInt64(sleepSec * 1_000_000_000))
            }
        }
    }

    private func cancelHeartbeatAndCountdown() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        countdownTask?.cancel()
        countdownTask = nil
    }

    private func cancelTimers() {
        cancelWatchdog()
        cancelHeartbeatAndCountdown()
    }
}

struct KeyGatekeeperView: View {
    @ObservedObject var manager: KeyAuthManager
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    @State private var keyInput: String = ""
    @State private var copiedFP: Bool = false

    var body: some View {
        ZStack {
            AppPageBackground()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    headerCard
                    mainCard
                    if !manager.deviceFP.isEmpty {
                        fingerprintCard
                    }
                }
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, AppTheme.pageInset)
                .padding(.vertical, 34)
            }
        }
    }

    private var headerCard: some View {
        VStack(spacing: 12) {
            AppLogo(size: 72)
            Text(AppBrand.name)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
            Text(language.text("gate.security_subtitle"))
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.subduedText)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var mainCard: some View {
        StudioPanel {
            switch manager.phase {
            case .checking:
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(AppTheme.accent)
                    Text(language.text("gate.checking_title"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(language.text("gate.checking_message"))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subduedText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)

            case .connectionError(let detail):
                statusBlock(
                    symbol: "wifi.exclamationmark",
                    tint: AppTheme.warning,
                    title: language.text("gate.connection_error_title"),
                    message: detail.isEmpty ? language.text("gate.connection_error_message") : detail,
                    buttonTitle: language.text("gate.retry_button")
                ) {
                    manager.retry()
                }

            case .serverClosed(let detail):
                statusBlock(
                    symbol: "lock.shield.fill",
                    tint: AppTheme.warning,
                    title: language.text("gate.server_closed_title"),
                    message: detail.isEmpty ? language.text("gate.server_closed_message") : detail,
                    buttonTitle: language.text("gate.retry_button")
                ) {
                    manager.retry()
                }

            case .deviceBanned(let detail):
                statusBlock(
                    symbol: "hand.raised.slash.fill",
                    tint: AppTheme.danger,
                    title: language.text("gate.device_banned_title"),
                    message: detail.isEmpty ? language.text("gate.device_banned_message") : detail,
                    buttonTitle: nil,
                    action: nil
                )

            case .tampered(let detail):
                statusBlock(
                    symbol: "exclamationmark.shield.fill",
                    tint: AppTheme.danger,
                    title: language.text("gate.tampered_title"),
                    message: detail.isEmpty ? language.text("gate.tampered_message") : detail,
                    buttonTitle: language.text("gate.retry_button")
                ) {
                    manager.retry()
                }

            case .forceUpdate(let message, let minVersion, let latestVersion, let downloadURL):
                VStack(spacing: 14) {
                    AppRowIcon(systemName: "arrow.down.app.fill", tint: AppTheme.info, symbolSize: 22, frameSize: 52)
                    Text(language.text("gate.force_update_title"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(message.isEmpty ? language.text("gate.force_update_message") : message)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subduedText)
                        .multilineTextAlignment(.center)
                    if !minVersion.isEmpty || !latestVersion.isEmpty {
                        Text("\(minVersion) -> \(latestVersion)")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(AppTheme.accentSoft)
                    }
                    if let url = URL(string: downloadURL), !downloadURL.isEmpty {
                        Button {
                            openURL(url)
                        } label: {
                            Text(language.text("gate.download_update"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.pageBackground)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(AppPressableStyle())
                    }
                    Button {
                        manager.retry()
                    } label: {
                        Text(language.text("gate.retry_button"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentSoft)
                    }
                }
                .frame(maxWidth: .infinity)

            case .requiresKey(let serverMessage):
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        AppRowIcon(systemName: "key.fill", tint: AppTheme.accent, symbolSize: 18, frameSize: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language.text("gate.enter_key_title"))
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                            Text(language.text("gate.enter_key_subtitle"))
                                .font(.caption)
                                .foregroundStyle(AppTheme.subduedText)
                        }
                    }

                    if let serverMessage, !serverMessage.isEmpty {
                        Text(serverMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.danger)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppTheme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    HStack(spacing: 8) {
                        TextField(language.text("gate.key_placeholder"), text: $keyInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled(true)
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(AppTheme.consoleBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(AppTheme.hairline, lineWidth: 1)
                            }

                        Button {
                            if let clip = UIPasteboard.general.string {
                                keyInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 42, height: 42)
                                .background(AppTheme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(AppPressableStyle())
                        .accessibilityLabel(language.text("gate.paste_key"))
                    }

                    Button {
                        manager.submitKey(keyInput)
                    } label: {
                        HStack(spacing: 8) {
                            if manager.isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(AppTheme.pageBackground)
                            }
                            Text(language.text("gate.activate_button"))
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(AppTheme.pageBackground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || manager.isSubmitting
                                ? AppTheme.accent.opacity(0.45)
                                : AppTheme.accent,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                    }
                    .buttonStyle(AppPressableStyle())
                    .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || manager.isSubmitting)
                }

            case .unlocked:
                EmptyView()
            }
        }
    }

    private var fingerprintCard: some View {
        StudioPanel(padding: 13) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text("gate.device_id_label"))
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(1.1)
                        .foregroundStyle(AppTheme.accentSoft)
                    Text(manager.deviceFP)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.subduedText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button {
                    UIPasteboard.general.string = manager.deviceFP
                    copiedFP = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copiedFP = false
                    }
                } label: {
                    Image(systemName: copiedFP ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(copiedFP ? AppTheme.success : AppTheme.accent)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(AppPressableStyle())
            }
        }
    }

    private func statusBlock(
        symbol: String,
        tint: Color,
        title: String,
        message: String,
        buttonTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(spacing: 14) {
            AppRowIcon(systemName: symbol, tint: tint, symbolSize: 22, frameSize: 52)
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppTheme.subduedText)
                .multilineTextAlignment(.center)
            if let buttonTitle, let action {
                Button(action: action) {
                    Text(buttonTitle)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.pageBackground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(AppPressableStyle())
            }
        }
        .frame(maxWidth: .infinity)
    }
}

@MainActor
final class MenuAuthManager: ObservableObject {
    @Published var phase: SecurityGatePhase = .requiresKey(message: nil)
    @Published var licenseInfo: SecLicenseInfo?
    @Published private(set) var licenseExpiresAt: Date?
    @Published var isSubmitting: Bool = false
    @Published var isApplyingMenu: Bool = false
    @Published var isMenuActive: Bool = false
    @Published var maintenanceMessage: String?
    @Published var manifest: MenuV4Manifest?
    @Published var enabledModuleIDs: Set<String> = []

    static let menuPresetFileName = "PHUCVN EXE.v4"
    private static let v4ResourceName = "PHUCVN_EXE"
    private static let v4ResourceExtension = "v4"

    private var heartbeatTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var started = false
    private var isHeartbeatInFlight = false
    private var lastForegroundHeartbeatAt: Date = .distantPast

    var isUnlocked: Bool {
        if case .unlocked(let ticket) = phase {
            return manifest != nil && SecCoreBridge.shared.isMenuTicketValid(ticket)
        }
        return false
    }

    func formattedRemainingTime(language: AppLanguage, now: Date = Date()) -> String {
        if licenseInfo?.isPermanent == true {
            return language.text("gate.permanent_label")
        }
        let secs = GateTimeFormatter.clampedRemainingSeconds(until: licenseExpiresAt, now: now)
        return GateTimeFormatter.format(
            remainingSeconds: secs,
            isPermanent: false,
            language: language
        )
    }

    func setMenuActive(
        _ enabled: Bool,
        extraItems: [PatchLibraryItem] = [],
        patchStore: PatchProjectStore? = nil
    ) {
        guard !isApplyingMenu else { return }
        guard case .unlocked(let ticket) = phase,
              manifest != nil,
              maintenanceMessage == nil,
              SecCoreBridge.shared.isMenuTicketValid(ticket) else {
            lockAndWipe(message: nil)
            return
        }
        isApplyingMenu = true
        isMenuActive = enabled
        if enabled {
            enabledModuleIDs = Set(manifest?.modules.map(\.id) ?? [])
        } else {
            enabledModuleIDs = []
        }
        if let patchStore {
            for item in extraItems where !item.isLocked {
                let isApplied = patchStore.isApplied(item.id)
                if enabled && !isApplied {
                    patchStore.setEnabled(true, for: item)
                } else if !enabled && isApplied {
                    patchStore.setEnabled(false, for: item)
                }
            }
        }
        isApplyingMenu = false
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        if let saved = KeychainLicenseVault.loadMenuKey(), !saved.isEmpty {
            isSubmitting = true
            Task { await performMenuActivation(key: saved, isAuto: true) }
        }
    }

    func retry() {
        if let saved = KeychainLicenseVault.loadMenuKey(), !saved.isEmpty {
            isSubmitting = true
            Task { await performMenuActivation(key: saved, isAuto: true) }
        } else {
            maintenanceMessage = nil
            phase = .requiresKey(message: nil)
        }
    }

    func handleForegroundReturn() {
        guard started else {
            startIfNeeded()
            return
        }
        guard case .unlocked(let ticket) = phase else { return }
        if !SecCoreBridge.shared.isMenuTicketValid(ticket) {
            lockAndWipe(message: nil)
            return
        }
        if !isHeartbeatInFlight, Date().timeIntervalSince(lastForegroundHeartbeatAt) >= 15 {
            lastForegroundHeartbeatAt = Date()
            Task { await performMenuHeartbeat() }
        }
    }

    func submitKey(_ rawKey: String) {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        maintenanceMessage = nil
        Task { await performMenuActivation(key: trimmed, isAuto: false) }
    }

    func logout() {
        KeychainLicenseVault.clearMenuKey()
        lockAndWipe(message: nil)
    }

    private func performMenuActivation(key: String, isAuto: Bool) async {
        defer { isSubmitting = false }
        let resp = await Task.detached(priority: .userInitiated) {
            SecCoreBridge.shared.activateMenu(licenseKey: key)
        }.value

        applyMenuResponse(resp, submittedKey: key, isAuto: isAuto)
    }

    private func performMenuHeartbeat() async {
        guard !isHeartbeatInFlight else { return }
        guard case .unlocked(let ticket) = phase else { return }
        if !SecCoreBridge.shared.isMenuTicketValid(ticket) {
            lockAndWipe(message: nil)
            return
        }
        isHeartbeatInFlight = true
        lastForegroundHeartbeatAt = Date()
        defer { isHeartbeatInFlight = false }
        let resp = await Task.detached(priority: .utility) {
            SecCoreBridge.shared.heartbeatMenu()
        }.value
        lastForegroundHeartbeatAt = Date()
        if !resp.ok {
            if resp.status == "tampered" || resp.code == "TAMPER_DETECTED" || resp.code == "NO_SESSION" {
                lockAndWipe(message: resp.message.isEmpty ? nil : resp.message)
            }
            return
        }
        applyMenuResponse(resp, submittedKey: nil, isAuto: true)
    }

    private func applyMenuResponse(_ resp: SecAuthResponse, submittedKey: String?, isAuto: Bool) {
        if !resp.ok {
            if isAuto && resp.status != "network_error" && resp.status != "crypto_error" {
                KeychainLicenseVault.clearMenuKey()
            }
            lockAndWipe(message: resp.message.isEmpty ? nil : resp.message)
            return
        }
        guard SecCoreBridge.shared.verifyEnvelopeEd25519(response: resp) else {
            lockAndWipe(message: "Server signature verification failed.")
            return
        }
        let menuBID = SecCoreBridge.bundleIDHex(forPresetFileName: Self.menuPresetFileName)
        if let menuStatus = resp.presetStatuses[menuBID], menuStatus.status == "maintenance" {
            maintenanceMessage = menuStatus.message.isEmpty
                ? "Menu BEN APP VIP đang tạm bảo trì trên ServerKey."
                : menuStatus.message
            lockAndWipe(message: maintenanceMessage, preserveMaintenance: true)
            return
        }
        maintenanceMessage = nil

        let authorized = resp.status == "ok"
            && resp.serverOpen
            && !resp.forceUpdate
            && (resp.license?.valid == true)
            && !resp.ticket.isEmpty
            && SecCoreBridge.shared.isMenuTicketValid(resp.ticket)

        guard authorized, let decodedManifest = decryptBundledMenuManifest(ticket: resp.ticket) else {
            if isAuto {
                KeychainLicenseVault.clearMenuKey()
            }
            let fallbackMsg = resp.message.isEmpty
                ? "Không thể giải mã V4 container BEN APP VIP trên RAM."
                : resp.message
            lockAndWipe(message: fallbackMsg)
            return
        }

        if let submittedKey, !submittedKey.isEmpty {
            KeychainLicenseVault.saveMenuKey(submittedKey)
        }
        if licenseInfo != resp.license {
            licenseInfo = resp.license
        }
        if resp.license?.isPermanent == true {
            licenseExpiresAt = nil
        } else {
            let secs = min(max(0, resp.license?.remainingSeconds ?? 0), Int64.max / 2)
            licenseExpiresAt = Date().addingTimeInterval(TimeInterval(secs))
        }
        if manifest != decodedManifest {
            manifest = decodedManifest
        }
        if isMenuActive {
            enabledModuleIDs = Set(decodedManifest.modules.map(\.id))
        }
        if case .unlocked(let prevTicket) = phase, prevTicket == resp.ticket {
            // Keep UI steady if ticket did not rotate.
        } else {
            phase = .unlocked(ticket: resp.ticket)
        }
        lastForegroundHeartbeatAt = Date()
        startTimers()
    }

    private func decryptBundledMenuManifest(ticket: String) -> MenuV4Manifest? {
        guard let v4URL = Bundle.main.url(
            forResource: Self.v4ResourceName,
            withExtension: Self.v4ResourceExtension
        ), let rawData = try? Data(contentsOf: v4URL), !rawData.isEmpty else {
            return nil
        }
        guard let securePT = SecCoreBridge.shared.decryptMenuV4InRAM(assetData: rawData, ticket: ticket) else {
            return nil
        }
        defer { securePT.wipe() }
        var jsonCopy = securePT.toDataCopy()
        defer { secureWipeData(&jsonCopy) }
        return try? JSONDecoder().decode(MenuV4Manifest.self, from: jsonCopy)
    }

    private func lockAndWipe(message: String?, preserveMaintenance: Bool = false) {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        countdownTask?.cancel()
        countdownTask = nil
        SecCoreBridge.shared.wipeMenuSession()
        licenseInfo = nil
        licenseExpiresAt = nil
        manifest = nil
        isMenuActive = false
        isApplyingMenu = false
        enabledModuleIDs = []
        if !preserveMaintenance {
            maintenanceMessage = nil
        }
        phase = .requiresKey(message: message)
    }

    private func startTimers() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                guard !Task.isCancelled, let self else { break }
                await self.performMenuHeartbeat()
            }
        }
        countdownTask?.cancel()
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                guard case .unlocked = self.phase else { break }
                if self.licenseInfo?.isPermanent == true {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    continue
                }
                guard let expiresAt = self.licenseExpiresAt else {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    continue
                }
                let remaining = expiresAt.timeIntervalSinceNow
                if remaining <= 0 {
                    KeychainLicenseVault.clearMenuKey()
                    self.lockAndWipe(message: nil)
                    break
                }
                let sleepSec = min(max(remaining, 1.0), 30.0)
                try? await Task.sleep(nanoseconds: UInt64(sleepSec * 1_000_000_000))
            }
        }
    }
}
