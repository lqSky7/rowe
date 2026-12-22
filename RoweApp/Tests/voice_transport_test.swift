import Foundation

/// Command-line macOS check. Uses synthetic PCM; does not play sound or request a microphone.
/// swiftc -O -parse-as-library RoweApp/RoweShared/Media/RoweVoiceTransport.swift RoweApp/Tests/voice_transport_test.swift -o /tmp/rowe-voice-test
@main
enum VoiceTransportTest {
    static func fixture(_ frames: Int) -> Data {
        var bytes = Data()
        func tag(_ text: String) { bytes.append(contentsOf: text.utf8) }
        func u16(_ n: Int) { bytes.append(UInt8(n & 255)); bytes.append(UInt8((n >> 8) & 255)) }
        func u32(_ n: Int) { u16(n & 65535); u16(n >> 16) }
        tag("RIFF"); u32(36 + frames * 2); tag("WAVEfmt "); u32(16)
        u16(1); u16(1); u32(24000); u32(48000); u16(2); u16(16)
        tag("data"); u32(frames * 2)
        for i in 0..<frames { u16(i & 32767) }
        return bytes
    }
    @MainActor static func main() async throws {
        let f = FileManager.default, folder = f.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try f.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? f.removeItem(at: folder) }
        let temp = folder.appendingPathComponent("decode")
        let wav = fixture(150_000), encoded = wav.base64EncodedString()
        try RoweVoiceTransport.decode(encoded, into: temp)
        let output = try Data(contentsOf: temp)
        precondition(output == wav)
        let saved = try RoweVoiceTransport.encodeCapture(at: temp)
        precondition(saved == encoded && f.fileExists(atPath: temp.path))
        try f.removeItem(at: temp)
        do { _ = try RoweVoiceTransport.encodeCapture(at: temp); preconditionFailure("accepted a missing recording") } catch {}

        do { try RoweVoiceTransport.decode(encoded + "!", into: temp); preconditionFailure("accepted invalid base64") }
        catch { precondition(!f.fileExists(atPath: temp.path)) }
        try wav.write(to: temp)
        var lease = RoweCaptureLease(); lease.enter()
        let originalGeneration = lease.generation
        await Task.yield()
        precondition(!lease.accept(originalGeneration, original: temp) { false })
        precondition(f.fileExists(atPath: temp.path))
        lease.leave(); lease.enter()
        var touched = false
        precondition(!lease.accept(originalGeneration, original: temp) { touched = true; return true })
        precondition(!touched && f.fileExists(atPath: temp.path))
        precondition(lease.accept(lease.generation, original: temp) { true })
        precondition(!f.fileExists(atPath: temp.path))
        // No real device audio: verify that competing playback/capture owners
        // never deactivate each other, and failed startup restores the prior mode.
        var transitions: [RoweAudioSessionOwners.Mode?] = []
        var failCapture = false
        let sessions = RoweAudioSessionOwners { mode in
            transitions.append(mode)
            if mode == .capture && failCapture { throw CocoaError(.fileWriteUnknown) }
        }
        let playerID = UUID(), recorderID = UUID()
        try sessions.acquire(playerID, mode: .playback)
        try sessions.acquire(recorderID, mode: .capture)
        sessions.release(playerID)
        sessions.release(playerID)
        precondition(transitions == [.playback, .capture])
        sessions.release(recorderID)
        precondition(transitions == [.playback, .capture, nil])
        try sessions.acquire(recorderID, mode: .capture)
        try sessions.acquire(playerID, mode: .playback)
        sessions.release(recorderID)
        sessions.release(playerID)
        precondition(Array(transitions.suffix(3)) == [.capture, .playback, nil])
        try sessions.acquire(playerID, mode: .playback)
        failCapture = true
        do { try sessions.acquire(recorderID, mode: .capture); preconditionFailure("partial acquisition") }
        catch { }
        sessions.release(recorderID)
        sessions.release(playerID)
        precondition(Array(transitions.suffix(4)) == [.playback, .capture, .playback, nil])
        let transport = RoweVoiceTransport()
        let start = ProcessInfo.processInfo.systemUptime
        let ready = try await transport.prepare(encoded, epoch: 2)
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        precondition(abs(ready.duration - 6.25) < 0.01 && !ready.playing)
        let middle = await transport.seek(0.5, epoch: 2, revision: 2)
        precondition(abs((middle?.elapsed ?? 0) - 3.125) < 0.02)
        let stale = await transport.seek(0, epoch: 2, revision: 1); precondition(stale == nil)
        await transport.stop(through: 1)
        let stillCurrent = await transport.state(epoch: 2); precondition(stillCurrent != nil)
        do { _ = try await transport.prepare(encoded, epoch: 1); preconditionFailure("prepared stale audio") }
        catch is CancellationError {}
        await transport.stop(through: 2)
        let cleared = await transport.state(epoch: 2); precondition(cleared == nil)
        let small = try await transport.prepare(fixture(2400).base64EncodedString(), epoch: 3)
        precondition(abs(small.duration - 0.1) < 0.01 && !small.playing)
        await transport.stop(through: 3)
        print("Voice transport passed: \(wav.count) bytes, file-backed prepare \(ms) ms; exact round trip, stale rejection, seek, cleanup and in-memory preparation.")
    }
}
