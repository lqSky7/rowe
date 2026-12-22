import AVFoundation
import Foundation

/// Serialize process-wide audio-session transitions across the main-actor recorder
/// and the playback actor. Neither may deactivate the other's session.
final class RoweAudioSessionOwners: @unchecked Sendable {
    enum Mode: Equatable { case playback, capture }
    private let lock = NSLock()
    private var owners: [UUID: Mode] = [:]
    private let configure: (Mode?) throws -> Void

    init(configure: @escaping (Mode?) throws -> Void) { self.configure = configure }

    private var mode: Mode? {
        owners.values.contains(.capture) ? .capture : (owners.isEmpty ? nil : .playback)
    }

    func acquire(_ owner: UUID, mode requested: Mode) throws {
        lock.lock(); defer { lock.unlock() }
        let previous = mode
        let previousOwner = owners.updateValue(requested, forKey: owner)
        guard mode != previous else { return }
        do { try configure(mode) }
        catch {
            owners[owner] = previousOwner
            // Category changes can succeed before activation fails. Restore the
            // pre-existing owner (or deactivate if this was the first owner).
            try? configure(previous)
            throw error
        }
    }

    func release(_ owner: UUID) {
        lock.lock(); defer { lock.unlock() }
        let previous = mode
        guard owners.removeValue(forKey: owner) != nil, mode != previous else { return }
        try? configure(mode)
    }

    #if os(iOS)
    static let shared = RoweAudioSessionOwners { mode in
        let session = AVAudioSession.sharedInstance()
        switch mode {
        case .capture: try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        case .playback: try session.setCategory(.playback, mode: .default)
        case nil:
            try session.setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        try session.setActive(true)
    }
    #endif
}

/// AVAudioPlayer is never handed between actors. Only the selected clip is retained:
/// small clips stay in memory, large clips are decoded in aligned chunks to one private temp file.
actor RoweVoiceTransport {
    struct State: Sendable { let elapsed: Double; let duration: Double; let playing: Bool }
    private var epoch: UInt64 = 0
    private var playRevision: UInt64 = 0
    private var seekRevision: UInt64 = 0
    private let audioOwner = UUID()
    private var player: AVAudioPlayer?
    private var temporary: URL?
    static let chunk = 256 * 1024 // multiple of 4 for RFC 4648 quartets

    /// Reading a completed capture is non-destructive. Only its owner removes it after insertion.
    nonisolated static func encodeCapture(at url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return data.base64EncodedString()
    }

    nonisolated static func decode(_ encoded: String, into url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: url)
        do {
            let bytes = encoded.utf8
            var i = bytes.startIndex
            guard !bytes.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            while i != bytes.endIndex {
                try Task.checkCancellation()
                let next = bytes.index(i, offsetBy: chunk, limitedBy: bytes.endIndex) ?? bytes.endIndex
                let input = Data(bytes[i..<next])
                guard (next == bytes.endIndex || !input.contains(61)),
                      let data = Data(base64Encoded: input), !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                try file.write(contentsOf: data)
                i = next
            }
            try file.close()
        } catch {
            try? file.close(); try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func prepare(_ encoded: String, epoch newEpoch: UInt64) throws -> State {
        try Task.checkCancellation()
        guard newEpoch > epoch else { throw CancellationError() }
        clear(); epoch = newEpoch; playRevision = 0; seekRevision = 0
        do {
            let p: AVAudioPlayer
            if encoded.utf8.count <= Self.chunk {
                guard let data = Data(base64Encoded: encoded), !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                p = try AVAudioPlayer(data: data)
            } else {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-play-\(UUID().uuidString).m4a")
                temporary = url
                try Self.decode(encoded, into: url)
                p = try AVAudioPlayer(contentsOf: url)
            }
            try Task.checkCancellation()
            guard p.duration.isFinite, p.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            // On iOS prepareToPlay may activate audio hardware before there is an owner.
            // play() primes it below, on this same worker, after obtaining the session.
            #if !os(iOS)
            guard p.prepareToPlay() else { throw CocoaError(.fileReadCorruptFile) }
            #endif
            try Task.checkCancellation()
            player = p
            return State(elapsed: 0, duration: p.duration, playing: false)
        } catch { clear(); throw error }
    }

    func setPlaying(_ play: Bool, epoch id: UInt64, revision: UInt64) -> State? {
        guard !Task.isCancelled, id == epoch, revision >= playRevision, let player else { return nil }
        playRevision = revision
        if play {
            #if os(iOS)
            do { try RoweAudioSessionOwners.shared.acquire(audioOwner, mode: .playback) }
            catch { return nil }
            #endif
            guard !Task.isCancelled, player.play() else { releaseAudioSession(); return nil }
        } else {
            player.pause()
            releaseAudioSession()
        }
        return state(epoch: id)
    }

    func seek(_ fraction: Double, epoch id: UInt64, revision: UInt64) -> State? {
        guard !Task.isCancelled, id == epoch, revision >= seekRevision, let player, fraction.isFinite else { return nil }
        seekRevision = revision
        player.currentTime = min(1, max(0, fraction)) * player.duration
        return state(epoch: id)
    }
    func state(epoch id: UInt64) -> State? {
        guard id == epoch, let player else { return nil }
        let playing = player.isPlaying
        if !playing { releaseAudioSession() } // natural end or interruption
        return State(elapsed: player.currentTime, duration: player.duration, playing: playing)
    }
    func stop(through cutoff: UInt64) {
        guard epoch <= cutoff else { return }
        clear(); epoch = cutoff
    }
    private func releaseAudioSession() {
        #if os(iOS)
        RoweAudioSessionOwners.shared.release(audioOwner)
        #endif
    }
    private func clear() {
        player?.stop(); player = nil
        releaseAudioSession()
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
    }
}

/// A late encoder cannot insert into a different presentation or remove its source.
@MainActor
struct RoweCaptureLease {
    private(set) var generation: UInt64 = 0
    private(set) var attached = false
    mutating func enter() { generation &+= 1; attached = true }
    mutating func leave() { generation &+= 1; attached = false }
    func accept(_ token: UInt64, original: URL, insert: () -> Bool) -> Bool {
        guard attached, token == generation, insert() else { return false }
        try? FileManager.default.removeItem(at: original)
        return true
    }
}
