import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
}

public enum AccentColorChoice: String, Codable, CaseIterable, Sendable {
    case slateSky = "Slate Sky"
    case babyPink = "Baby Pink"
    case dustyPeach = "Dusty Peach"
    case sageMist = "Sage Mist"
    case lavenderHaze = "Lavender"
    case periwinkle = "Periwinkle"
    case buttercream = "Buttercream"
    case dustyRose = "Dusty Rose"
    case warmSand = "Warm Sand"
    case graphite = "Graphite"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let direct = AccentColorChoice(rawValue: raw) {
            self = direct
            return
        }
        switch raw {
        case "Blue", "Cyan", "Multicolor": self = .slateSky
        case "Pink": self = .babyPink
        case "Orange": self = .dustyPeach
        case "Green", "Teal": self = .sageMist
        case "Purple", "Indigo": self = .lavenderHaze
        case "Yellow": self = .buttercream
        default: self = .slateSky
        }
    }

    public var hex: String {
        switch self {
        case .slateSky: "#8BA5BE"
        case .babyPink: "#F2B8C6"
        case .dustyPeach: "#E4B49A"
        case .sageMist: "#98B4A3"
        case .lavenderHaze: "#B6A8D4"
        case .periwinkle: "#99A8D4"
        case .buttercream: "#E2CFA0"
        case .dustyRose: "#CFA0AC"
        case .warmSand: "#C5B7A5"
        case .graphite: "#6E737D"
        }
    }

    /// Luminous, soft pastel shade for Light Mode so accents feel airy and refined on light surfaces.
    public var lightHex: String {
        switch self {
        case .slateSky: "#78A7CE"
        case .babyPink: "#EA9BB4"
        case .dustyPeach: "#E9A384"
        case .sageMist: "#7EB79A"
        case .lavenderHaze: "#A996D8"
        case .periwinkle: "#8A9FE2"
        case .buttercream: "#DFC06E"
        case .dustyRose: "#D38FA3"
        case .warmSand: "#C1AC8E"
        case .graphite: "#525864"
        }
    }

    public func resolvedHex(isDark: Bool) -> String {
        if self == .graphite && isDark { return "#E5E7EB" }
        return isDark ? hex : lightHex
    }

    /// Dedicated mid-tone track tint for Switch/Toggle controls so the white switch thumb
    /// ALWAYS stays crisp and legible in both Light and Dark Mode (never white-on-white).
    public func toggleTintHex(isDark: Bool) -> String {
        switch self {
        case .slateSky: isDark ? "#5E82A3" : "#6495BE"
        case .babyPink: isDark ? "#C2768D" : "#D97E9B"
        case .dustyPeach: isDark ? "#BF8063" : "#D88B68"
        case .sageMist: isDark ? "#638F79" : "#6AA486"
        case .lavenderHaze: isDark ? "#8372B0" : "#937EC9"
        case .periwinkle: isDark ? "#697CB8" : "#748AD3"
        case .buttercream: isDark ? "#B59B56" : "#C9A952"
        case .dustyRose: isDark ? "#A86E7F" : "#BF7A8F"
        case .warmSand: isDark ? "#96846C" : "#AC9678"
        case .graphite: isDark ? "#6B7280" : "#525864"
        }
    }

    /// Returns true when the resolved accent fill is light enough that dark foreground
    /// glyphs (such as task checkbox checkmarks or badge labels) provide crisp contrast over white.
    public func prefersDarkForeground(isDark: Bool) -> Bool {
        let cleaned = resolvedHex(isDark: isDark).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = UInt32(cleaned, radix: 16) else {
            return self == .graphite && isDark
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.50
    }

    /// Muted, lower-saturation shade for calm surface fills like Calendar date cards.
    public var dullHex: String {
        switch self {
        case .slateSky: "#6E8296"
        case .babyPink: "#C89BA6"
        case .dustyPeach: "#BA9582"
        case .sageMist: "#7C9386"
        case .lavenderHaze: "#9489AC"
        case .periwinkle: "#7E8AA8"
        case .buttercream: "#B7A986"
        case .dustyRose: "#A8848E"
        case .warmSand: "#9E9386"
        case .graphite: "#636770"
        }
    }
}


public enum CompletedTaskStyle: String, Codable, CaseIterable, Sendable {
    case strikethrough = "Strikethrough"
    case fadeOnly = "Fade Only"
    case hide = "Hide Completed"
}

