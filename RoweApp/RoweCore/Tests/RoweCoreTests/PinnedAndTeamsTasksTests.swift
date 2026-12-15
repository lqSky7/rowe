import Foundation
import Testing
@testable import RoweCore

@Suite("Pinned Tasks & Microsoft Teams Persistent Assignment Tasks")
struct PinnedAndTeamsTasksTests {

    @Test("Auto-pin activates strictly under 3 days before deadline (2d, 1d, today, overdue) and respects manual pin/unpin")
    func autoPinThresholdAndManualOverride() {
        let cal = Calendar.current
        let baseDay = cal.startOfDay(for: Date())
        let deadlineIn5Days = cal.date(byAdding: .day, value: 5, to: baseDay)!
        let deadlineIn3Days = cal.date(byAdding: .day, value: 3, to: baseDay)!
        let deadlineIn2Days = cal.date(byAdding: .day, value: 2, to: baseDay)!
        let deadlineToday = baseDay
        let deadlineYesterday = cal.date(byAdding: .day, value: -1, to: baseDay)!

        let farTask = TaskMetadata(deadlineDate: deadlineIn5Days, autoPinWithinDays: 3, source: .teams)
        #expect(farTask.isEffectivelyPinned(on: baseDay) == false)

        let boundary3Days = TaskMetadata(deadlineDate: deadlineIn3Days, autoPinWithinDays: 3, source: .teams)
        #expect(boundary3Days.isEffectivelyPinned(on: baseDay) == false)

        let urgent2Days = TaskMetadata(deadlineDate: deadlineIn2Days, autoPinWithinDays: 3, source: .teams)
        #expect(urgent2Days.isEffectivelyPinned(on: baseDay) == true)

        let dueToday = TaskMetadata(deadlineDate: deadlineToday, autoPinWithinDays: 3, source: .teams)
        #expect(dueToday.isEffectivelyPinned(on: baseDay) == true)

        let overdue = TaskMetadata(deadlineDate: deadlineYesterday, autoPinWithinDays: 3, source: .teams)
        #expect(overdue.isEffectivelyPinned(on: baseDay) == true)

        let manualPinFar = TaskMetadata(deadlineDate: deadlineIn5Days, isPinned: true)
        #expect(manualPinFar.isEffectivelyPinned(on: baseDay) == true)
        #expect(manualPinFar.isTeamsTask == false)
    }

    @Test("Persistent daily repeating task preserves fixed deadline & Teams metadata and stops spawning after endDate")
    @MainActor
    func persistentRepeatStopsAfterDeadlineEndDate() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let exactDeadline = cal.date(bySettingHour: 23, minute: 59, second: 0, of: tomorrow)!

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-teams-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = WorkspaceStore(directoryURL: tempDir)
        let created = store.addInboxTask(
            title: "Lab -2 HTML Functions updation",
            scheduleDate: today,
            deadlineDate: exactDeadline,
            repeatRule: RepeatRule(frequency: .daily, startDate: today, endDate: tomorrow),
            notes: "Teams · Web Programming Lab · Due at 23:59 · 10 points",
            isPinned: false,
            autoPinWithinDays: 3,
            source: .teams,
            externalId: "teams:lab-2-html",
            externalURL: "https://teams.cloud.microsoft/",
            courseName: "Web Programming Lab L29+L30+L39+L40"
        )

        // Complete today's occurrence -> spawns tomorrow's occurrence with IDENTICAL deadline & Teams metadata
        store.setTaskState(docId: created.documentId, blockId: created.block.id, state: .completed)
        let tomorrowDocId = WorkspaceStore.taskDayDocumentId(for: tomorrow)
        let tomorrowTasks = store.allTasks().filter { $0.documentId == tomorrowDocId && $0.block.task?.state == .pending }
        #expect(tomorrowTasks.count == 1)

