import CryptoKit
import Foundation

/// Stable identity and real workspace progress, independent of the artwork or platform.
public struct RoweAchievementProgress: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let category: String
    public let current: Int
    public let target: Int
    public let unlockedAt: Date?
    public var isUnlocked: Bool { unlockedAt != nil }
}

/// Private sync format. The server receives only a type, opaque digest and timestamp;
/// no document titles, text, tags, account details, keys or vault contents.
public struct RoweAchievementLedger: Codable, Equatable, Sendable {
    public private(set) var evidence: [String: [String: Int64]] = [:]
    public struct WearChoice: Codable, Equatable, Sendable {
        public let badgeId: String?
        public let changedAt: Int64
    }
    public private(set) var wear: WearChoice?
    public var wornAchievementID: String? {
        guard let id = wear?.badgeId, isUnlocked(id) else { return nil }
        return id
    }
    @discardableResult
    public mutating func setWorn(_ id: String?, now: Date = Date()) -> Bool {
        guard id.map(isUnlocked) ?? true,
              wornAchievementID != id else { return false }
        let ms = max((wear?.changedAt ?? 0) + 1, Int64(now.timeIntervalSince1970 * 1_000))
        wear = WearChoice(badgeId: id, changedAt: ms)
        return true
    }
    public init() {}
    static let limit = 50 // Same first-K set and ordering as RoweServer.
    static let metrics = ["notes", "tasks", "pins", "habits", "classes"]

    private struct Definition: Sendable {
        let metric: String
        let category: String
        let noun: String
        let verb: String
        let names: [String]
    }
    private static let catalog = [
        Definition(metric: "notes", category: "Writing", noun: "notes", verb: "Create", names: ["First Draft", "Page Turner", "Library Keeper", "Prolific Pen"]),
        Definition(metric: "tasks", category: "Tasks", noun: "tasks", verb: "Complete", names: ["Checkmate", "Getting Things Done", "Finish Line", "Victory Lap"]),
        Definition(metric: "pins", category: "Pinboard", noun: "pins", verb: "Save", names: ["First Find", "Collector", "Curator", "Archivist"]),
        Definition(metric: "habits", category: "Habits", noun: "habit check-ins", verb: "Log", names: ["Day One", "Steady Steps", "Habit Hero", "In Orbit"]),
        Definition(metric: "classes", category: "Classes", noun: "classes", verb: "Create", names: ["Class of One", "Study Buddy", "Campus Guide", "Dean’s List"])
    ]
    private static let targets = [1, 5, 15, 30]
    private static let requirements: [String: (metric: String, count: Int)] =
        Dictionary(uniqueKeysWithValues: catalog.flatMap { def in
            zip(targets, def.names).map { target, _ in
                ("\(def.metric).\(target)", (metric: def.metric, count: target))
            }
        })

    /// Toolbar labels query this on ordinary document updates. Eligibility depends on
    /// the number of distinct evidence items, not on sorting their earned dates.
    private func isUnlocked(_ id: String) -> Bool {
        guard let requirement = Self.requirements[id] else { return false }
        return (evidence[requirement.metric]?.count ?? 0) >= requirement.count
    }

    public var achievements: [RoweAchievementProgress] {
        Self.catalog.flatMap { def in
            let dates = (evidence[def.metric] ?? [:]).values.sorted()
            return zip(Self.targets, def.names).map { target, name in
                let singular = ["notes":"note", "tasks":"task", "pins":"pin", "habits":"habit check-in", "classes":"class"][def.metric] ?? def.noun
                return RoweAchievementProgress(
                    id: "\(def.metric).\(target)", title: name,
                    detail: "\(def.verb) \(target) \(target == 1 ? singular : def.noun).",
                    category: def.category, current: min(dates.count, target), target: target,
                    unlockedAt: dates.count >= target ? Date(timeIntervalSince1970: Double(dates[target - 1]) / 1_000) : nil
                )
            }
        }
    }

    /// Strict order + minimum timestamp makes union independent of device and retry order.
    private mutating func insert(metric: String, key: String, ms: Int64) {
        guard ms > 0 else { return }
        var bucket = evidence[metric] ?? [:]
        if let old = bucket[key], old <= ms { return }
        bucket[key] = ms
        if bucket.count > Self.limit,
           let last = bucket.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) {
            bucket[last.key] = nil
        }
        evidence[metric] = bucket
    }

    public mutating func merge(_ other: Self) {
        if let candidate = other.wear {
            let current = wear
            if current == nil || (candidate.changedAt, candidate.badgeId ?? "~") > (current!.changedAt, current!.badgeId ?? "~") {
                wear = candidate
            }
        }
        for metric in Self.metrics {
            guard let samples = other.evidence[metric] else { continue }
            for (key, ms) in samples { insert(metric: metric, key: key, ms: ms) }
        }
    }

    mutating func record(_ metric: String, identity: String, at date: Date, now: Date) {
        guard !identity.isEmpty else { return }
        // Importers can supply distantPast/future dates; never persist an invalid wire timestamp.
        let ms = max(1, min(date.timeIntervalSince1970, now.timeIntervalSince1970) * 1_000)
        let digest = SHA256.hash(data: Data((metric + ":" + identity).utf8))
        let hexChars: [UInt8] = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(64)
        for byte in digest {
            out.append(hexChars[Int(byte >> 4)])
            out.append(hexChars[Int(byte & 0x0f)])
        }
        let key = String(decoding: out, as: UTF8.self)
        insert(metric: metric, key: key, ms: Int64(ms))
    }

    /// Records only actual milestone evidence; trash, locked work, system documents and tombstones
    /// never produce new evidence. Existing awards survive deleting or undoing their source.
    public mutating func observe(_ doc: RoweDocument, now: Date = Date()) {
        guard !doc.isTrashed, !doc.isLocked, !doc.isHiddenPreferencesDocument else { return }
        if doc.isHabitCard {
            for (day, log) in doc.habitMetadata?.logs ?? [:] where log.isCompleted {
                record("habits", identity: doc.id + ":" + day, at: log.completedAt ?? log.updatedAt, now: now)
            }
        } else if let metric = Self.primaryMetric(for: doc) {
            record(metric, identity: doc.id, at: doc.createdAt, now: now)
        }
        func visit(_ blocks: [Block], ledger: inout Self) {
            for block in blocks where block.deletedAt == nil {
                if block.isTask, let task = block.task, task.state == .completed {
                    // Task block IDs persist when dragged into a different day/document.
                    ledger.record("tasks", identity: block.id, at: task.checkedDate ?? block.updatedAt, now: now)
                }
                if !block.subblocks.isEmpty { visit(block.subblocks, ledger: &ledger) }
            }
        }
        visit(doc.blocks, ledger: &self)
    }

    static func primaryMetric(for doc: RoweDocument) -> String? {
        guard !doc.isTrashed, !doc.isLocked, !doc.isHiddenPreferencesDocument, !doc.isHabitCard else { return nil }
        if doc.isPinboardItem { return "pins" }
        if doc.isClassDocument { return "classes" }
        guard !doc.isHiddenTaskDocument else { return nil }
        if !doc.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "notes" }
        return doc.blocks.contains(where: {
            $0.deletedAt == nil && ($0.kind != .text || !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }) ? "notes" : nil
    }

    static func collected(from documents: [RoweDocument]) -> Self {
        var ledger = Self()
        let now = Date()
        for document in documents { ledger.observe(document, now: now) }
        return ledger
    }
}
