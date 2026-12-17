import SwiftUI
import RoweCore

enum SettingsCategory: String, CaseIterable {
    case spaceSettings = "Space Settings"
    case stats = "Stats"
    case appearance = "Appearance & Sound"
    case focusPatterns = "Focus Patterns"
    case advanced = "Advanced"
    case account = "Account Settings"
    case notifications = "Notifications"
    case diagnostics = "Diagnostics"
    case about = "About"

    var icon: String {
        switch self {
        case .spaceSettings: "gearshape"
        case .stats: "chart.pie"
        case .appearance: "textformat"
        case .focusPatterns: "waveform.and.magnifyingglass"
        case .advanced: "slider.horizontal.3"
        case .account: "person"
        case .notifications: "bell"
        case .diagnostics: "waveform.path.ecg"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    @State private var editedSpaceName: String = ""

    private var selectedCategory: SettingsCategory {
        SettingsCategory(rawValue: store.selectedSettingsSectionId) ?? .appearance
    }
    @State private var editedAuthorName: String = ""
    @State private var editedEmail: String = ""
    @State private var editedBio: String = ""
    @State private var craftImportStatus: String?
    @Namespace private var settingsNavNS
    @State private var hoveredCategory: SettingsCategory? = nil
    @State private var navHoverTriggers: [SettingsCategory: Int] = [:]

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
                .frame(width: 220)
                .background(MacSidebarBackdrop())

            Divider().opacity(0.35)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    GlassCircleButton(systemImage: "xmark", helpText: "Close Settings") {
                        store.navigate(to: .allDocs)
                    }
                    GlassCircleButton(systemImage: "chevron.left", helpText: "Back") {
                        store.goBack()
                    }
                    Text(selectedCategory.rawValue)
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch selectedCategory {
                        case .spaceSettings: spaceSettingsBody
                        case .stats: statsBody
                        case .appearance: appearanceBody
                        case .focusPatterns: FocusPatternsSettingsView(store: store)
                        case .advanced: advancedBody
                        case .account: accountBody
                        case .notifications: notificationsBody
                        case .diagnostics: diagnosticsBody
                        case .about: aboutBody
                        }
                    }
                    .frame(maxWidth: 660, alignment: .leading)
                    .padding(.horizontal, 36)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear {
            editedSpaceName = store.space.name
            editedAuthorName = store.space.authorName
            editedEmail = store.space.email
            editedBio = store.space.bio
        }
    }

