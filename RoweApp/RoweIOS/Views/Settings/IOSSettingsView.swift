import PhotosUI
import SwiftUI
import RoweCore

/// Full iOS Settings hierarchy matching IMG_5050–IMG_5054, enhanced with subtle GlassGlow accents.
struct IOSSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var onReplayOnboarding: () -> Void

    var body: some View {
        Form {
            // Space Avatar with subtle GlassGlow crest
            Section {
                VStack(spacing: 10) {
                    ZStack(alignment: .bottomTrailing) {
                        IOSSpaceAvatar(space: store.space, size: 88, cornerRadius: 24)
                            .overlay(alignment: .topTrailing) {
                                RoweWornAchievementMark(store: store, size: 64).offset(x: 30, y: -6)
                            }
                        Text(store.isSignedIn ? "Synced" : "Local")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(.white))
                            .offset(x: 6, y: 6)
                    }
                    Text(store.space.name)
                        .font(.system(size: 20, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            // Space Settings Group
            Section("Space Settings") {
                NavigationLink { IOSSpaceStatsView(store: store) } label: {
                    settingsRowLabel("Stats", icon: "chart.pie")
                }
                NavigationLink(value: IOSRoute.achievements) {
                    settingsRowLabel("Achievements", icon: "rosette")
                }
                NavigationLink { IOSSpaceDetailView(store: store) } label: {
                    settingsRowLabel("Space Settings", icon: "gearshape")
                }
            }

            // General Settings Group
            Section("General Settings") {
                NavigationLink { IOSAppearanceSettingsView(store: store) } label: {
                    settingsRowLabel("Appearance & Sound", icon: "textformat")
                }
                NavigationLink { IOSFocusPatternsView(store: store) } label: {
                    settingsRowLabel("Focus Patterns", icon: "waveform.and.magnifyingglass", badge: "Beta")
                }
                Button {
                    IOSHaptics.shared.tap()
                    if store.hasVaultPin {
                        store.pinPromptRequest = .changePin
                    } else {
                        store.pinPromptRequest = .setupPin(lockDocumentId: nil)
                    }
                } label: {
                    HStack(spacing: 14) {
                        settingsRowLabel(store.hasVaultPin ? "Security · PIN Lock On" : "Security · Set Up PIN", icon: "lock")
                        Spacer()
                        RoweIcon("chevron.right", size: 12, weight: .semibold)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                NavigationLink { IOSSearchSettingsView(store: store) } label: {
                    settingsRowLabel("Global Search & Index", icon: "magnifyingglass")
                }
                NavigationLink { IOSAccountSettingsView(store: store) } label: {
                    settingsRowLabel("Account Settings", icon: "person.circle")
                }
                NavigationLink { IOSDeveloperOptionsView(store: store) } label: {
                    settingsRowLabel(
                        "Developer Options",
                        icon: "wrench.and.screwdriver",
                        badge: store.settings.enableSyncDiagnostics ? "Logging" : nil
                    )
                }
            }

            // About & Onboarding
            Section("About") {
                let shortVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
                let buildNumber = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
                HStack(spacing: 14) {
                    RoweIsometricArtwork(kind: .welcome, size: 44, isPaused: store.settings.reduceAnimations)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rowe")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.primary)
                        Text("Version \(shortVersion) (Build \(buildNumber))")
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text("PIN-locked notes sync encrypted. Choose Keep Offline & Lock in a document’s menu to remove its cloud copy and keep it only here.")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)

                SyncServerChoice(store: store)

                Button {
                    IOSHaptics.shared.tap()
                    RoweMascotReactionBus.shared.reactSettingAction("Starting tour")
                    store.updateSettings { $0.hasCompletedOnboarding = false }
                    onReplayOnboarding()
                } label: {
                    HStack {
                        IOSPackLabel(title: Text("Replay Onboarding"), symbol: "sparkles")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        RoweIcon("chevron.right", size: 12, weight: .semibold)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
        .toggleStyle(SwitchToggleStyle(tint: Color(hex: store.settings.accentColor.toggleTintHex(isDark: colorScheme == .dark))))
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                IOSSettingsMascotToolbarBadge(store: store)
            }
        }
    }

    private func settingsRowLabel(_ title: String, icon: String, badge: String? = nil) -> some View {
        HStack(spacing: 14) {
            RoweIcon(icon, size: 17)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            Text(title)
                .font(.system(size: 16.5))
                .foregroundStyle(.primary)
            if let badge {
                Text(badge)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
        }
        .padding(.vertical, 2)
    }
}

/// Matches IMG_5052 with horizontal key-value metrics, segmented footprint bar, and live numeric transitions.
private struct IOSSpaceStatsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore

    var body: some View {
        let localBytes = max(0, store.stats.storageBytes)
        let cloudBytes = store.isSignedIn ? max(0, store.stats.cloudStorageBytes) : 0
        let bytesStr = ByteCountFormatter.string(fromByteCount: localBytes, countStyle: .file)
        let cloudBytesStr = ByteCountFormatter.string(fromByteCount: cloudBytes, countStyle: .file)
        let totalBytes = max(1, localBytes + cloudBytes)
        let localFraction = CGFloat(Double(localBytes) / Double(totalBytes))
        let accent = Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
        let hrs = store.stats.estimatedReadingMinutes / 60
        let mins = store.stats.estimatedReadingMinutes % 60
        let readingLabel = hrs > 0 ? "~\(hrs)h \(mins)m read" : "~\(max(1, mins)) min read"

        Form {
            Section {
                VStack(spacing: 10) {
                    RoweIsometricArtwork(kind: .spaceStats, size: 118, isPaused: store.settings.reduceAnimations)
                    Text("Space Stats")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Local storage, cloud memory & writing volume.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 5) {
                        RoweIcon("book.closed", size: 12, weight: .medium)
                        Text(store.stats.wordCount == 0 ? "No reading time yet" : readingLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(accent.opacity(colorScheme == .dark ? 0.20 : 0.12)))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            Section("Storage") {
                GeometryReader { geo in
                    let barW = max(0, geo.size.width)
                    let localW = store.isSignedIn ? max(4, barW * localFraction) : barW
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(accent)
                            .frame(width: localW)
                        if store.isSignedIn && cloudBytes > 0 {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.blue.opacity(0.75))
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(height: 8)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.08)))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(.vertical, 4)

                statItem("Local Storage", value: bytesStr, dotColor: accent)
                statItem(
                    "Cloud Memory",
                    value: store.isSignedIn ? cloudBytesStr : "Not Signed In",
                    dotColor: store.isSignedIn ? Color.blue.opacity(0.75) : Color.secondary.opacity(0.35)
                )
                SyncServerChoice(store: store)
            }

            Section("Volume") {
                statItem("Documents", value: store.stats.documentCount.formatted(.number))
                statItem("Blocks", value: store.stats.blockCount.formatted(.number))
                statItem("Pages", value: store.stats.pageCount.formatted(.number))
                statItem("Words", value: store.stats.wordCount.formatted(.number))
                statItem("Characters", value: store.stats.characterCount.formatted(.number))
                statItem("Reading Time", value: hrs > 0 ? "\(hrs)h \(mins)m" : "\(mins)m")
            }
        }
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statItem(_ label: String, value: String, dotColor: Color? = nil) -> some View {
        LabeledContent {
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .contentTransition(.numericText())
        } label: {
            HStack(spacing: 8) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                }
                Text(label)
                    .font(.system(size: 14.5))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Matches IMG_5053 with PhotosPicker avatar upload.
private struct IOSSpaceDetailView: View {
    @Bindable var store: WorkspaceStore
    @State private var spaceName = ""
    @State private var selectedPhoto: PhotosPickerItem?

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        ZStack(alignment: .bottomTrailing) {
                            IOSSpaceAvatar(space: store.space, size: 108, cornerRadius: 26)
                            RoweIcon("camera.fill", size: 14)
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Color.black.opacity(0.8)))
                                .offset(x: 6, y: 6)
                        }
                    }
                    .onChange(of: selectedPhoto) { _, item in
                        Task {
                            if let data = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                                let maxDim: CGFloat = 512
                                let longest = max(img.size.width, img.size.height)
                                let finalImg: UIImage
                                if longest > maxDim && longest > 0 {
                                    let scale = maxDim / longest
                                    let size = CGSize(width: floor(img.size.width * scale), height: floor(img.size.height * scale))
                                    let renderer = UIGraphicsImageRenderer(size: size)
                                    finalImg = renderer.image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
                                } else {
                                    finalImg = img
                                }
                                let compressed = finalImg.jpegData(compressionQuality: 0.82) ?? data
                                await MainActor.run {
                                    store.updateAvatarImageBase64(compressed.base64EncodedString())
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section("Space Name") {
                TextField("Space Name", text: $spaceName)
                    .font(.system(size: 17, weight: .medium))
                    .onChange(of: spaceName) { _, val in store.updateSpaceName(val) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onTapGesture { IOSKeyboard.dismiss() }
        .navigationTitle("Space Settings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { spaceName = store.space.name }
    }
}

/// Matches IMG_5054 (3-iPhone System/Light/Dark picker + 10 accent color circles + Sound & Haptics).
private struct IOSAppearanceSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore

    var body: some View {
        let accent = Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
        let reduceMotion = store.settings.reduceAnimations

        Form {
            Section {
                VStack(spacing: 10) {
                    RoweIsometricArtwork(kind: .documents, size: 118, isPaused: store.settings.reduceAnimations)
                    Text("Appearance & Craft")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Theme, accent color, sound & haptics.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            // 3-iPhone Animated Appearance Picker
            Section("Theme") {
                RoweAnimatedThemePicker(
                    selection: Binding(
                        get: { store.settings.appearanceMode },
                        set: { mode in
                            store.updateSettings { $0.appearanceMode = mode }
                            RoweMascotReactionBus.shared.reactSettingPicker("Appearance", value: mode.rawValue)
                        }
                    ),
                    accentColor: accent,
                    isCompactMobile: true,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 6)
            }

            Section {
                RoweInkDropletAccentPicker(
                    selection: Binding(
                        get: { store.settings.accentColor },
                        set: { choice in
                            store.updateSettings { $0.accentColor = choice }
                            RoweMascotReactionBus.shared.reactSettingPicker("Accent", value: choice.rawValue)
                        }
                    ),
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 6)
            } header: {
                Text("Interface Accent Color")
            } footer: {
                Text("Controls across the app will use the selected accent color.")
            }

            Section("Mascot") {
                BloubMascotCustomizationCard(
                    settings: Binding(
                        get: { store.settings },
                        set: { updated in store.updateSettings { $0 = updated } }
                    ),
                    accentColor: accent,
                    isDark: colorScheme == .dark,
                    showSidebarToggle: false
                )
                .padding(.vertical, 6)
            }

            Section {
                RoweIconPackPickerView(
                    selection: Binding(
                        get: { store.settings.iconPack },
                        set: { pack in
                            IOSHaptics.shared.tap()
                            store.updateSettings { $0.iconPack = pack }
                            RoweMascotReactionBus.shared.reactSettingPicker("Icon Pack", value: pack.rawValue)
                        }
                    ),
                    accentColor: accent
                )
                .padding(.vertical, 4)
            } header: {
                Text("Icon Pack")
            } footer: {
                Text("Choose iconSe, MingCute Fill, or SF Symbols. Your choice applies across iOS and macOS.")
            }

            Section("Sound & Haptics") {
                RoweAppearanceDioramaCard(
                    kind: .sound,
                    title: "Enable Sound",
                    subtitle: "Subtle chimes on task completion and actions.",
                    isOn: Binding(
                        get: { store.settings.enableSound },
                        set: { val in
                            store.updateSettings { $0.enableSound = val }
                            RoweMascotReactionBus.shared.reactSettingToggle("Sound", isOn: val)
                        }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .haptics,
                    title: "Enable Haptics",
                    subtitle: "Tactile feedback on snaps, toggles, and gestures.",
                    isOn: Binding(
                        get: { store.settings.enableHaptics },
                        set: { val in
                            store.updateSettings { $0.enableHaptics = val }
                            IOSHaptics.shared.isEnabled = val
                            if val { IOSHaptics.shared.tap() }
                            RoweMascotReactionBus.shared.reactSettingToggle("Haptics", isOn: val)
                        }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
            }

            Section("Tab Bar") {
                RoweAppearanceDioramaCard(
                    kind: .hideClasses,
                    title: "Hide Classes",
                    subtitle: "Remove the Classes tab from the tab bar.",
                    isOn: Binding(
                        get: { store.settings.hideClassesTab },
                        set: { val in store.updateSettings { $0.hideClassesTab = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .hideCalendar,
                    title: "Hide Calendar",
                    subtitle: "Remove the Calendar tab from the tab bar.",
                    isOn: Binding(
                        get: { store.settings.hideCalendarTab },
                        set: { val in store.updateSettings { $0.hideCalendarTab = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
            }

            Section("Documents & Tasks") {
                RoweAppearanceDioramaCard(
                    kind: .largeDocImages,
                    title: "Large Images in Docs",
                    subtitle: "Render images larger in documents instead of compact previews.",
                    isOn: Binding(
                        get: { store.settings.largeDocumentImages },
                        set: { val in store.updateSettings { $0.largeDocumentImages = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .liquidGlassHabitCards,
                    title: "Liquid Glass Habit Cards",
                    subtitle: "Use Liquid Glass instead of Ultra-Thin Material for Habit Cards.",
                    isOn: Binding(
                        get: { store.settings.useLiquidGlassHabitCards },
                        set: { val in store.updateSettings { $0.useLiquidGlassHabitCards = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
            }

            Section("Animations") {
                RoweAppearanceDioramaCard(
                    kind: .reduceAnimations,
                    title: "Reduce Animations",
                    subtitle: "Replace elastic springs with calm, direct transitions.",
                    isOn: Binding(
                        get: { store.settings.reduceAnimations },
                        set: { val in
                            store.updateSettings { $0.reduceAnimations = val }
                            RoweMascotReactionBus.shared.reactSettingToggle("Reduce Animations", isOn: val)
                        }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .crazyTaskCompose,
                    title: "Crazy Task Compose Animation",
                    subtitle: "Launch new tasks as refractive Liquid Glass droplets.",
                    isOn: Binding(
                        get: { store.settings.crazyTaskComposeAnimation },
                        set: { val in store.updateSettings { $0.crazyTaskComposeAnimation = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .crazySyncWave,
                    title: "Crazy Sync Animation",
                    subtitle: "Sweep a shimmering rainbow wave across the workspace on sync.",
                    isOn: Binding(
                        get: { store.settings.crazySyncAnimation },
                        set: { val in store.updateSettings { $0.crazySyncAnimation = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .crazyPinboardComposer,
                    title: "Crazy Pinboard Composer",
                    subtitle: "Swipe-up Liquid Glass shader bubble. Turn off for the standard Pinboard composer.",
                    badge: "Experimental",
                    isOn: Binding(
                        get: { store.settings.crazyPinboardComposer },
                        set: { val in store.updateSettings { $0.crazyPinboardComposer = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .crazyCalendarTaskComposer,
                    title: "Crazy Calendar Task Composer",
                    subtitle: "Swipe-up Liquid Glass shader bubble for Calendar tasks with full date, repeat & photo controls.",
                    badge: "Experimental",
                    isOn: Binding(
                        get: { store.settings.crazyCalendarTaskComposer },
                        set: { val in store.updateSettings { $0.crazyCalendarTaskComposer = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .crazyAllDocsView,
                    title: "Crazy All Docs View",
                    subtitle: "Transforms the Home tab and All Docs into a spatial accordion card stack with fanned previews, Dynamic Island split & pinch-to-zoom.",
                    badge: "Experimental",
                    isOn: Binding(
                        get: { store.settings.crazyAllDocsView },
                        set: { val in store.updateSettings { $0.crazyAllDocsView = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
                RoweAppearanceDioramaCard(
                    kind: .crazyClassView,
                    title: "Crazy Class View",
                    subtitle: "Transforms the Classes tab into a spatial accordion card stack with course previews, Dynamic Island split & pinch-to-zoom.",
                    badge: "Experimental",
                    isOn: Binding(
                        get: { store.settings.crazyClassView },
                        set: { val in store.updateSettings { $0.crazyClassView = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                .padding(.vertical, 4)
            }

            Section {
                HStack(spacing: 14) {
                    appIconOption(
                        title: "Obsidian",
                        index: 0,
                        alternateName: nil,
                        topHex: "#25272C",
                        bottomHex: "#0C0D10",
                        markColor: .white,
                        isLightSurface: false,
                        isLegacy: false
                    )
                    appIconOption(
                        title: "Ivory",
                        index: 1,
                        alternateName: "AppIconIvory",
                        topHex: "#FDFCFA",
                        bottomHex: "#EAE8E3",
                        markColor: Color(hex: "#18191D"),
                        isLightSurface: true,
                        isLegacy: false
                    )
                    appIconOption(
                        title: "Blush",
                        index: 2,
                        alternateName: "AppIconBlush",
                        topHex: "#F9D1DF",
                        bottomHex: "#E8A7BF",
                        markColor: .white,
                        isLightSurface: false,
                        isLegacy: false
                    )
                    appIconOption(
                        title: "Slate",
                        index: 3,
                        alternateName: "AppIconSlate",
                        topHex: "#3F7788",
                        bottomHex: "#163C4B",
                        markColor: .white,
                        isLightSurface: false,
                        isLegacy: false
                    )
                }
                .padding(.vertical, 6)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Rowe Legacy")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 16) {
                        appIconOption(
                            title: "Legacy Light",
                            index: 4,
                            alternateName: "AppIconLegacyLight",
                            topHex: "#FCFBF8",
                            bottomHex: "#E8E3D8",
                            markColor: Color(hex: "#191B1E"),
                            isLightSurface: true,
                            isLegacy: true
                        )
                        appIconOption(
                            title: "Legacy Dark",
                            index: 5,
                            alternateName: "AppIconLegacyDark",
                            topHex: "#1C1D22",
                            bottomHex: "#0D0E12",
                            markColor: .white,
                            isLightSurface: false,
                            isLegacy: true
                        )
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("Application Icon")
            } footer: {
                Text("Choose your home screen icon or switch back to Rowe Legacy.")
            }
        }
        .navigationTitle("Appearance & Sound")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                IOSSettingsMascotToolbarBadge(store: store)
            }
        }
    }

    private func appIconOption(
        title: String,
        index: Int,
        alternateName: String?,
        topHex: String,
        bottomHex: String,
        markColor: Color,
        isLightSurface: Bool,
        isLegacy: Bool
    ) -> some View {
        let isSelected = store.settings.selectedAppIconIndex == index
        return Button {
            IOSHaptics.shared.tap()
            store.updateSettings { $0.selectedAppIconIndex = index }
            if UIApplication.shared.supportsAlternateIcons {
                UIApplication.shared.setAlternateIconName(alternateName) { _ in }
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: topHex), Color(hex: bottomHex)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isLightSurface ? Color.black.opacity(0.10) : Color.white.opacity(0.16), lineWidth: 1)
                        )

                    if isLegacy {
                        RoweRibbonMark()
                            .stroke(style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(markColor)
                            .frame(width: 34, height: 26)
                    } else {
                        RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isLightSurface ? 0.85 : 0.36),
                                        Color.white.opacity(0.05),
                                        Color.white.opacity(isLightSurface ? 0.55 : 0.22)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.4
                            )
                            .padding(2)

                        IOSRoweArchitecturalMark()
                            .fill(markColor)
                            .shadow(color: Color.black.opacity(isLightSurface ? 0.12 : 0.24), radius: 2.2, x: 0, y: 1.2)
                            .padding(12)
                    }
                }
                .frame(width: 60, height: 60)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.2)
                        .padding(-3)
                )

                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private struct IOSRoweArchitecturalMark: Shape {
        func path(in rect: CGRect) -> Path {
            let s = min(rect.width, rect.height)
            let ox = rect.midX - s / 2.0
            let oy = rect.midY - s / 2.0
            func pt(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                CGPoint(x: ox + u * s, y: oy + v * s)
            }

            let c1T: CGFloat = 0.172, c1B: CGFloat = 0.258, c1XL: CGFloat = 0.135, c1R: CGFloat = 0.082
            let c2T: CGFloat = 0.294, c2B: CGFloat = 0.379, c2XL: CGFloat = 0.213, c2R: CGFloat = 0.082
            let chYTop: CGFloat = 0.4255, chYBeak: CGFloat = 0.5000
            let chWCap: CGFloat = 0.1348, chWShaft: CGFloat = 0.0426, chR: CGFloat = 0.0426
            let chXRs: [CGFloat] = [0.9716, 0.8014, 0.6312, 0.4610]

            var path = Path()
            path.move(to: pt(0, 0))
            path.addLine(to: pt(1, 0))
            path.addLine(to: pt(1, c1T))
            path.addLine(to: pt(c1XL, c1T))
            path.addLine(to: pt(c1XL, c1B - c1R))
            path.addArc(center: pt(c1XL + c1R, c1B - c1R), radius: c1R * s, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
            path.addLine(to: pt(1, c1B))
            path.addLine(to: pt(1, c2T))
            path.addLine(to: pt(c2XL, c2T))
            path.addLine(to: pt(c2XL, c2B - c2R))
            path.addArc(center: pt(c2XL + c2R, c2B - c2R), radius: c2R * s, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
            path.addLine(to: pt(1, c2B))
            path.addLine(to: pt(1, 1))
            for xR in chXRs {
                let xL = xR - chWCap
                let xSL = xR - chWShaft
                path.addLine(to: pt(xR, 1))
                path.addLine(to: pt(xR, chYTop + chR))
                path.addArc(center: pt(xR - chR, chYTop + chR), radius: chR * s, startAngle: .degrees(0), endAngle: .degrees(-90), clockwise: true)
                path.addLine(to: pt(xL, chYTop))
                path.addLine(to: pt(xL, chYBeak))
                path.addLine(to: pt(xSL - chR, chYBeak))
                path.addArc(center: pt(xSL - chR, chYBeak + chR), radius: chR * s, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
                path.addLine(to: pt(xSL, 1))
            }
            path.addLine(to: pt(0, 1))
            path.closeSubpath()
            return path
        }
    }

    private func phonePreview(mode: AppearanceMode) -> some View {
        ZStack {
            if mode == .system {
                HStack(spacing: 0) {
                    Color.white
                    Color(hex: "#15161A")
                }
            } else {
                mode == .light ? Color.white : Color(hex: "#15161A")
            }
            VStack(spacing: 6) {
                Capsule().fill(Color.black.opacity(0.7)).frame(width: 24, height: 5).padding(.top, 8)
                Spacer()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Matches IMG_5051 with Cloud Sync Sign In, Sync Now, and Log Out.
private struct IOSAccountSettingsView: View {
    @Bindable var store: WorkspaceStore
    @State private var name = ""
    @State private var email = ""

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    RoweIsometricArtwork(kind: .syncOrbit, size: 118, isPaused: store.settings.reduceAnimations)
                    Text("Your Space, Everywhere")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(store.isSignedIn ? "Cloud sync active across devices." : "Sign in to sync across Mac and iPhone.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    IOSSpaceAvatar(space: store.space, size: 88, cornerRadius: 44)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            Section("Profile") {
                LabeledContent("Name") {
                    TextField("Display Name", text: $name)
                        .multilineTextAlignment(.trailing)
                        .onChange(of: name) { _, v in store.updateProfile(authorName: v) }
                }
                LabeledContent("Email") {
                    TextField("you@example.com", text: $email)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: email) { _, v in store.updateProfile(email: v) }
                }
            }

            Section {
                if store.isSignedIn {
                    Button {
                        IOSHaptics.shared.tap()
                        store.triggerManualSync()
                    } label: {
                        HStack {
                            Text("Sync Now (\(store.authSession?.serverURL ?? ""))")
                                .foregroundStyle(Color.accentColor)
                            Spacer()
                            RoweIcon("arrow.triangle.2.circlepath", size: 15)
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    Button(role: .destructive) {
                        IOSHaptics.shared.destructive()
                        Task { await store.signOut() }
                    } label: {
                        Text("Log Out")
                    }
                } else {
                    Button {
                        IOSHaptics.shared.tap()
                        store.isLoginSheetPresented = true
                    } label: {
                        HStack {
                            Text("Sign In / Sync Account")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                            Spacer()
                            RoweIcon("person.badge.key", size: 15)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onTapGesture { IOSKeyboard.dismiss() }
        .navigationTitle("Account Settings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            name = store.space.authorName
            email = store.space.email
        }
    }
}

/// Global Search & Index customization matching macOS Settings -> Advanced.
private struct IOSSearchSettingsView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    RoweIsometricArtwork(kind: .globalSearch, size: 118, isPaused: store.settings.reduceAnimations)
                    Text("Global Search & Index")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Depth, auto-deepening & query cache.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            Section {
                Picker("Max Depth", selection: Binding(
                    get: { store.settings.searchMaxDepth },
                    set: { depth in
                        store.updateSettings { $0.searchMaxDepth = depth }
                        RoweMascotReactionBus.shared.reactSettingPicker("Search Depth", value: depth.label)
                    }
                )) {
                    ForEach(SearchMaxDepth.allCases, id: \.self) { depth in
                        Text(depth.label).tag(depth)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Maximum Search Depth")
            } footer: {
                Text("Controls how far pull-down search deepens when nothing is found in your current view.")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { store.settings.searchAutoDeepen },
                    set: { val in
                        IOSHaptics.shared.toggle()
                        store.updateSettings { $0.searchAutoDeepen = val }
                        RoweMascotReactionBus.shared.reactSettingToggle("Search Auto-Deepen", isOn: val)
                    }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Auto-Deepen When Sparse")
                        Text("Expands search to your full workspace when the current view has few matches.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Query Cache Limit")
                    Text("Number of recent search results kept in memory for instant repeat lookups.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Picker("Cache Limit", selection: Binding(
                        get: { store.settings.searchCacheLimit },
                        set: { limit in store.updateSettings { $0.searchCacheLimit = limit } }
                    )) {
                        ForEach([0, 32, 64, 128, 256], id: \.self) { limit in
                            Text(limit == 0 ? "Off" : "\(limit)").tag(limit)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 2)
            }

            Section {
                Button {
                    IOSHaptics.shared.tap()
                    store.clearSearchCache()
                } label: {
                    IOSPackLabel(title: Text("Clear Cache"), symbol: "trash")
                }

                Button {
                    IOSHaptics.shared.tap()
                    store.rebuildSearchIndex()
                } label: {
                    IOSPackLabel(title: Text("Rebuild Index"), symbol: "arrow.clockwise")
                }
            } header: {
                Text("Index")
            } footer: {
                Text("\(store.searchIndexStats.indexedRecordCount) items · \(store.searchIndexStats.uniqueTokenCount) tokens · \(store.searchIndexStats.cachedQueryCount) cached")
                    .contentTransition(.numericText())
            }
        }
        .navigationTitle("Global Search & Index")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Developer Options & Sync Diagnostics (Available in Release Builds)

private struct IOSSyncSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

private struct IOSSyncLogShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct IOSDeveloperOptionsView: View {
    @Bindable var store: WorkspaceStore
    @State private var recentLines: [String] = []
    @State private var logBytes: Int64 = 0
    @State private var copiedConfirmation: Bool = false
    @State private var sharePayload: IOSSyncSharePayload? = nil
    @State private var isForcingSync: Bool = false

    private var loggingEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.settings.enableSyncDiagnostics || SyncDiagnosticLogger.shared.isEnabled },
            set: { enabled in
                IOSHaptics.shared.tap()
                store.setSyncDiagnosticsEnabled(enabled)
                RoweMascotReactionBus.shared.reactSettingToggle("Diagnostics", isOn: enabled)
                refreshLogStats()
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: loggingEnabledBinding) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Sync Diagnostics Logging")
                        Text("Records pushes, pulls, SSE wakeups, clock skew, and (Sync Conflict) fork diffs locally so you can share them for debugging.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Color.accentColor)
            }

            Section("Live Sync State") {
                devInfoRow("Device ID", value: String(store.diagnosticDeviceId.prefix(12)))
                devInfoRow("SSE Realtime", value: store.isRealtimeSyncConnected ? "Connected" : "Disconnected")
                devInfoRow("Watermark (ms)", value: "\(store.diagnosticWatermarkMs)")
                devInfoRow("Pending Dirty Docs", value: "\(store.pendingDirtyDocumentCount)")
                devInfoRow("Active Conflict Docs", value: "\(store.syncConflictDocumentCount)")
                devInfoRow(
                    "Captured Logs",
                    value: "\(SyncDiagnosticLogger.shared.entryCount()) entries · \(ByteCountFormatter.string(fromByteCount: logBytes, countStyle: .file))"
                )
            }

            Section("Actions") {
                Button {
                    IOSHaptics.shared.tap()
                    if let url = store.exportSyncDiagnosticLogFile() {
                        sharePayload = IOSSyncSharePayload(url: url)
                    }
                } label: {
                    IOSPackLabel(title: Text("Share Sync Log File"), symbol: "square.and.arrow.up")
                }

                Button {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = store.buildSyncDiagnosticLogText()
                    copiedConfirmation = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copiedConfirmation = false
                    }
                } label: {
                    IOSPackLabel(title: Text(copiedConfirmation ? "Copied!" : "Copy Logs"), symbol: copiedConfirmation ? "checkmark" : "doc.on.doc")
                }

                Button {
                    IOSHaptics.shared.tap()
                    isForcingSync = true
                    Task {
                        await store.syncWithBackend(forceFullPull: true)
                        isForcingSync = false
                        refreshLogStats()
                    }
                } label: {
                    IOSPackLabel(title: Text(isForcingSync ? "Syncing…" : "Force Full Sync"), symbol: "arrow.triangle.2.circlepath")
                }
                .disabled(isForcingSync)

                Button(role: .destructive) {
                    IOSHaptics.shared.tap()
                    SyncDiagnosticLogger.shared.clear()
                    refreshLogStats()
                } label: {
                    IOSPackLabel(title: Text("Clear Captured Logs"), symbol: "trash")
                }
            }

            Section {
                if recentLines.isEmpty {
                    Text("No log entries yet. Turn on Sync Diagnostics Logging above, then edit or sync across devices.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(recentLines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(logLineColor(line))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
                    .background(Color.black.opacity(0.25))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .clipped()
                }
            } header: {
                HStack {
                    Text("Recent Log Entries")
                    Spacer()
                    Button {
                        IOSHaptics.shared.tap()
                        refreshLogStats()
                    } label: {
                        IOSPackLabel(title: Text("Refresh"), symbol: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .textCase(nil)
                }
            }
        }
        .navigationTitle("Developer Options")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshLogStats()
        }
        .sheet(item: $sharePayload) { payload in
            IOSSyncLogShareSheet(url: payload.url)
        }
    }

    private func refreshLogStats() {
        recentLines = SyncDiagnosticLogger.shared.recentLines(limit: 80).reversed()
        logBytes = SyncDiagnosticLogger.shared.totalLogByteCount()
    }

    private func logLineColor(_ line: String) -> Color {
        if line.contains("[CONFLICT]") { return .orange }
        if line.contains("[ERROR]") { return .red }
        return .primary
    }

    private func devInfoRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
        }
    }
}

private struct IOSSettingsMascotToolbarBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore

    var body: some View {
        let reaction = RoweMascotReactionBus.shared.settingsReaction
        let accent = Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
        let mascotColor = BloubMascotView.resolvedColor(for: store.settings.mascotColor, accent: accent, isDark: colorScheme == .dark)
        BloubMascotView(
            state: reaction.state,
            expression: reaction.expression,
            shape: store.settings.mascotShape,
            style: store.settings.mascotStyle,
            plushTransition: store.settings.mascotPlushTransition,
            color: mascotColor,
            size: 30,
            reducedMotion: store.settings.reduceAnimations,
            interactive: true,
            companionReaction: reaction
        ) {
            IOSHaptics.shared.tap()
            let pick = RoweMascotReactionBus.shared.reactSidebarTap()
            RoweMascotReactionBus.shared.triggerSettings(state: pick.0, expression: pick.1, caption: pick.0.label, duration: 2.0, mirrorToSidebar: false)
        }
    }
}