public enum DateLinkStyle: String, Codable, CaseIterable, Sendable {
    case badge = "Badge"
    case inlineText = "Inline Text"
}

public enum WeekStartDay: String, Codable, CaseIterable, Sendable {
    case sunday = "Sunday"
    case monday = "Monday"
    case saturday = "Saturday"
}

public enum SearchMaxDepth: Int, Codable, CaseIterable, Comparable, Sendable {
    case currentView = 1
    case relatedScope = 2
    case everything = 3

    public static func < (lhs: SearchMaxDepth, rhs: SearchMaxDepth) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .currentView: return "Current View"
        case .relatedScope: return "Related"
        case .everything: return "Everything"
        }
    }
}

public enum IconPackChoice: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case sfSymbols = "sf_symbols"
    case mingcuteLine = "mingcute_line"
    case mingcuteDuotone = "mingcute_duotone"
    case mingcuteFill = "mingcute_fill"
    case pastel = "pastel"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let direct = IconPackChoice(rawValue: raw) {
            self = direct
            return
        }
        switch raw {
        case "rune_outline", "rune_pixelated": self = .mingcuteLine
        case "rune_duotone": self = .mingcuteDuotone
        case "rune_fill": self = .mingcuteFill
        default: self = .sfSymbols
        }
    }

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sfSymbols: return "SF Symbols"
        case .mingcuteLine: return "MingCute Line"
        case .mingcuteDuotone: return "MingCute Duotone"
        case .mingcuteFill: return "MingCute Fill"
        case .pastel: return "Pastel"
        }
    }

    public var subtitle: String {
        switch self {
        case .sfSymbols: return "Apple native"
        case .mingcuteLine: return "Soft rounded outline"
        case .mingcuteDuotone: return "Two-tone layered"
        case .mingcuteFill: return "Soft solid fill"
        case .pastel: return "Flat pastel color"
        }
    }

    public var isColored: Bool {
        self == .pastel
    }

    public var runeStyleKey: String? {
        switch self {
        case .sfSymbols: return nil
        case .mingcuteLine: return "mingcute_line"
        case .mingcuteDuotone: return "mingcute_duotone"
        case .mingcuteFill: return "mingcute_fill"
        case .pastel: return "pastel"
        }
    }
}

public struct AppSettings: Codable, Hashable, Sendable {
    public var appearanceMode: AppearanceMode
    public var accentColor: AccentColorChoice
    public var iconPack: IconPackChoice
    public var macOSUIScale: Double
    public var enableSound: Bool
    public var enableHaptics: Bool
    public var applyDocumentStyleToApp: Bool
    public var largeDocumentImages: Bool
    public var useLiquidGlassHabitCards: Bool
    public var reduceAnimations: Bool
    public var crazyTaskComposeAnimation: Bool
    public var crazySyncAnimation: Bool
    public var crazyPinboardComposer: Bool
    public var crazyCalendarTaskComposer: Bool
    public var crazyAllDocsView: Bool
    public var crazyClassView: Bool
    public var hideClassesTab: Bool
    public var hideCalendarTab: Bool
    public var selectedAppIconIndex: Int
    public var allDocsViewStyleRaw: String
    public var allDocsSortOrderRaw: String
    public var showDailyNotesInAllDocs: Bool
    public var hasCompletedOnboarding: Bool

    public var completedTaskStyle: CompletedTaskStyle
    public var dateLinkStyle: DateLinkStyle
    public var weekStartDay: WeekStartDay
    public var defaultDayStartHour: Int
    public var quickEntryShortcut: String
    public var externalLocationsEnabled: Bool
    public var multiBlockInlineSelection: Bool

    public var pushNotificationsEnabled: Bool
    public var emailNotificationsEnabled: Bool
    public var reminderEmailsEnabled: Bool
    public var dailyEmailEnabled: Bool

    public var searchMaxDepth: SearchMaxDepth
    public var searchAutoDeepen: Bool
    public var searchCacheLimit: Int

    public var enableSyncDiagnostics: Bool

    public var showSidebarMascot: Bool
    public var mascotShapeRaw: String
    public var mascotStyleRaw: String
    public var mascotColorRaw: String
    public var mascotPlushTransitionRaw: String

