import Foundation

/// Persistent, release-safe diagnostic logger for debugging iOS <-> macOS sync conflicts.
/// Zero overhead when disabled; appends structured single-line entries to a rolling log file
/// in Application Support when enabled in Developer Options / Diagnostics.
public final class SyncDiagnosticLogger: @unchecked Sendable {
    public static let shared = SyncDiagnosticLogger()

    private static let enabledDefaultsKey = "rowe.dev.syncDiagnosticsEnabled.v1"
    private static let maxMemoryLines = 1500
    private static let maxFileBytes: Int64 = 1_500_000

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.rowe.sync-diagnostic-logger", qos: .utility)
    private var _isEnabled: Bool
    private var didLoadHistory = false
    private var memoryLines: [String] = []
    private let fileURL: URL

    private static let isoStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    public static var platformTag: String {
        #if os(iOS)
        return "iOS"
        #elseif os(macOS)
        return "macOS"
        #else
        return "Other"
        #endif
    }

    public static var appVersionSummary: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    private convenience init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Rowe", isDirectory: true)
        self.init(fileURL: dir.appendingPathComponent("rowe-sync-diagnostics.log"),
                  enabled: UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey))
    }

    init(fileURL: URL, enabled: Bool) {
        self.fileURL = fileURL
        self._isEnabled = enabled
    }

    // Call under lock on the first actual read or append, not when disabled logging
    // encounters its first message at launch. Historical entries remain exportable.
    private func loadHistoryIfNeededLocked() {
        guard !didLoadHistory else { return }
        didLoadHistory = true
        if let existing = try? String(contentsOf: fileURL, encoding: .utf8), !existing.isEmpty {
            let lines = existing.split(whereSeparator: \.isNewline).map(String.init)
            self.memoryLines = Array(lines.suffix(Self.maxMemoryLines))
        }
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isEnabled
    }

    public func setEnabled(_ enabled: Bool) {
        lock.lock()
        let changed = (_isEnabled != enabled)
        _isEnabled = enabled
        lock.unlock()
        UserDefaults.standard.set(enabled, forKey: Self.enabledDefaultsKey)
        if changed {
            if enabled {
                log("DIAG", "Sync diagnostics logging ENABLED on \(Self.platformTag) \(Self.appVersionSummary)")
            } else {
                appendRawLine(formatLine(category: "DIAG", message: "Sync diagnostics logging DISABLED"))
            }
        }
    }

    public static func isoMs(_ date: Date?) -> String {
        guard let date else { return "nil" }
        return date.formatted(isoStyle)
    }

    public func log(_ category: String, _ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let line = formatLine(category: category, message: message())
        appendRawLine(line)
    }

    private func formatLine(category: String, message: String) -> String {
        let ts = Date().formatted(Self.isoStyle)
        let cleanMsg = message.replacingOccurrences(of: "\n", with: " ")
        return "[\(ts)] [\(Self.platformTag) \(Self.appVersionSummary)] [\(category)] \(cleanMsg)"
    }

    private func appendRawLine(_ line: String) {
        lock.lock()
        loadHistoryIfNeededLocked()
        memoryLines.append(line)
        if memoryLines.count > Self.maxMemoryLines {
            memoryLines.removeFirst(memoryLines.count - Self.maxMemoryLines)
        }
        lock.unlock()

        let url = self.fileURL
        ioQueue.async {
            Self.appendLineToDisk(line, url: url)
        }
    }

    private static func appendLineToDisk(_ line: String, url: URL) {
        let data = Data((line + "\n").utf8)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
            return
        }
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64,
           size > maxFileBytes,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            let trimmed = content.split(whereSeparator: \.isNewline).suffix(800).joined(separator: "\n") + "\n"
            try? Data(trimmed.utf8).write(to: url, options: .atomic)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    public func recentLines(limit: Int = 200) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        loadHistoryIfNeededLocked()
        return Array(memoryLines.suffix(max(1, limit)))
    }

    public func entryCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        loadHistoryIfNeededLocked()
        return memoryLines.count
    }

    public func totalLogByteCount() -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        return (attrs?[.size] as? Int64) ?? 0
    }

    public func logFileURL() -> URL {
        fileURL
    }

    public func clear() {
        lock.lock()
        didLoadHistory = true
        memoryLines.removeAll()
        lock.unlock()
        let url = self.fileURL
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func buildExportString(header: String) -> String {
        // Flush any queued writes before reading disk log
        ioQueue.sync {}
        let diskBody = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        let body: String
        if !diskBody.isEmpty {
            body = diskBody
        } else {
            lock.lock()
            body = memoryLines.joined(separator: "\n")
            lock.unlock()
        }
        return """
        ============================================================
        ROWE SYNC DIAGNOSTICS REPORT
        ============================================================
        \(header)
        ============================================================

        \(body.isEmpty ? "(No sync log entries recorded yet. Enable logging and reproduce a sync.)" : body)
        """
    }

    public func writeExportFile(header: String) -> URL? {
        let report = buildExportString(header: header)
        let stamp = Date().formatted(Self.isoStyle)
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "-")
        let filename = "rowe-sync-\(Self.platformTag.lowercased())-\(stamp).txt"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try Data(report.utf8).write(to: outURL, options: .atomic)
            return outURL
        } catch {
            return nil
        }
    }
}