    private var settingsSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                VStack(spacing: 8) {
                    ZStack(alignment: .bottomTrailing) {
                        SpaceAvatarView(space: store.space, size: 68, cornerRadius: 16)
                        Text(store.isSignedIn ? "Synced" : "Local")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(store.isSignedIn ? Color.green.opacity(0.85) : Color.black.opacity(0.82)))
                            .offset(x: 4, y: 4)
                    }
                    Text(store.space.name)
                        .font(.system(size: 14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)

                settingsGroupHeader("Space Settings")
                settingsNavRow(.stats)
                settingsNavRow(.spaceSettings)

                settingsGroupHeader("General Settings")
                settingsNavRow(.appearance)
                settingsNavRow(.focusPatterns)
                settingsNavRow(.advanced)

                settingsGroupHeader("Your Account")
                settingsNavRow(.account)
                settingsNavRow(.notifications)

                Divider().opacity(0.3).padding(.vertical, 8)
                settingsNavRow(.diagnostics)
                settingsNavRow(.about)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 20)
        }
    }

    private func settingsGroupHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 2)
    }

    private func settingsNavRow(_ cat: SettingsCategory) -> some View {
        let selected = selectedCategory == cat
        let isHovered = hoveredCategory == cat
        return Button {
            HapticsManager.shared.tap()
            withAnimation(RoweMotion.pillGlide(reduceMotion: store.settings.reduceAnimations)) {
                store.selectedSettingsSectionId = cat.rawValue
            }
        } label: {
            HStack(spacing: 9) {
                RoweKineticIcon(
                    cat.icon,
                    size: 13,
                    trigger: navHoverTriggers[cat, default: 0],
                    reduceMotion: store.settings.reduceAnimations
                )
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(width: 18)
                Text(cat.rawValue)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                if cat == .focusPatterns {
                    Text("Beta")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.09))
                        .matchedGeometryEffect(id: "settingsSelectedPill", in: settingsNavNS)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                        .matchedGeometryEffect(id: "settingsHoverPill", in: settingsNavNS)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(RoweMotion.pillGlide(reduceMotion: store.settings.reduceAnimations)) {
                hoveredCategory = hovering ? cat : (hoveredCategory == cat ? nil : hoveredCategory)
            }
            if hovering {
                navHoverTriggers[cat, default: 0] += 1
            }
        }
    }

    // MARK: - Space Settings (with Local Avatar Picker)

    @ViewBuilder
    private var spaceSettingsBody: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                SpaceAvatarView(space: store.space, size: 96, cornerRadius: 22)
                    .shadow(color: .black.opacity(0.1), radius: 8, y: 3)

                GlassCircleButton(systemImage: "photo.badge.plus", helpText: "Choose Profile Picture", size: 32) {
                    if let b64 = SpaceAvatarView.pickAvatarImageBase64() {
                        store.updateAvatarImageBase64(b64)
                    }
                }
                .offset(x: 6, y: 6)
            }

            if store.space.avatarImageBase64 != nil {
                Button("Remove Picture") {
                    HapticsManager.shared.tap()
                    store.updateAvatarImageBase64(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)

        settingsCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Space Name")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("Space Name", text: $editedSpaceName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .onSubmit { store.updateSpaceName(editedSpaceName) }
                    .onChange(of: editedSpaceName) { _, val in store.updateSpaceName(val) }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Import from Craft")
                .font(.system(size: 13, weight: .semibold))
            settingsCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Import All Docs from Craft App")
                            .font(.system(size: 13, weight: .medium))
                        Text("Select a Craft Markdown or JSON export folder to import all docs and preserve folders.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    GlassPillButton("Import Folder", systemImage: "square.and.arrow.down.on.square") {
                        importFromCraftPicker()
                    }
                }
                if let status = craftImportStatus {
                    Text(status)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .transition(.roweUnblur)
                }
            }
        }
    }

    private func importFromCraftPicker() {
        let panel = NSOpenPanel()
        panel.title = "Select Craft Export Folder or Documents"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        Task {
            let count = await store.importCraftExport(from: urls)
            withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                craftImportStatus = count > 0
                    ? "Imported \(count) document\(count == 1 ? "" : "s") from Craft."
                    : "No Markdown or Craft JSON files found in that folder."
            }
        }
    }

    @ViewBuilder
    private var statsBody: some View {
        let bytesFormatted = ByteCountFormatter.string(fromByteCount: store.stats.storageBytes, countStyle: .file)
        let cloudFormatted = ByteCountFormatter.string(fromByteCount: store.stats.cloudStorageBytes, countStyle: .file)
        VStack(spacing: 8) {
            RoweIsometricArtwork(kind: .spaceStats, size: 104, isPaused: store.settings.reduceAnimations)
            Text("Space Stats")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
            Text("Local disk usage, cloud memory & writing volume.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)

        settingsCard {
            statRow("Local Storage", value: bytesFormatted)
            Divider().opacity(0.25)
            statRow("Cloud Memory", value: store.isSignedIn ? cloudFormatted : "Not Signed In")
        }
        settingsCard {
            statRow("Documents", value: "\(store.stats.documentCount)")
            Divider().opacity(0.25)
            statRow("Blocks", value: "\(store.stats.blockCount)")
            Divider().opacity(0.25)
            statRow("Pages", value: "\(store.stats.pageCount)")
            Divider().opacity(0.25)
            statRow("Words", value: "\(store.stats.wordCount)")
            Divider().opacity(0.25)
            statRow("Characters", value: "\(store.stats.characterCount)")
            Divider().opacity(0.25)
            let hrs = store.stats.estimatedReadingMinutes / 60
            let mins = store.stats.estimatedReadingMinutes % 60
            statRow("Reading Time", value: hrs > 0 ? "\(hrs)h \(mins)m" : "\(mins)m")
        }
    }

    @ViewBuilder
    private var appearanceBody: some View {
        VStack(spacing: 8) {
            RoweIsometricArtwork(kind: .documents, size: 104, isPaused: store.settings.reduceAnimations)
            Text("Appearance & Craft")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
            Text("Customize theme, accent color, sound, and tactile document feel.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)

        let accent = Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
        let reduceMotion = store.settings.reduceAnimations

        RoweAnimatedThemePicker(
            selection: Binding(
                get: { store.settings.appearanceMode },
                set: { mode in store.updateSettings { $0.appearanceMode = mode } }
            ),
            accentColor: accent,
            isCompactMobile: false,
            reduceMotion: reduceMotion,
            hapticEnabled: store.settings.enableHaptics
        )
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))

        VStack(alignment: .leading, spacing: 8) {
            Text("Interface Accent Color")
                .font(.system(size: 13, weight: .semibold))
            Text("Controls across the app will use the selected accent color.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            RoweInkDropletAccentPicker(
                selection: Binding(
                    get: { store.settings.accentColor },
                    set: { choice in store.updateSettings { $0.accentColor = choice } }
                ),
                reduceMotion: reduceMotion,
                hapticEnabled: store.settings.enableHaptics
            )
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Icon Pack")
                .font(.system(size: 13, weight: .semibold))
            Text("Choose between SF Symbols, MingCute (Line, Duotone, Fill), and flat Pastel icons. Syncs across Mac & iOS.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            RoweIconPackPickerView(
                selection: Binding(
                    get: { store.settings.iconPack },
                    set: { pack in
                        HapticsManager.shared.tap()
                        store.updateSettings { $0.iconPack = pack }
                    }
                ),
                accentColor: Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
            )
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Interface Scale")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                let pct = Int(round(store.settings.macOSUIScale * 100))
                Text("\(pct)%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark)))
                if abs(store.settings.macOSUIScale - 1.0) > 0.005 {
                    Button("Reset") {
                        HapticsManager.shared.tap()
                        store.updateSettings { $0.macOSUIScale = 1.0 }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            Text("Scale the entire macOS app interface, sidebar, and typography.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            RoweVernierScaleRuler(
                scale: Binding(
                    get: { store.settings.macOSUIScale },
                    set: { val in
                        store.updateSettings { $0.macOSUIScale = min(max(val, 0.85), 1.35) }
                    }
                ),
                accentColor: accent,
                reduceMotion: reduceMotion,
                hapticEnabled: store.settings.enableHaptics
            )
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Sound & Haptics")
                .font(.system(size: 13, weight: .semibold))
            settingsCard {
                RoweAppearanceDioramaCard(
                    kind: .sound,
                    title: "Enable Sound",
                    subtitle: "Play subtle tactile chimes when completing tasks or toggling controls.",
                    isOn: Binding(
                        get: { store.settings.enableSound },
                        set: { val in
                            store.updateSettings { $0.enableSound = val }
                            SoundManager.shared.isEnabled = val
                            if val { SoundManager.shared.playComplete() }
                        }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                Divider().opacity(0.25)
                RoweAppearanceDioramaCard(
                    kind: .haptics,
                    title: "Enable Haptics",
                    subtitle: "Trigger trackpad haptic detents on snaps, toggles, and cross-outs.",
                    isOn: Binding(
                        get: { store.settings.enableHaptics },
                        set: { val in
                            store.updateSettings { $0.enableHaptics = val }
                            HapticsManager.shared.isEnabled = val
                            if val { HapticsManager.shared.taskCrossOutBuzz() }
                        }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Sidebar & Navigation")
                .font(.system(size: 13, weight: .semibold))
            settingsCard {
                RoweAppearanceDioramaCard(
                    kind: .hideClasses,
                    title: "Hide Classes",
                    subtitle: "Hide the Classes view from the sidebar.",
                    isOn: Binding(
                        get: { store.settings.hideClassesTab },
                        set: { val in store.updateSettings { $0.hideClassesTab = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                Divider().opacity(0.25)
                RoweAppearanceDioramaCard(
                    kind: .hideCalendar,
                    title: "Hide Calendar",
                    subtitle: "Hide the Calendar view from the sidebar.",
                    isOn: Binding(
                        get: { store.settings.hideCalendarTab },
                        set: { val in store.updateSettings { $0.hideCalendarTab = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Additional Options")
                .font(.system(size: 13, weight: .semibold))
            settingsCard {
                RoweAppearanceDioramaCard(
                    kind: .applyDocStyleToApp,
                    title: "Apply Document Style to the App",
                    subtitle: "Tint the surrounding sidebar and chrome with the active document's paper theme.",
                    isOn: Binding(
                        get: { store.settings.applyDocumentStyleToApp },
                        set: { val in store.updateSettings { $0.applyDocumentStyleToApp = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                Divider().opacity(0.25)
                RoweAppearanceDioramaCard(
                    kind: .largeDocImages,
                    title: "Large Images in Docs",
                    subtitle: "Render images at full document width instead of compact thumbnails.",
                    isOn: Binding(
                        get: { store.settings.largeDocumentImages },
                        set: { val in store.updateSettings { $0.largeDocumentImages = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                Divider().opacity(0.25)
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
                Divider().opacity(0.25)
                RoweAppearanceDioramaCard(
                    kind: .reduceAnimations,
                    title: "Reduce Animations",
                    subtitle: "Replace elastic springs and bounces with calm, direct transitions.",
                    isOn: Binding(
                        get: { store.settings.reduceAnimations },
                        set: { val in store.updateSettings { $0.reduceAnimations = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                Divider().opacity(0.25)
                RoweAppearanceDioramaCard(
                    kind: .crazyTaskCompose,
                    title: "Crazy Task Compose Animation",
                    subtitle: "Launch new tasks as refractive Liquid Glass droplets into your list.",
                    isOn: Binding(
                        get: { store.settings.crazyTaskComposeAnimation },
                        set: { val in store.updateSettings { $0.crazyTaskComposeAnimation = val } }
                    ),
                    accentColor: accent,
                    reduceMotion: reduceMotion,
                    hapticEnabled: store.settings.enableHaptics
                )
                Divider().opacity(0.25)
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
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Application Icon")
                .font(.system(size: 13, weight: .semibold))
            Text("Choose between Light and Dark macOS application icons.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                ForEach(RoweIconVariant.allCases) { variant in
                    let isSelected = store.settings.selectedAppIconIndex == variant.rawValue
                    Button {
                        HapticsManager.shared.tap()
                        store.updateSettings { $0.selectedAppIconIndex = variant.rawValue }
                        RoweAppIconRenderer.applyDockIcon(
                            variantIndex: variant.rawValue,
                            accentHex: store.settings.accentColor.hex
                        )
                    } label: {
                        VStack(spacing: 6) {
                            RoweAppIconPreview(
                                variant: variant,
                                accentHex: store.settings.accentColor.hex,
                                size: 54
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.2)
                                    .padding(-3)
                            )
                            Text(variant.label)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }

    @ViewBuilder
    private var advancedBody: some View {
        VStack(spacing: 8) {
            RoweIsometricArtwork(kind: .globalSearch, size: 104, isPaused: store.settings.reduceAnimations)
            Text("Global Search & Index")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
            Text("Tune ⌘K search depth, auto-deepening, and local query cache.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)

        VStack(alignment: .leading, spacing: 8) {
            Text("Global Search & Index (⌘K)").font(.system(size: 13, weight: .semibold))
            settingsCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Maximum Search Depth")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("Controls how far ⌘K deepens when nothing is found in your current view.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    LiquidGlassSegmentedControl(
                        items: SearchMaxDepth.allCases,
                        selection: Binding(
                            get: { store.settings.searchMaxDepth },
                            set: { depth in store.updateSettings { $0.searchMaxDepth = depth } }
                        ),
                        height: 30,
                        title: \.label
                    )
                }

                Divider().opacity(0.25)

                settingsToggleRow("Auto-Deepen When Current View Is Sparse", isOn: Binding(
                    get: { store.settings.searchAutoDeepen },
                    set: { val in
                        HapticsManager.shared.toggle()
                        store.updateSettings { $0.searchAutoDeepen = val }
                    }
                ))

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Query Cache Limit")
                        .font(.system(size: 12.5, weight: .medium))
                    LiquidGlassSegmentedControl(
                        items: [0, 32, 64, 128, 256],
                        selection: Binding(
                            get: { store.settings.searchCacheLimit },
                            set: { limit in store.updateSettings { $0.searchCacheLimit = limit } }
                        ),
                        height: 30,
                        title: { $0 == 0 ? "Off" : "\($0)" }
                    )
                }

                Divider().opacity(0.25)

                HStack(spacing: 8) {
                    Text("\(store.searchIndexStats.indexedRecordCount) items · \(store.searchIndexStats.uniqueTokenCount) tokens · \(store.searchIndexStats.cachedQueryCount) cached")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    GlassPillButton("Clear Cache", systemImage: "trash") {
                        store.clearSearchCache()
                    }
                    GlassPillButton("Rebuild Index", systemImage: "arrow.clockwise") {
                        store.rebuildSearchIndex()
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Appearance").font(.system(size: 13, weight: .semibold))
            settingsCard {
                HStack {
                    Text("Completed Tasks in Docs")
                        .font(.system(size: 13))
                    Spacer()
                    RoweGlassMenuPicker(
                        items: CompletedTaskStyle.allCases,
                        selection: Binding(
                            get: { store.settings.completedTaskStyle },
                            set: { val in store.updateSettings { $0.completedTaskStyle = val } }
                        ),
                        titleForItem: \.rawValue
                    )
                }
                Divider().opacity(0.25)
                HStack {
                    Text("Date Links")
                        .font(.system(size: 13))
                    Spacer()
                    RoweGlassMenuPicker(
                        items: DateLinkStyle.allCases,
                        selection: Binding(
                            get: { store.settings.dateLinkStyle },
                            set: { val in store.updateSettings { $0.dateLinkStyle = val } }
                        ),
                        titleForItem: \.rawValue
                    )
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Calendar").font(.system(size: 13, weight: .semibold))
            settingsCard {
                HStack {
                    Text("Start Week On")
                        .font(.system(size: 13))
                    Spacer()
                    RoweGlassMenuPicker(
                        items: WeekStartDay.allCases,
                        selection: Binding(
                            get: { store.settings.weekStartDay },
                            set: { val in store.updateSettings { $0.weekStartDay = val } }
                        ),
                        titleForItem: \.rawValue
                    )
                }
                Divider().opacity(0.25)
                HStack {
                    Text("Default Start of Day")
                        .font(.system(size: 13))
                    Spacer()
                    RoweGlassStepper(
                        value: Binding(
                            get: { store.settings.defaultDayStartHour },
                            set: { val in store.updateSettings { $0.defaultDayStartHour = val } }
                        ),
                        range: 5...12,
                        displayValue: "\(store.settings.defaultDayStartHour):00"
                    )
                }
            }
        }

        settingsCard {
            settingsToggleRow("Select text across multiple blocks – Beta", isOn: Binding(
                get: { store.settings.multiBlockInlineSelection },
                set: { val in
                    HapticsManager.shared.toggle()
                    store.updateSettings { $0.multiBlockInlineSelection = val }
                }
            ))
        }
    }

    @ViewBuilder
    private var notificationsBody: some View {
        settingsCard {
            settingsToggleRow("Push Notifications", isOn: Binding(
                get: { store.settings.pushNotificationsEnabled },
                set: { val in store.updateSettings { $0.pushNotificationsEnabled = val } }
            ))
            Divider().opacity(0.25)
            settingsToggleRow("Email Notifications", isOn: Binding(
                get: { store.settings.emailNotificationsEnabled },
                set: { val in store.updateSettings { $0.emailNotificationsEnabled = val } }
            ))
            Divider().opacity(0.25)
            settingsToggleRow("Receive Daily Email", isOn: Binding(
                get: { store.settings.dailyEmailEnabled },
                set: { val in store.updateSettings { $0.dailyEmailEnabled = val } }
            ))
        }
    }

    @ViewBuilder
    private var diagnosticsBody: some View {
        settingsCard {
            statRow("Space", value: store.space.name)
            Divider().opacity(0.25)
            statRow(store.syncDiagnostics.status.rawValue, value: store.syncDiagnostics.lastSyncedAt.formatted(date: .numeric, time: .standard))
            Divider().opacity(0.25)
            Button {
                HapticsManager.shared.tap()
                store.triggerSyncNow()
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.plain)
        }

        settingsCard {
            statRow(
                "Sync History",
                value: "New: \(store.syncDiagnostics.pendingCount) > Uploading: \(store.syncDiagnostics.uploadingCount) > Synced: \(store.syncDiagnostics.syncedCount)"
            )
            Divider().opacity(0.25)
            statRow("Device ID", value: String(store.diagnosticDeviceId.prefix(12)))
            Divider().opacity(0.25)
            statRow("Pending Dirty Docs", value: "\(store.pendingDirtyDocumentCount)")
            Divider().opacity(0.25)
            statRow("Active Conflict Docs", value: "\(store.syncConflictDocumentCount)")
        }

        settingsCard {
            settingsToggleRow(
                "Sync Diagnostics Logging",
                subtitle: "Records pushes, pulls, SSE wakeups, clock skew, and (Sync Conflict) fork diffs locally for debugging.",
                titleFont: .system(size: 13, weight: .semibold),
                isOn: Binding(
                    get: { store.settings.enableSyncDiagnostics || SyncDiagnosticLogger.shared.isEnabled },
                    set: { enabled in
                        HapticsManager.shared.tap()
                        store.setSyncDiagnosticsEnabled(enabled)
                    }
                )
            )
            Divider().opacity(0.25)
            HStack(spacing: 10) {
                GlassPillButton("Copy Sync Logs", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.buildSyncDiagnosticLogText(), forType: .string)
                }
                GlassPillButton("Reveal Log File", systemImage: "folder") {
                    if let url = store.exportSyncDiagnosticLogFile() {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                GlassPillButton("Clear Logs", systemImage: "trash") {
                    SyncDiagnosticLogger.shared.clear()
                }
            }
        }

        settingsCard {
            Button(role: .destructive) {
                HapticsManager.shared.destructive()
                store.resetSync()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reset Sync Now")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red)
                    Text("Resets the local sync scheduler queue. Your local documents remain intact.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Local Account Profile

    @ViewBuilder
    private var accountBody: some View {
        HStack(spacing: 16) {
            SpaceAvatarView(space: store.space, size: 64, cornerRadius: 16)
            VStack(alignment: .leading, spacing: 6) {
                Text(editedAuthorName.isEmpty ? "Local Profile" : editedAuthorName)
                    .font(.system(size: 15, weight: .semibold))
                HStack(spacing: 10) {
                    GlassPillButton("Choose Photo", systemImage: "photo") {
                        if let b64 = SpaceAvatarView.pickAvatarImageBase64() {
                            store.updateAvatarImageBase64(b64)
                        }
                    }
                    if store.space.avatarImageBase64 != nil {
                        Button("Remove") {
                            HapticsManager.shared.tap()
                            store.updateAvatarImageBase64(nil)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))

        settingsCard {
            VStack(alignment: .leading, spacing: 4) {
                Text("Display Name").font(.system(size: 11.5)).foregroundStyle(.secondary)
                TextField("Your Name", text: $editedAuthorName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium))
                    .onChange(of: editedAuthorName) { _, val in store.updateProfile(authorName: val) }
            }
            Divider().opacity(0.25)
            VStack(alignment: .leading, spacing: 4) {
                Text("Email").font(.system(size: 11.5)).foregroundStyle(.secondary)
                TextField("you@example.com", text: $editedEmail)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .onChange(of: editedEmail) { _, val in store.updateProfile(email: val) }
            }
            Divider().opacity(0.25)
            VStack(alignment: .leading, spacing: 4) {
                Text("Bio").font(.system(size: 11.5)).foregroundStyle(.secondary)
                TextField("Short note about yourself…", text: $editedBio)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .onChange(of: editedBio) { _, val in store.updateProfile(bio: val) }
            }
            Divider().opacity(0.25)
            HStack(spacing: 14) {
                RoweGlassGlowArtworkView(kind: .syncOrbit, size: 46, speed: 0.72, glow: 1.0)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cloud Sync Account")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    if let sess = store.authSession {
                        Text("Signed in as \(sess.user.email) · \(sess.serverURL)")
                            .font(.system(size: 13, weight: .medium))
                        if let syncMsg = store.lastSyncStatusMessage {
                            Text(syncMsg)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Local Mode — sign in to sync across devices")
                            .font(.system(size: 13, weight: .medium))
                    }
                }
                Spacer()
                if store.isSignedIn {
                    HStack(spacing: 8) {
                        GlassPillButton("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                            store.triggerManualSync()
                        }
                        GlassPillButton("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", tint: .red) {
                            Task { await store.signOut() }
                        }
                    }
                } else {
                    GlassPillButton("Sign In", systemImage: "person.badge.key") {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.isLoginSheetPresented = true
                        }
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Locked Notes (Zero-Knowledge PIN)")
                .font(.system(size: 13, weight: .semibold))
            settingsCard {
                HStack(spacing: 14) {
                    RoweGlassGlowArtworkView(kind: .vaultLock, size: 46, speed: 0.72, glow: 1.0)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.hasVaultPin ? "PIN Lock Enabled (\(store.vaultEnvelope?.pinLength ?? 6)-Digit)" : "No Lock PIN Set")
                            .font(.system(size: 13, weight: .medium))
                        Text("Locked notes are encrypted with AES-256-GCM on-device before syncing.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.hasVaultPin {
                        HStack(spacing: 8) {
                            if !store.unlockedDocumentIds.isEmpty {
                                GlassPillButton("Lock All", systemImage: "lock.fill") {
                                    store.relockAllDocuments()
                                }
                            }
                            GlassPillButton("Change PIN", systemImage: "key") {
                                store.pinPromptRequest = .changePin
                            }
                        }
                    } else {
                        GlassPillButton("Set Up PIN", systemImage: "lock.badge.plus") {
                            store.pinPromptRequest = .setupPin(lockDocumentId: nil)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var aboutBody: some View {
        HStack(spacing: 18) {
            RoweIsometricArtwork(kind: .welcome, size: 68, isPaused: store.settings.reduceAnimations)

            VStack(alignment: .leading, spacing: 4) {
                Text("Rowe for macOS")
                    .font(.system(size: 16, weight: .bold))
                Text("Shared RoweCore (Swift 6) · Liquid Glass · Zero-Knowledge Vault")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            GlassPillButton("Reset Onboarding", systemImage: "sparkles") {
                store.updateSettings { $0.hasCompletedOnboarding = false }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))

        settingsCard {
            statRow("App", value: "Rowe for macOS")
            Divider().opacity(0.25)
            statRow("Architecture", value: "Shared RoweCore (Swift 6) + SwiftUI Liquid Glass + Isometric Vector Kit")
            Divider().opacity(0.25)
            statRow("Trackpad Haptics", value: "Force Touch Taptic Patterns Enabled")
        }
    }

    private func settingsToggleRow(
        _ title: String,
        subtitle: String? = nil,
        titleFont: Font? = nil,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let titleFont {
                    Text(title)
                        .font(titleFont)
                } else {
                    Text(title)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func statRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .medium))
        }
    }
}
