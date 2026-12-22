import Foundation
import Darwin
import CryptoKit

public enum OfflineLockStatus: String, Codable, Sendable {
    case pendingCloudRemoval, deviceOnly
}

enum OfflineLockError: LocalizedError {
    case ineligible, notDurable, changed, pending
    var errorDescription: String? {
        switch self {
        case .ineligible: "Only a standalone, unshared document with a known owner can be moved to this device."
        case .notDurable: "Could not verify the private device copy. No cloud removal was requested."
        case .changed: "The document, account, or sync state changed. Please try again."
        case .pending: "Wait for confirmed cloud removal before deleting the device copy."
        }
    }
}

struct OfflineDocumentRecord: Codable, Sendable {
    var owner: String
    var status: OfflineLockStatus
    var envelope: VaultKeyEnvelope
    var revision: UUID
    var digest: Data
    // Never encode the encrypted payload in the backed-up workspace.
    var staged: Data?
    private enum CodingKeys: String, CodingKey { case owner, status, envelope, revision, digest }

    mutating func reseal(_ doc: RoweDocument, key: Data) throws {
        var plain = doc
        plain.isLocked = false
        plain.encryptedPayload = nil
        let bytes = try JSONEncoder().encode(plain)
        guard let ciphertext = try AES.GCM.seal(bytes, using: SymmetricKey(data: key)).combined else {
            throw NoteCryptoError.encryptionFailed
        }
        revision = UUID()
        digest = Data(SHA256.hash(data: ciphertext))
        staged = ciphertext
    }

    func open(_ data: Data, id: String, key: Data) throws -> RoweDocument {
        guard Data(SHA256.hash(data: data)) == digest else { throw OfflineLockError.notDurable }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: key))
        var result = try JSONDecoder().decode(RoweDocument.self, from: plain)
        guard result.id == id else { throw OfflineLockError.notDurable }
        result.isLocked = true
        result.encryptedPayload = nil
        return result
    }
}

// UUID-named immutable ciphertext. A crash between file and manifest replacement
// can leave an orphan, never a manifest pointing at a partially written new file.
struct OfflineDocumentFiles: Sendable {
    let directory: URL
    private func path(_ revision: UUID) -> URL {
        directory.appendingPathComponent(revision.uuidString + ".rowevault", isDirectory: false)
    }
    private func checkDirectory() throws {
        let v = try directory.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isExcludedFromBackupKey])
        guard v.isSymbolicLink != true, v.isDirectory == true, v.isExcludedFromBackup == true else {
            throw OfflineLockError.notDurable
        }
    }
    func install(_ record: OfflineDocumentRecord) throws {
        guard let data = record.staged else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        let info = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw OfflineLockError.notDurable }
        var dir = directory
        var attrs = URLResourceValues()
        attrs.isExcludedFromBackup = true
        try dir.setResourceValues(attrs)
        try checkDirectory()
        let url = path(record.revision)
        if !fm.fileExists(atPath: url.path) {
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
        }
        _ = try read(record)
    }
    func read(_ record: OfflineDocumentRecord) throws -> Data {
        try checkDirectory()
        let url = path(record.revision)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw OfflineLockError.notDurable }
        let bytes = try Data(contentsOf: url)
        guard Data(SHA256.hash(data: bytes)) == record.digest else { throw OfflineLockError.notDurable }
        return bytes
    }
    func remove(_ revision: UUID) throws {
        try checkDirectory()
        let url = path(revision)
        let v = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard v.isRegularFile == true, v.isSymbolicLink != true else { throw OfflineLockError.notDurable }
        // unlink never recursively removes a directory, even if the entry changed.
        guard unlink(url.path) == 0 else { throw OfflineLockError.notDurable }
    }
}
