import Foundation
import Testing
@testable import RoweCore

@Suite("Rowe Habit Cards Core Tests")
struct HabitCardTests {

    @Test("Rotation modes resolve Daily, Weekdays, and calendar-day anchored N-Day Cycle accurately")
    func rotationModesResolveAccurately() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!

        let dec12 = HabitMetadata.parseDateKey("2026-12-12", calendar: cal)! // Saturday (weekday 7)
        let dec13 = HabitMetadata.parseDateKey("2026-12-13", calendar: cal)! // Sunday (weekday 1)
        let dec14 = HabitMetadata.parseDateKey("2026-12-14", calendar: cal)! // Monday (weekday 2)
        let dec15 = HabitMetadata.parseDateKey("2026-12-15", calendar: cal)! // Tuesday (weekday 3)
        let dec16 = HabitMetadata.parseDateKey("2026-12-16", calendar: cal)! // Wednesday (weekday 4)

        // 1. Daily
        let daily = HabitMetadata(title: "Hydrate", rotationMode: .daily, dailyContent: "Electrolytes\nWater")
        #expect(daily.resolvedContent(for: dec13, calendar: cal) == "Electrolytes\nWater")
        #expect(daily.resolvedLines(for: dec13, calendar: cal) == ["Electrolytes", "Water"])

        // 2. Weekdays
        let weekdays = HabitMetadata(
            title: "AM Routine",
            rotationMode: .weekdays,
            dailyContent: "Fallback SPF",
            weekdayEntries: [
                "1": "Vitamin C + SPF",
                "2": "Niacinamide + SPF"
            ]
        )
        #expect(weekdays.resolvedContent(for: dec13, calendar: cal) == "Vitamin C + SPF")
        #expect(weekdays.resolvedContent(for: dec14, calendar: cal) == "Niacinamide + SPF")
        #expect(weekdays.resolvedContent(for: dec15, calendar: cal) == "Fallback SPF")