    public init(
        appearanceMode: AppearanceMode = .system,
        accentColor: AccentColorChoice = .graphite,
        iconPack: IconPackChoice = .sfSymbols,
        macOSUIScale: Double = 1.0,
        enableSound: Bool = false,
        enableHaptics: Bool = true,
        applyDocumentStyleToApp: Bool = true,
        largeDocumentImages: Bool = true,
        useLiquidGlassHabitCards: Bool = false,
        reduceAnimations: Bool = false,
        crazyTaskComposeAnimation: Bool = true,
        crazySyncAnimation: Bool = true,
        crazyPinboardComposer: Bool = false,
        crazyCalendarTaskComposer: Bool = false,
        crazyAllDocsView: Bool = false,
        crazyClassView: Bool = false,
        hideClassesTab: Bool = false,
        hideCalendarTab: Bool = false,
        selectedAppIconIndex: Int = 0,
        allDocsViewStyleRaw: String = "grid",
        allDocsSortOrderRaw: String = "Updated",
        showDailyNotesInAllDocs: Bool = true,
        hasCompletedOnboarding: Bool = false,
        completedTaskStyle: CompletedTaskStyle = .strikethrough,
        dateLinkStyle: DateLinkStyle = .badge,
        weekStartDay: WeekStartDay = .sunday,
        defaultDayStartHour: Int = 9,
        quickEntryShortcut: String = "⌃ Space",
        externalLocationsEnabled: Bool = false,
        multiBlockInlineSelection: Bool = true,
        pushNotificationsEnabled: Bool = true,
        emailNotificationsEnabled: Bool = false,
        reminderEmailsEnabled: Bool = false,
        dailyEmailEnabled: Bool = false,
        searchMaxDepth: SearchMaxDepth = .everything,
        searchAutoDeepen: Bool = true,
        searchCacheLimit: Int = 128,
        enableSyncDiagnostics: Bool = false,
        showSidebarMascot: Bool = true,
        mascotShapeRaw: String = "circle",
        mascotStyleRaw: String = "plush",
        mascotColorRaw: String = "accent",
        mascotPlushTransitionRaw: String = "flip"
    ) {
        self.appearanceMode = appearanceMode
        self.accentColor = accentColor
        self.iconPack = iconPack
        self.macOSUIScale = macOSUIScale
        self.enableSound = enableSound
        self.enableHaptics = enableHaptics
        self.applyDocumentStyleToApp = applyDocumentStyleToApp
        self.largeDocumentImages = largeDocumentImages
        self.useLiquidGlassHabitCards = useLiquidGlassHabitCards
        self.reduceAnimations = reduceAnimations
        self.crazyTaskComposeAnimation = crazyTaskComposeAnimation
        self.crazySyncAnimation = crazySyncAnimation
        self.crazyPinboardComposer = crazyPinboardComposer
        self.crazyCalendarTaskComposer = crazyCalendarTaskComposer
        self.crazyAllDocsView = crazyAllDocsView
        self.crazyClassView = crazyClassView
        self.hideClassesTab = hideClassesTab
        self.hideCalendarTab = hideCalendarTab
        self.selectedAppIconIndex = selectedAppIconIndex
        self.allDocsViewStyleRaw = allDocsViewStyleRaw
        self.allDocsSortOrderRaw = allDocsSortOrderRaw
        self.showDailyNotesInAllDocs = showDailyNotesInAllDocs
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.completedTaskStyle = completedTaskStyle
        self.dateLinkStyle = dateLinkStyle
        self.weekStartDay = weekStartDay
        self.defaultDayStartHour = defaultDayStartHour
        self.quickEntryShortcut = quickEntryShortcut
        self.externalLocationsEnabled = externalLocationsEnabled
        self.multiBlockInlineSelection = multiBlockInlineSelection
        self.pushNotificationsEnabled = pushNotificationsEnabled
        self.emailNotificationsEnabled = emailNotificationsEnabled
        self.reminderEmailsEnabled = reminderEmailsEnabled
        self.dailyEmailEnabled = dailyEmailEnabled
        self.searchMaxDepth = searchMaxDepth
        self.searchAutoDeepen = searchAutoDeepen
        self.searchCacheLimit = searchCacheLimit
        self.enableSyncDiagnostics = enableSyncDiagnostics
        self.showSidebarMascot = showSidebarMascot
        self.mascotShapeRaw = mascotShapeRaw
        self.mascotStyleRaw = mascotStyleRaw
        self.mascotColorRaw = mascotColorRaw
        self.mascotPlushTransitionRaw = mascotPlushTransitionRaw
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .system
        accentColor = try c.decodeIfPresent(AccentColorChoice.self, forKey: .accentColor) ?? .graphite
        iconPack = try c.decodeIfPresent(IconPackChoice.self, forKey: .iconPack) ?? .sfSymbols
        macOSUIScale = try c.decodeIfPresent(Double.self, forKey: .macOSUIScale) ?? 1.0
        enableSound = try c.decodeIfPresent(Bool.self, forKey: .enableSound) ?? false
        enableHaptics = try c.decodeIfPresent(Bool.self, forKey: .enableHaptics) ?? true
        applyDocumentStyleToApp = try c.decodeIfPresent(Bool.self, forKey: .applyDocumentStyleToApp) ?? true
        largeDocumentImages = try c.decodeIfPresent(Bool.self, forKey: .largeDocumentImages) ?? true
        useLiquidGlassHabitCards = try c.decodeIfPresent(Bool.self, forKey: .useLiquidGlassHabitCards) ?? false
        reduceAnimations = try c.decodeIfPresent(Bool.self, forKey: .reduceAnimations) ?? false
        crazyTaskComposeAnimation = try c.decodeIfPresent(Bool.self, forKey: .crazyTaskComposeAnimation) ?? true
        crazySyncAnimation = try c.decodeIfPresent(Bool.self, forKey: .crazySyncAnimation) ?? true
        crazyPinboardComposer = try c.decodeIfPresent(Bool.self, forKey: .crazyPinboardComposer) ?? false
        crazyCalendarTaskComposer = try c.decodeIfPresent(Bool.self, forKey: .crazyCalendarTaskComposer) ?? false
        crazyAllDocsView = try c.decodeIfPresent(Bool.self, forKey: .crazyAllDocsView) ?? false
        crazyClassView = try c.decodeIfPresent(Bool.self, forKey: .crazyClassView) ?? false
        hideClassesTab = try c.decodeIfPresent(Bool.self, forKey: .hideClassesTab) ?? false
        hideCalendarTab = try c.decodeIfPresent(Bool.self, forKey: .hideCalendarTab) ?? false
        selectedAppIconIndex = try c.decodeIfPresent(Int.self, forKey: .selectedAppIconIndex) ?? 0
        allDocsViewStyleRaw = try c.decodeIfPresent(String.self, forKey: .allDocsViewStyleRaw) ?? "grid"
        allDocsSortOrderRaw = try c.decodeIfPresent(String.self, forKey: .allDocsSortOrderRaw) ?? "Updated"
        showDailyNotesInAllDocs = try c.decodeIfPresent(Bool.self, forKey: .showDailyNotesInAllDocs) ?? true
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        completedTaskStyle = try c.decodeIfPresent(CompletedTaskStyle.self, forKey: .completedTaskStyle) ?? .strikethrough
        dateLinkStyle = try c.decodeIfPresent(DateLinkStyle.self, forKey: .dateLinkStyle) ?? .badge
        weekStartDay = try c.decodeIfPresent(WeekStartDay.self, forKey: .weekStartDay) ?? .sunday
        defaultDayStartHour = try c.decodeIfPresent(Int.self, forKey: .defaultDayStartHour) ?? 9
        quickEntryShortcut = try c.decodeIfPresent(String.self, forKey: .quickEntryShortcut) ?? "⌃ Space"
        externalLocationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .externalLocationsEnabled) ?? false
        multiBlockInlineSelection = try c.decodeIfPresent(Bool.self, forKey: .multiBlockInlineSelection) ?? true
        pushNotificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .pushNotificationsEnabled) ?? true
        emailNotificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .emailNotificationsEnabled) ?? false
        reminderEmailsEnabled = try c.decodeIfPresent(Bool.self, forKey: .reminderEmailsEnabled) ?? false
        dailyEmailEnabled = try c.decodeIfPresent(Bool.self, forKey: .dailyEmailEnabled) ?? false
        searchMaxDepth = try c.decodeIfPresent(SearchMaxDepth.self, forKey: .searchMaxDepth) ?? .everything
        searchAutoDeepen = try c.decodeIfPresent(Bool.self, forKey: .searchAutoDeepen) ?? true
        searchCacheLimit = try c.decodeIfPresent(Int.self, forKey: .searchCacheLimit) ?? 128
        enableSyncDiagnostics = try c.decodeIfPresent(Bool.self, forKey: .enableSyncDiagnostics) ?? false
        showSidebarMascot = try c.decodeIfPresent(Bool.self, forKey: .showSidebarMascot) ?? true
        mascotShapeRaw = try c.decodeIfPresent(String.self, forKey: .mascotShapeRaw) ?? "circle"
        mascotStyleRaw = try c.decodeIfPresent(String.self, forKey: .mascotStyleRaw) ?? "plush"
        mascotColorRaw = try c.decodeIfPresent(String.self, forKey: .mascotColorRaw) ?? "accent"
        mascotPlushTransitionRaw = try c.decodeIfPresent(String.self, forKey: .mascotPlushTransitionRaw) ?? "flip"
    }
}

