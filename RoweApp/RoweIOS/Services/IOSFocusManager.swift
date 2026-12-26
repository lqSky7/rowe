import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import Observation
import SwiftUI
import UserNotifications
import RoweCore

public extension DeviceActivityName {
    static var roweDailyFocus: Self { Self("com.rowe.focus.daily") }
}

public extension DeviceActivityEvent.Name {
    static var threshold1m: Self { Self("com.rowe.focus.t1m") }
    static var threshold5m: Self { Self("com.rowe.focus.t5m") }
    static var threshold15m: Self { Self("com.rowe.focus.t15m") }
    static var threshold30m: Self { Self("com.rowe.focus.t30m") }
    static var threshold45m: Self { Self("com.rowe.focus.t45m") }
    static var threshold60m: Self { Self("com.rowe.focus.t60m") }
}

public extension DeviceActivityReport.Context {
    static var roweCircadianHistory: Self { Self("com.rowe.focus.circadianHistory") }
}

/// 100% Native Apple Screen Time (`FamilyControls` + `DeviceActivity`) manager for Rowe on iOS.
/// - Zero Shortcuts / AppIntents hacks.
/// - Zero background polling — all monitoring runs in Apple's Screen Time daemon via `RoweDeviceActivityMonitor`.
/// - Reads existing historical Screen Time data via `RoweDeviceActivityReport` so insights work on Day 1.
@MainActor
@Observable
public final class IOSFocusManager: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = IOSFocusManager()

    public static let categoryId = "ROWE_FOCUS_NUDGE"
    public static let actionAcceptId = "ROWE_FOCUS_ACCEPT"
    public static let actionDismissId = "ROWE_FOCUS_DISMISS"
    public static let actionWorkId = "ROWE_FOCUS_WORK"
    public static let appGroupSuite = "group.com.rowe.shared"
    public static let selectionKey = "rowe.screentime.selection"
    public static let pendingDeviceActivityKey = "rowe.focus.deviceActivityQueue"
    public static let cachedTopTaskKey = "rowe.focus.cachedTopTask"
    public static let cachedDeviceIdKey = "rowe.focus.deviceId"

    public private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
    public private(set) var screenTimeStatus: AuthorizationStatus = AuthorizationCenter.shared.authorizationStatus
    public private(set) var lastAuthorizationError: String? = nil

    public var activitySelection: FamilyActivitySelection = FamilyActivitySelection() {
        didSet {
            // Persist the whole picker value even if only metadata changed. The
            // DeviceActivity schedule depends solely on these three token sets.
            if !isRestoringSelection { persistSelection() }
            if store != nil && screenTimeStatus == .approved && !Self.sameTargets(activitySelection, oldValue) {
                startScreenTimeMonitoring()
            }
        }
    }

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private var pendingSuggestionsById: [String: FocusSuggestion] = [:]
    @ObservationIgnored private let activityCenter = DeviceActivityCenter()

    @ObservationIgnored private var isRestoringSelection = false
    @ObservationIgnored private var registeredSelection: FamilyActivitySelection?

    private static func sameTargets(_ a: FamilyActivitySelection, _ b: FamilyActivitySelection) -> Bool {
        a.applicationTokens == b.applicationTokens && a.categoryTokens == b.categoryTokens
            && a.webDomainTokens == b.webDomainTokens
    }

    private override init() {
        super.init()
        loadPersistedSelection()
    }

    public var isScreenTimeAuthorized: Bool {
        screenTimeStatus == .approved
    }

    public var selectedItemsCount: Int {
        activitySelection.applicationTokens.count
            + activitySelection.categoryTokens.count
            + activitySelection.webDomainTokens.count
    }

    public func configure(with store: WorkspaceStore) {
        self.store = store
        guard store.focusBehavior.isEnabled else {
            stopScreenTimeMonitoring()
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        registerNotificationCategories()
        refreshScreenTimeStatus()
        if !isScreenTimeAuthorized { syncQuickTaskCacheForExtension() }
        Task {
            await refreshNotificationStatus()
            importSharedDeviceActivityEvents()
        }
    }

    public func refreshScreenTimeStatus() {
        guard store?.focusBehavior.isEnabled == true else {
            stopScreenTimeMonitoring()
            return
        }
        screenTimeStatus = AuthorizationCenter.shared.authorizationStatus
        if screenTimeStatus == .approved {
            startScreenTimeMonitoring()
        }
    }

    @discardableResult
    public func requestScreenTimeAuthorization() async -> Bool {
        lastAuthorizationError = nil
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            screenTimeStatus = AuthorizationCenter.shared.authorizationStatus
            if screenTimeStatus == .approved {
                startScreenTimeMonitoring()
                return true
            }
            return false
        } catch {
            screenTimeStatus = AuthorizationCenter.shared.authorizationStatus
            lastAuthorizationError = error.localizedDescription
            return false
        }
    }

    public func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        self.notificationStatus = settings.authorizationStatus
    }

    @discardableResult
    public func requestNotificationPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await refreshNotificationStatus()
            return granted
        } catch {
            return false
        }
    }

    // MARK: - DeviceActivity Monitoring (OS-Driven, 0% App Battery)

    public func startScreenTimeMonitoring() {
        guard screenTimeStatus == .approved else { return }
        guard store?.focusBehavior.isEnabled == true else {
            stopScreenTimeMonitoring()
            return
        }

        syncQuickTaskCacheForExtension()
        if let registeredSelection, Self.sameTargets(registeredSelection, activitySelection),
           activityCenter.activities.contains(.roweDailyFocus) { return }

        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59),
            repeats: true
        )

        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        let thresholds: [(DeviceActivityEvent.Name, Int)] = [
            (.threshold1m, 1),
            (.threshold5m, 5),
            (.threshold15m, 15),
            (.threshold30m, 30),
            (.threshold45m, 45),
            (.threshold60m, 60)
        ]

        let hasSelection = selectedItemsCount > 0
        for (name, mins) in thresholds {
            if hasSelection {
                events[name] = DeviceActivityEvent(
                    applications: activitySelection.applicationTokens,
                    categories: activitySelection.categoryTokens,
                    webDomains: activitySelection.webDomainTokens,
                    threshold: DateComponents(minute: mins)
                )
            } else {
                // Monitor all device activity thresholds until user narrows selection in FamilyActivityPicker
                events[name] = DeviceActivityEvent(
                    threshold: DateComponents(minute: mins)
                )
            }
        }

        activityCenter.stopMonitoring([.roweDailyFocus])
        registeredSelection = nil
        do {
            try activityCenter.startMonitoring(.roweDailyFocus, during: schedule, events: events)
            registeredSelection = activitySelection
        } catch {
            // Leave unregistered so an authorization or settings retry can recover.
        }
    }

    public func stopScreenTimeMonitoring() {
        registeredSelection = nil
        guard activityCenter.activities.contains(.roweDailyFocus) else { return }
        activityCenter.stopMonitoring([.roweDailyFocus])
    }

    /// Shares only whether an eligible task exists, never its title, for background banners.
    public func syncQuickTaskCacheForExtension() {
        guard let store, let defaults = UserDefaults(suiteName: Self.appGroupSuite) else { return }
        if defaults.string(forKey: Self.cachedDeviceIdKey) != store.deviceId {
            defaults.set(store.deviceId, forKey: Self.cachedDeviceIdKey)
        }
        // The extension cannot verify live lock state; transfer only presence, never text.
        if defaults.object(forKey: Self.cachedTopTaskKey) != nil {
            defaults.removeObject(forKey: Self.cachedTopTaskKey)
        }
        let hasQuickTask = store.firstUnlockedNudgeCandidateTask() != nil
        if defaults.bool(forKey: "rowe.focus.hasQuickTask") != hasQuickTask {
            defaults.set(hasQuickTask, forKey: "rowe.focus.hasQuickTask")
        }
    }

    /// Imports threshold intervals recorded by `RoweDeviceActivityMonitor` into `WorkspaceStore`
    /// so iOS Screen Time rhythm syncs cleanly with macOS.
    public func importSharedDeviceActivityEvents() {
        guard let store,
              let defaults = UserDefaults(suiteName: Self.appGroupSuite),
              let data = defaults.data(forKey: Self.pendingDeviceActivityKey),
              let queued = try? JSONDecoder().decode([UsageInterval].self, from: data),
              !queued.isEmpty else {
            return
        }
        store.recordFocusIntervals(queued)
        defaults.removeObject(forKey: Self.pendingDeviceActivityKey)
    }

    // MARK: - Selection Persistence (Shared App Group)

    private func persistSelection() {
        guard let defaults = UserDefaults(suiteName: Self.appGroupSuite),
              let data = try? JSONEncoder().encode(activitySelection) else { return }
        defaults.set(data, forKey: Self.selectionKey)
    }

    private func loadPersistedSelection() {
        guard let defaults = UserDefaults(suiteName: Self.appGroupSuite),
              let data = defaults.data(forKey: Self.selectionKey),
              let decoded = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else { return }
        isRestoringSelection = true
        defer { isRestoringSelection = false }
        activitySelection = decoded
    }

    // MARK: - Interactive Notification Banner Delivery

    private func registerNotificationCategories() {
        let accept = UNNotificationAction(
            identifier: Self.actionAcceptId,
            title: "✓ Do this first",
            options: [.foreground]
        )
        let dismiss = UNNotificationAction(
            identifier: Self.actionDismissId,
            title: "× Not now",
            options: []
        )
        let markWork = UNNotificationAction(
            identifier: Self.actionWorkId,
            title: "Work / Study",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryId,
            actions: [accept, dismiss, markWork],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    public func sendPreviewBanner(for store: WorkspaceStore) async {
        if notificationStatus != .authorized {
            _ = await requestNotificationPermission()
        }
        let suggestion = store.makePreviewFocusSuggestion()
        await postBanner(for: suggestion, isPreview: true)
    }

    public func invalidatePreview(for id: String) async {
        pendingSuggestionsById = pendingSuggestionsById.filter { $0.value.task.documentId != id }
        let defaults = UserDefaults(suiteName: Self.appGroupSuite)
        defaults?.removeObject(forKey: Self.cachedTopTaskKey)
        syncQuickTaskCacheForExtension()
        let center = UNUserNotificationCenter.current()
        func affected(_ request: UNNotificationRequest) -> Bool {
            request.content.userInfo["documentId"] as? String == id || request.identifier.hasPrefix("rowe-st-nudge-")
        }
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter(affected).map(\.identifier))
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request).filter(affected).map(\.identifier))
    }

    public func postBanner(for suggestion: FocusSuggestion, isPreview: Bool) async {
        guard store?.documentAllowsPreview(suggestion.task.documentId) != false else { return }
        pendingSuggestionsById[suggestion.id] = suggestion

        let content = UNMutableNotificationContent()
        content.title = suggestion.headline
        content.body = suggestion.detailLine
        content.categoryIdentifier = Self.categoryId
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.userInfo = [
            "suggestionId": suggestion.id,
            "documentId": suggestion.task.documentId,
            "isPreview": isPreview
        ]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.4, repeats: false)
        let request = UNNotificationRequest(identifier: "rowe-focus-\(suggestion.id)", content: content, trigger: trigger)
        let center = UNUserNotificationCenter.current()
        try? await center.add(request)
        if store?.documentAllowsPreview(suggestion.task.documentId) == false {
            center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
            center.removeDeliveredNotifications(withIdentifiers: [request.identifier])
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let suggestionId = userInfo["suggestionId"] as? String
        let docId = userInfo["documentId"] as? String
        let isPreview = (userInfo["isPreview"] as? Bool) ?? false
        let actionId = response.actionIdentifier

        await MainActor.run {
            let suggestion = suggestionId.flatMap { self.pendingSuggestionsById.removeValue(forKey: $0) }
            guard let store = self.store else { return }

            switch actionId {
            case Self.actionAcceptId, UNNotificationDefaultActionIdentifier:
                if let suggestion, !isPreview {
                    store.recordFocusOutcome(.accepted, for: suggestion)
                }
                if let docId {
                    store.navigate(to: .document(docId))
                }
            case Self.actionDismissId, UNNotificationDismissActionIdentifier:
                if let suggestion, !isPreview {
                    store.recordFocusOutcome(.dismissed, for: suggestion)
                }
            case Self.actionWorkId:
                if let suggestion, !isPreview {
                    store.recordFocusOutcome(.markedProductive, for: suggestion)
                }
            default:
                break
            }
        }
    }
}
