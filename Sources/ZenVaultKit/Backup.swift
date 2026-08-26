import Foundation

/// The exported Zen encrypted backup, mirroring the app's `VaultEncryptedExportDocument` byte for
/// byte so the CLI reads exactly what the app writes. Everything sensitive is a sealed `Data` blob;
/// nothing here is plaintext. The key envelope (salt + wrapped DEK + KDF params) is what lets the
/// backup be opened with its master password on any machine.
public struct ZenBackup: Codable, Sendable {
    public var formatVersion: Int
    public var exportedAt: Date
    public var vaultFingerprint: String?
    public var keyEnvelopeSalt: Data?
    public var keyEnvelopeWrappedDEK: Data?
    public var keyEnvelopeKDFData: Data?
    public var folders: [FolderRow]
    public var items: [ItemRow]
    public var attachments: [AttachmentRow]

    public struct FolderRow: Codable, Sendable {
        public var id: UUID
        public var nameSealed: Data
        public var sortOrder: Int
        public var createdAt: Date
        public var accentHex: String?
    }

    public struct ItemRow: Codable, Sendable {
        public var id: UUID
        public var typeRaw: String
        public var createdAt: Date
        public var updatedAt: Date
        public var sealedPayload: Data
        public var folderId: UUID?
        public var isFavorite: Bool
        public var isArchived: Bool
        public var lastOpenedAt: Date?
        public var isPinned: Bool
        public var listMetadataSealed: Data
    }

    public struct AttachmentRow: Codable, Sendable {
        public var id: UUID
        public var itemId: UUID
        public var createdAt: Date
        public var sortOrder: Int
        public var fileNameSealed: Data
        public var sealedImageData: Data
    }
}

public enum ZenBackupError: Error, CustomStringConvertible {
    case unreadableFile(String)
    case malformed(String)
    case unsupportedVersion(Int)

    public var description: String {
        switch self {
        case .unreadableFile(let why): return "Could not read the backup file: \(why)"
        case .malformed(let why): return "This does not look like a Zen encrypted backup: \(why)"
        case .unsupportedVersion(let v): return "This backup format (version \(v)) isn't supported by this CLI yet."
        }
    }
}

public enum ZenBackupReader {
    /// Matches the app's `makeBackupJSONDecoder`: base64 `Data` (JSONDecoder default) and ISO-8601
    /// dates with or without fractional seconds.
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = withFractional.date(from: string) { return date }
            if let date = plain.date(from: string) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(string)")
        }
        return decoder
    }

    public static func load(contentsOf url: URL) throws -> ZenBackup {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw ZenBackupError.unreadableFile(error.localizedDescription) }
        return try load(data)
    }

    public static func load(_ data: Data) throws -> ZenBackup {
        let backup: ZenBackup
        do {
            backup = try decoder().decode(ZenBackup.self, from: data)
        } catch {
            throw ZenBackupError.malformed(String(describing: error))
        }
        guard backup.formatVersion == 1 else { throw ZenBackupError.unsupportedVersion(backup.formatVersion) }
        return backup
    }
}

public extension ZenBackup {
    /// True when the backup carries a key envelope, so it can be opened with its master password
    /// (as opposed to only on the exact device that made it).
    var isPasswordRestorable: Bool {
        keyEnvelopeSalt != nil && keyEnvelopeWrappedDEK != nil && keyEnvelopeKDFData != nil
    }

    /// A non-sensitive summary for `zen inspect`: counts and item-type breakdown, no decryption.
    func summary() -> String {
        var typeCounts: [String: Int] = [:]
        for item in items { typeCounts[item.typeRaw, default: 0] += 1 }
        let types = typeCounts.sorted { $0.key < $1.key }
            .map { "    \($0.key): \($0.value)" }
            .joined(separator: "\n")
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return """
        Zen Passwords encrypted backup
          Format version : \(formatVersion)
          Exported       : \(df.string(from: exportedAt))
          Password-restorable: \(isPasswordRestorable ? "yes" : "no (device-bound only)")
          Folders        : \(folders.count)
          Items          : \(items.count)
          Attachments    : \(attachments.count)
          Item types:
        \(types.isEmpty ? "    (none)" : types)
        """
    }
}
