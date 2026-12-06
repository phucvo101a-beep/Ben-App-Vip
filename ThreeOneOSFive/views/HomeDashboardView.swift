import SwiftUI

struct HomeDashboardView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var keyAuthManager: KeyAuthManager
    @State private var hasAppeared = true
    @State private var heroLightProgress: CGFloat = -1.15
    @State private var heroOrbitRotation: Double = -5
    @State private var heroAuraScale: CGFloat = 1
    @State private var entranceGeneration = 0

    let isActive: Bool
    let onSelectSection: (AppSection) -> Void
    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    heading.appEntrance(isVisible: hasAppeared, delay: 0.00)
                    heroPanel.appEntrance(isVisible: hasAppeared, delay: 0.04)
                    licenseOverview.appEntrance(isVisible: hasAppeared, delay: 0.07)
                    deviceOverview.appEntrance(isVisible: hasAppeared, delay: 0.10)
                    quickAccess.appEntrance(isVisible: hasAppeared, delay: 0.14)
                    maintenancePanel.appEntrance(isVisible: hasAppeared, delay: 0.19)
                    footer.appEntrance(isVisible: hasAppeared, delay: 0.24)
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, AppTheme.pageInset)
                .padding(.top, 13)
                .padding(.bottom, 28)
            }
            .background(Color.clear)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                hasAppeared = true
                if isActive { playEntrySequence() }
            }
            .onChange(of: isActive) { active in
                if active {
                    hasAppeared = true
                    playEntrySequence()
                } else {
                    entranceGeneration += 1
                    heroLightProgress = -1.15
                }
            }
        }
    }

    private func playEntrySequence() {
        entranceGeneration += 1
        let sequence = entranceGeneration
        hasAppeared = true
        heroLightProgress = -1.15
        guard !reduceMotion else {
            heroOrbitRotation = -5
            heroAuraScale = 1
            return
        }
        DispatchQueue.main.async {
            guard sequence == entranceGeneration, isActive else { return }
            withAnimation(.easeInOut(duration: 1.25)) {
                heroLightProgress = 1.18
            }
            withAnimation(.spring(response: 0.75, dampingFraction: 0.82)) {
                heroOrbitRotation = 4
                heroAuraScale = 1.04
            }
        }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            AppLogo(size: 48)

            VStack(alignment: .leading, spacing: 4) {
                Text(AppBrand.name)
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .tracking(-0.45)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)

                Text(language.text("home.control_center"))
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.65)
                    .foregroundStyle(AppTheme.subduedText)
            }

            Spacer(minLength: 0)

            Menu {
                Button(action: onOpenSettings) {
                    Label(language.text("settings.title"), systemImage: "gearshape")
                }
                Button(action: onOpenLogs) {
                    Label(language.text("accessibility.open_logs"), systemImage: "apple.terminal")
                }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.17), lineWidth: 1)
                    }
            }
            .accessibilityLabel(language.text("home.menu_settings_logs"))
        }
        .padding(.top, 4)
    }

    private var heroPanel: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 29, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.17, green: 0.19, blue: 0.23),
                            Color(red: 0.075, green: 0.087, blue: 0.105),
                            Color(red: 0.035, green: 0.045, blue: 0.060)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            GeometryReader { proxy in
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                        .frame(width: 245, height: 245)
                    Circle()
                        .stroke(Color.white.opacity(0.075), lineWidth: 1)
                        .frame(width: 205, height: 205)
                    Circle()
                        .stroke(Color.white.opacity(0.055), lineWidth: 1)
                        .frame(width: 165, height: 165)
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [AppTheme.silverGlow.opacity(0.19), AppTheme.silverGlow.opacity(0.035), .clear],
                                center: .center,
                                startRadius: 4,
                                endRadius: 92
                            )
                        )
                        .frame(width: 184, height: 184)
                        .scaleEffect(heroAuraScale)
                    Circle()
                        .stroke(AppTheme.silverGlow.opacity(0.24), lineWidth: 1.2)
                        .frame(width: 118, height: 118)
                        .overlay {
                            Circle().stroke(Color.white.opacity(0.08), lineWidth: 5).padding(7)
                        }
                        .scaleEffect(heroAuraScale)
                }
                .offset(x: proxy.size.width - 88, y: -36)
                .rotationEffect(.degrees(heroOrbitRotation))
                .clipped()
            }
            .accessibilityHidden(true)

            heroLightSweep

            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    StudioEyebrow(text: language.text("home.eyebrow"))
                    Spacer()
                    Text(AppBrand.author)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(Color.white.opacity(0.82))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.075), in: Capsule())
                }

                VStack(alignment: .leading, spacing: 9) {
                    Text(language.text("home.hero_title"))
                        .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 26 : 28, weight: .bold, design: .rounded))
                        .tracking(-0.85)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.white, AppTheme.silverGlow, Color.white.opacity(0.83)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .fixedSize(horizontal: false, vertical: true)

                    Text(language.text("home.hero_subtitle"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.66))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                AppStatusPill(title: language.text("home.system_ready"), tint: AppTheme.success)
            }
            .padding(21)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 224)
        .clipShape(RoundedRectangle(cornerRadius: 29, style: .continuous))
        .overlay { StudioGlassHighlight(cornerRadius: 29, intensity: 1.08) }
        .overlay { AppCardBorder(cornerRadius: 29) }
        .shadow(color: .black.opacity(0.38), radius: 25, y: 12)
        .shadow(color: AppTheme.silverGlow.opacity(0.055), radius: 16, y: -2)
    }

    private var heroLightSweep: some View {
        GeometryReader { proxy in
            LinearGradient(
                colors: [.clear, Color.white.opacity(0.18), Color.white.opacity(0.08), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: max(110, proxy.size.width * 0.42))
            .rotationEffect(.degrees(20))
            .offset(x: heroLightProgress * proxy.size.width * 1.25)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var licenseOverview: some View {
        if let license = keyAuthManager.licenseInfo {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(AppTheme.success.opacity(0.14))
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(AppTheme.success.opacity(0.28), lineWidth: 1)
                        Image(systemName: "key.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(AppTheme.success)
                    }
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("gate.license_section"))
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .tracking(1.1)
                            .foregroundStyle(AppTheme.subduedText)
                        Text(license.keyMasked.isEmpty ? "—" : license.keyMasked)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }

                    Spacer(minLength: 8)

                    Button {
                        keyAuthManager.logout()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 11, weight: .bold))
                            Text(language.text("gate.switch_key_short"))
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(AppTheme.danger)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(AppTheme.danger.opacity(0.12), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(AppTheme.danger.opacity(0.25), lineWidth: 1)
                        }
                    }
                    .buttonStyle(AppPressableStyle())
                }

                Divider()
                    .background(Color.white.opacity(0.08))

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.text("gate.remaining_time_label"))
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.subduedText)
                        LiveLicenseCountdownText(
                            expiresAt: keyAuthManager.licenseExpiresAt,
                            isPermanent: license.isPermanent,
                            language: language
                        )
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(AppTheme.success)
                        .monospacedDigit()
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(language.text("gate.license_expiry_label"))
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.subduedText)
                        Text(license.isPermanent ? language.text("gate.permanent_label") : (license.expiry.isEmpty ? "—" : license.expiry))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.84))
                            .lineLimit(1)
                    }
                }

                if license.maxDevices > 0 {
                    HStack {
                        Text(language.text("gate.devices_label"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AppTheme.subduedText)
                        Spacer()
                        Text("\(license.usedDevices)/\(license.maxDevices)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(AppTheme.accentSoft)
                    }
                }
            }
            .padding(14)
            .background(
                LinearGradient(
                    colors: [AppTheme.elevatedBackground, AppTheme.consoleBackground],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 23, style: .continuous)
            )
            .overlay { StudioGlassHighlight(cornerRadius: 23, intensity: 0.75) }
            .overlay { AppCardBorder(cornerRadius: 23) }
        }
    }

    private var deviceOverview: some View {
        Button(action: onOpenSettings) {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.13), Color.white.opacity(0.035)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 23, weight: .light))
                        .foregroundStyle(AppTheme.accent)
                }
                .frame(width: 54, height: 58)

                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("home.current_device"))
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .tracking(1.25)
                        .foregroundStyle(AppTheme.subduedText)
                    Text(AppInfo.hardwareDisplayName)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("iOS \(AppInfo.osVersion) · \(AppInfo.osBuild)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.subduedText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.accentSoft)
            }
            .padding(13)
            .background(
                LinearGradient(
                    colors: [AppTheme.elevatedBackground, AppTheme.consoleBackground],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 23, style: .continuous)
            )
            .overlay { StudioGlassHighlight(cornerRadius: 23, intensity: 0.8) }
            .overlay { AppCardBorder(cornerRadius: 23) }
        }
        .buttonStyle(AppPressableStyle())
        .accessibilityLabel(language.text("home.device_accessibility"))
    }

    private var quickAccess: some View {
        VStack(alignment: .leading, spacing: 13) {
            StudioSectionHeading(
                title: language.text("home.main_tools"),
                detail: language.text("home.tools_count")
            )

            LazyVGrid(columns: columns, spacing: 12) {
                Button {
                    onSelectSection(.installed)
                } label: {
                    HomeToolCard(
                        symbol: "square.stack.3d.up.fill",
                        title: language.text("home.tool_projects"),
                        detail: language.text("home.tool_projects_detail"),
                        tint: AppTheme.accent,
                        isVisible: hasAppeared,
                        entranceDelay: 0.22,
                        sheenDelay: 0.08
                    )
                }
                .buttonStyle(AppPressableStyle())

                Button {
                    onSelectSection(.files)
                } label: {
                    HomeToolCard(
                        symbol: "folder.fill",
                        title: language.text("home.tool_files"),
                        detail: language.text("home.tool_files_detail"),
                        tint: AppTheme.info,
                        isVisible: hasAppeared,
                        entranceDelay: 0.29,
                        sheenDelay: 0.16
                    )
                }
                .buttonStyle(AppPressableStyle())

                NavigationLink {
                    CleanerView()
                } label: {
                    HomeToolCard(
                        symbol: "sparkles",
                        title: language.text("home.tool_cleaner"),
                        detail: language.text("home.tool_cleaner_detail"),
                        tint: AppTheme.success,
                        isVisible: hasAppeared,
                        entranceDelay: 0.36,
                        sheenDelay: 0.24
                    )
                }
                .buttonStyle(AppPressableStyle())

                if WallpaperFeatureSupportPolicy.isSupported(major: AppInfo.versionTuple.major) {
                    NavigationLink {
                        WallpaperLabView(
                            onOpenSettings: onOpenSettings,
                            onOpenLogs: onOpenLogs
                        )
                    } label: {
                        HomeToolCard(
                            symbol: "photo.on.rectangle.angled",
                            title: language.text("home.tool_wallpapers"),
                            detail: language.text("home.tool_wallpapers_detail"),
                            tint: AppTheme.accentSoft,
                            isVisible: hasAppeared,
                            entranceDelay: 0.43,
                            sheenDelay: 0.32
                        )
                    }
                    .buttonStyle(AppPressableStyle())
                } else {
                    Button(action: onOpenSettings) {
                        HomeToolCard(
                            symbol: "iphone.gen3",
                            title: language.text("home.tool_device_info"),
                            detail: language.text("home.tool_device_info_detail"),
                            tint: AppTheme.accentSoft,
                            isVisible: hasAppeared,
                            entranceDelay: 0.43,
                            sheenDelay: 0.32
                        )
                    }
                    .buttonStyle(AppPressableStyle())
                }
            }
        }
    }

    private var maintenancePanel: some View {
        NavigationLink {
            CleanerView()
        } label: {
            HStack(spacing: 14) {
                AppRowIcon(
                    systemName: "shield.lefthalf.filled",
                    tint: AppTheme.success,
                    symbolSize: 20,
                    frameSize: 48
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("home.maintenance_title"))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(language.text("home.maintenance_detail"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.subduedText)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.07), in: Circle())
            }
            .padding(15)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.105, green: 0.145, blue: 0.135), AppTheme.consoleBackground],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay { StudioGlassHighlight(cornerRadius: 22, intensity: 0.75) }
            .overlay { AppCardBorder(cornerRadius: 22) }
        }
        .buttonStyle(AppPressableStyle())
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(AppTheme.accentSoft.opacity(0.45))
                .frame(width: 20, height: 2)
            Text("\(AppBrand.name) · \(AppBrand.author)")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.6)
                .foregroundStyle(AppTheme.subduedText.opacity(0.7))
            Capsule()
                .fill(AppTheme.accentSoft.opacity(0.45))
                .frame(width: 20, height: 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }
}

private struct HomeToolCard: View {
    let symbol: String
    let title: String
    let detail: String
    let tint: Color
    var isVisible: Bool = true
    var entranceDelay: Double = 0
    var sheenDelay: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                HomeToolSymbol(symbolName: symbol, tint: tint)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AppTheme.subduedText)
                    .frame(width: 27, height: 27)
                    .background(Color.white.opacity(0.055), in: Circle())
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .tracking(-0.15)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                Text(detail)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(AppTheme.subduedText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AppTheme.elevatedBackground, AppTheme.consoleBackground],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay { StudioGlassHighlight(cornerRadius: 22, intensity: 0.9) }
                .overlay { AppCardBorder(cornerRadius: 22) }
                .drawingGroup()
                .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
        }
        .appEntrance(isVisible: isVisible, delay: entranceDelay)
    }
}

private struct HomeToolSymbol: View {
    let symbolName: String
    let tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.22), tint.opacity(0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: symbolName)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(tint)
                .shadow(color: tint.opacity(0.34), radius: 7, y: 1)
        }
        .frame(width: 43, height: 43)
        .shadow(color: tint.opacity(0.10), radius: 9, y: 3)
    }
}