        // 3. Calendar-day anchored N-Day Cycle (advances strictly by calendar day even if skipped)
        let cycle = HabitMetadata(
            title: "PM Skincare",
            rotationMode: .cycle,
            cycleEntries: ["Exfoliate", "Retinol", "Recovery 1", "Recovery 2"],
            cycleAnchorDateKey: "2026-12-12"
        )
        #expect(cycle.resolvedContent(for: dec12, calendar: cal) == "Exfoliate")
        #expect(cycle.resolvedContent(for: dec13, calendar: cal) == "Retinol")
        #expect(cycle.resolvedContent(for: dec14, calendar: cal) == "Recovery 1")
        #expect(cycle.resolvedContent(for: dec15, calendar: cal) == "Recovery 2")
        #expect(cycle.resolvedContent(for: dec16, calendar: cal) == "Exfoliate") // wraps cleanly
    }

    @Test("Per-day logs never carry over skipped days and CRDT merge preserves independent day logs")
    func perDayLogsAndCRDTMerge() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let yesterday = HabitMetadata.parseDateKey("2026-12-12", calendar: cal)!
        let today = HabitMetadata.parseDateKey("2026-12-13", calendar: cal)!

        let t1 = Date(timeIntervalSince1970: 1_700_000_100)
        let t2 = Date(timeIntervalSince1970: 1_700_000_200)

        let local = HabitMetadata(
            title: "PM Skincare",
            rotationMode: .cycle,
            cycleEntries: ["BHA", "Retinol"],
            cycleAnchorDateKey: "2026-12-12",
            logs: [
                "2026-12-13": HabitDayLog(isCompleted: true, completedAt: t2, note: "Buffered with ceramide", updatedAt: t2)
            ]
        )
        let remote = HabitMetadata(
            title: "PM Skincare Updated",
            rotationMode: .cycle,
            cycleEntries: ["BHA", "Retinol 0.5%"],
            cycleAnchorDateKey: "2026-12-12",
            logs: [
                "2026-12-12": HabitDayLog(isCompleted: true, completedAt: t1, note: "Felt smooth", updatedAt: t1),
                "2026-12-13": HabitDayLog(isCompleted: false, completedAt: nil, note: "", updatedAt: t1)
            ]
        )

        // Skipped yesterday on local does not affect today
        #expect(local.isCompleted(on: yesterday, calendar: cal) == false)
        #expect(local.isCompleted(on: today, calendar: cal) == true)
        #expect(local.note(on: today, calendar: cal) == "Buffered with ceramide")

        // CRDT merge: remote has newer doc title, local has newer 2026-12-13 log, remote has 2026-12-12 log
        let merged = HabitMetadata.merge(local: local, remote: remote, localDocUpdatedAt: t1, remoteDocUpdatedAt: t2)
        #expect(merged.title == "PM Skincare Updated")
        #expect(merged.isCompleted(on: yesterday, calendar: cal) == true)
        #expect(merged.note(on: yesterday, calendar: cal) == "Felt smooth")
        #expect(merged.isCompleted(on: today, calendar: cal) == true)
        #expect(merged.note(on: today, calendar: cal) == "Buffered with ceramide")
    }

    @Test("SyncDocumentPayloadEnvelope preserves HabitMetadata and excludes habits from visibleDocuments")
    @MainActor
    func syncEnvelopeAndStoreVisibility() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-habit-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)
        let initialVisibleCount = store.visibleDocuments.count

        let today = Calendar.current.startOfDay(for: Date())
        let habitDoc = store.createHabit(
            title: "PM Skincare",
            rotationMode: .cycle,
            cycleEntries: ["Gentle Cleanser\nBHA 2%", "Oil Cleanser\nRetinol 0.5%\nCeramide Cream"]
        )
        store.setHabitLog(id: habitDoc.id, on: today, isCompleted: true, note: "Extra moisturizer tonight")

        #expect(habitDoc.isHabitCard == true)
        #expect(habitDoc.id.hasPrefix(RoweDocument.habitDocumentIdPrefix))
        #expect(store.visibleDocuments.count == initialVisibleCount)
        #expect(store.allHabits().contains(where: { $0.id == habitDoc.id }))

        let updatedDoc = store.habitDocument(for: habitDoc.id)!
        #expect(updatedDoc.habitMetadata?.isCompleted(on: today) == true)
        #expect(updatedDoc.habitMetadata?.note(on: today) == "Extra moisturizer tonight")

        let env = WorkspaceStore.SyncDocumentPayloadEnvelope(
            blocks: [],
            style: nil,
            isClassDocument: nil,
            lastClassPageDateKey: nil,
            classCardStyle: nil,
            isPinboardItem: nil,
            pinMetadata: nil,
            isHabitCard: true,
            habitMetadata: updatedDoc.habitMetadata
        )
        let data = try JSONEncoder().encode(env)
        let decoded = store.decodeSyncPayload(from: String(data: data, encoding: .utf8), decoder: JSONDecoder())
        #expect(decoded?.isHabitCard == true)
        #expect(decoded?.habitMetadata?.title == "PM Skincare")
        #expect(decoded?.habitMetadata?.note(on: today) == "Extra moisturizer tonight")
    }

    @Test("SearchIndexActor indexes Habit Cards and matches currentView in calendar/tasks")
    func searchIndexHabits() async {
        let index = SearchIndexActor()
        let meta = HabitMetadata(
            title: "PM Skincare",
            rotationMode: .cycle,
            cycleEntries: ["Azelaic Acid\nBarrier Cream", "Retinol 0.5%\nCeramide"],
            logs: [
                "2026-12-13": HabitDayLog(isCompleted: true, note: "Squalane oil worked well")
            ]
        )
        let doc = RoweDocument(
            id: "habit-test-1",
            spaceId: "space-1",
            title: meta.displayTitle,
            blocks: [],
            isHabitCard: true,
            habitMetadata: meta
        )

        await index.rebuildFullIndex(documents: [doc], folders: [], tags: [], connections: [], sharedDocuments: [])

        let res = await index.searchContextual(query: "squalane", context: .calendar, maxDepth: .everything, autoDeepen: true)
        #expect(res.hits.contains { hit in
            if case .habit(let id) = hit.kind { return id == "habit-test-1" && hit.depthTier == .currentView }
            return false
        })
    }

    @Test("ExportServiceActor exports Habit Cards to Markdown, Plain Text, and HTML")
    func exportHabitCards() async {
        let exporter = ExportServiceActor()
        let meta = HabitMetadata(
            title: "PM Skincare",
            rotationMode: .cycle,
            cycleEntries: ["Cleanser\nBHA", "Cleanser\nRetinol"],
            cycleAnchorDateKey: "2026-12-12",
            logs: ["2026-12-13": HabitDayLog(isCompleted: true, note: "Skin calm")]
        )
        let doc = RoweDocument(
            id: "habit-exp-1",
            spaceId: "space-1",
            title: meta.displayTitle,
            blocks: [],
            isHabitCard: true,
            habitMetadata: meta
        )
        let md = await exporter.exportMarkdown(document: doc)
        let txt = await exporter.exportPlainText(document: doc)
        let html = await exporter.exportHTML(document: doc)

        #expect(md.contains("## PM Skincare"))
        #expect(md.contains("Skin calm"))
        #expect(txt.contains("PM Skincare"))
        #expect(html.contains("<h2>PM Skincare</h2>"))
    }

    @Test("AppSettings backward-compatibly decodes useLiquidGlassHabitCards default false")
    func appSettingsBackwardCompat() throws {
        let legacyJSON = #"{"appearanceMode":"Dark","accentColor":"Sage Mist"}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.useLiquidGlassHabitCards == false)
    }
}