public struct WorkspaceStats: Hashable, Sendable {
    public var storageBytes: Int64
    public var cloudStorageBytes: Int64
    public var documentCount: Int
    public var blockCount: Int
    public var pageCount: Int
    public var wordCount: Int
    public var characterCount: Int
    public var estimatedReadingMinutes: Int

    public init(
        storageBytes: Int64 = 0,
        cloudStorageBytes: Int64 = 0,
        documentCount: Int = 0,
        blockCount: Int = 0,
        pageCount: Int = 0,
        wordCount: Int = 0,
        characterCount: Int = 0,
        estimatedReadingMinutes: Int = 0
    ) {
        self.storageBytes = storageBytes
        self.cloudStorageBytes = cloudStorageBytes
        self.documentCount = documentCount
        self.blockCount = blockCount
        self.pageCount = pageCount
        self.wordCount = wordCount
        self.characterCount = characterCount
        self.estimatedReadingMinutes = estimatedReadingMinutes
    }
}

/// Persists per-document vertical scroll offsets locally across app launches on both macOS and iOS.
@MainActor
public final class DocumentScrollPositionStore {
    public static let shared = DocumentScrollPositionStore()

    private static let storageKey = "rowe.documentScrollOffsets.v1"
    private static let maxEntries = 500
    private var offsets: [String: Double]
    private var flushWorkItem: DispatchWorkItem?
    private var flushDeadline: DispatchTime = .now()
    private let now: () -> DispatchTime
    private let enqueue: (DispatchTime, DispatchWorkItem) -> Void
    private let persist: ([String: Double]) -> Void