        let nextTask = tomorrowTasks[0]
        #expect(nextTask.block.task?.deadlineDate == exactDeadline)
        #expect(nextTask.block.task?.source == .teams)
        #expect(nextTask.block.task?.externalId == "teams:lab-2-html")
        #expect(nextTask.block.task?.courseName == "Web Programming Lab L29+L30+L39+L40")
        #expect(nextTask.block.task?.autoPinWithinDays == 3)
        #expect(nextTask.block.task?.repeatRule?.endDate == tomorrow)

        // Complete tomorrow's occurrence (which IS the final deadline day) -> MUST NOT spawn day+2!
        store.setTaskState(docId: nextTask.documentId, blockId: nextTask.block.id, state: .completed)
        let dayAfterTomorrow = cal.date(byAdding: .day, value: 2, to: today)!
        let dayAfterDocId = WorkspaceStore.taskDayDocumentId(for: dayAfterTomorrow)
        let spawnedPastDeadline = store.allTasks().filter { $0.documentId == dayAfterDocId && $0.block.task?.externalId == "teams:lab-2-html" }
        #expect(spawnedPastDeadline.isEmpty)
    }

    @Test("Explicitly unpinning an auto-pinned task clears autoPinWithinDays so unpin sticks")
    @MainActor
    func manualUnpinClearsAutoPin() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-teams-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = WorkspaceStore(directoryURL: tempDir)

        let item = store.addInboxTask(
            title: "Urgent Teams Lab",
            scheduleDate: today,
            deadlineDate: tomorrow,
            autoPinWithinDays: 3,
            source: .teams
        )
        #expect(store.allTasks().first(where: { $0.id == item.id })?.block.task?.isEffectivelyPinned(on: today) == true)

        store.setTaskPinned(docId: item.documentId, blockId: item.block.id, isPinned: false)
        let updated = store.allTasks().first(where: { $0.id == item.id })?.block.task
        #expect(updated?.isPinned == false)
        #expect(updated?.autoPinWithinDays == nil)
        #expect(updated?.isEffectivelyPinned(on: today) == false)
    }

    @Test("SearchIndexActor and ExportServiceActor cover pinned, Teams, and deadline task metadata")
    func searchAndExportParity() async {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let docId = WorkspaceStore.taskDayDocumentId(for: today)

        let block = Block(
            documentId: docId,
            content: "Lab 1- HTML – Webpage Development",
            listStyle: .todo,
            task: TaskMetadata(
                state: .pending,
                scheduleDate: today,
                deadlineDate: tomorrow,
                repeatRule: RepeatRule(frequency: .daily, startDate: today, endDate: tomorrow),
                isInbox: true,
                autoPinWithinDays: 3,
                source: .teams,
                externalId: "teams:lab-1",
                courseName: "Web Programming Lab L29+L30"
            )
        )
        let doc = RoweDocument(
            id: docId,
            spaceId: "default-space",
            title: "Tasks · Today",
            blocks: [block],
            taskDayDateKey: WorkspaceStore.taskDayDateKey(for: today)
        )

        let search = SearchIndexActor()
        await search.rebuildFullIndex(documents: [doc], folders: [], tags: [], connections: [], sharedDocuments: [])

        let teamsRes = await search.searchContextual(query: "teams programming", context: .tasks, maxDepth: .currentView, autoDeepen: false)
        #expect(teamsRes.hits.count == 1)
        #expect(teamsRes.hits[0].subtitle.contains("Pinned"))
        #expect(teamsRes.hits[0].subtitle.contains("Teams"))

        let exporter = ExportServiceActor()
        let md = await exporter.exportMarkdown(document: doc)
        let txt = await exporter.exportPlainText(document: doc)
        let html = await exporter.exportHTML(document: doc)
        #expect(md.contains("Pinned"))
        #expect(md.contains("Teams"))
        #expect(txt.contains("Pinned"))
        #expect(txt.contains("Teams"))
        #expect(html.contains("Pinned"))
        #expect(html.contains("Teams"))
    }
}