    private convenience init() {
        self.init(offsets: (UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: Double]) ?? [:],
                  now: { .now() },
                  enqueue: { DispatchQueue.main.asyncAfter(deadline: $0, execute: $1) },
                  persist: { UserDefaults.standard.set($0, forKey: Self.storageKey) })
    }

    // Injectable monotonic clock and main-queue scheduler keep debounce behavior testable.
    init(offsets: [String: Double], now: @escaping () -> DispatchTime,
         enqueue: @escaping (DispatchTime, DispatchWorkItem) -> Void,
         persist: @escaping ([String: Double]) -> Void) {
        self.offsets = offsets
        self.now = now
        self.enqueue = enqueue
        self.persist = persist
    }

    public func offset(for documentId: String) -> Double {
        offsets[documentId] ?? 0
    }

    public func save(offset: Double, for documentId: String, immediate: Bool = false) {
        let clamped = max(0, offset)
        if abs((offsets[documentId] ?? 0) - clamped) < 0.5 && !immediate {
            return
        }
        if clamped < 1 {
            offsets.removeValue(forKey: documentId)
        } else {
            offsets[documentId] = clamped
            if offsets.count > Self.maxEntries, let firstKey = offsets.keys.first(where: { $0 != documentId }) {
                offsets.removeValue(forKey: firstKey)
            }
        }
        if immediate {
            flushWorkItem?.cancel()
            flushWorkItem = nil
            persist(offsets)
        } else {
            // Extend the quiet deadline without enqueuing a cancelled closure for every frame.
            flushDeadline = now() + .milliseconds(350)
            scheduleFlushIfNeeded()
        }
    }

    private func scheduleFlushIfNeeded() {
        guard flushWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.flushWorkItem = nil
            if self.now() < self.flushDeadline {
                self.scheduleFlushIfNeeded()
            } else {
                self.persist(self.offsets)
            }
        }
        flushWorkItem = work
        enqueue(flushDeadline, work)
    }
}
