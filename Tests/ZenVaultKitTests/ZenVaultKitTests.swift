import XCTest
@testable import ZenVaultKit

final class ZenVaultKitTests: XCTestCase {
    /// Encodes a backup exactly how the app does (ISO-8601 dates, base64 Data) and confirms the CLI
    /// reader parses it. This is the format-compatibility guard; a real app-exported golden vector
    /// gets added alongside the decryption core.
    func testParsesAppStyleBackup() throws {
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let backup = ZenBackup(
            formatVersion: 1,
            exportedAt: when,
            vaultFingerprint: "fp-abc",
            keyEnvelopeSalt: Data([1, 2, 3, 4]),
            keyEnvelopeWrappedDEK: Data([5, 6, 7, 8]),
            keyEnvelopeKDFData: Data([3]),
            folders: [],
            items: [
                .init(id: UUID(), typeRaw: "webLogin", createdAt: when, updatedAt: when,
                      sealedPayload: Data([9, 9, 9]), folderId: nil, isFavorite: false,
                      isArchived: false, lastOpenedAt: nil, isPinned: false, listMetadataSealed: Data()),
                .init(id: UUID(), typeRaw: "secureNote", createdAt: when, updatedAt: when,
                      sealedPayload: Data([1]), folderId: nil, isFavorite: false,
                      isArchived: false, lastOpenedAt: nil, isPinned: false, listMetadataSealed: Data())
            ],
            attachments: []
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)

        let parsed = try ZenBackupReader.load(data)
        XCTAssertEqual(parsed.formatVersion, 1)
        XCTAssertEqual(parsed.items.count, 2)
        XCTAssertTrue(parsed.isPasswordRestorable)
        let summary = parsed.summary()
        XCTAssertTrue(summary.contains("Items          : 2"), summary)
        XCTAssertTrue(summary.contains("webLogin: 1"), summary)
        XCTAssertTrue(summary.contains("secureNote: 1"), summary)
    }

    func testRejectsUnsupportedVersion() throws {
        let backup = ZenBackup(
            formatVersion: 99, exportedAt: Date(timeIntervalSince1970: 1), vaultFingerprint: nil,
            keyEnvelopeSalt: nil, keyEnvelopeWrappedDEK: nil, keyEnvelopeKDFData: nil,
            folders: [], items: [], attachments: []
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)
        XCTAssertThrowsError(try ZenBackupReader.load(data)) { error in
            guard case ZenBackupError.unsupportedVersion(99) = error else {
                return XCTFail("expected unsupportedVersion, got \(error)")
            }
        }
    }

    func testDeviceBoundBackupReportsNotRestorable() throws {
        let backup = ZenBackup(
            formatVersion: 1, exportedAt: Date(timeIntervalSince1970: 1), vaultFingerprint: "fp",
            keyEnvelopeSalt: nil, keyEnvelopeWrappedDEK: nil, keyEnvelopeKDFData: nil,
            folders: [], items: [], attachments: []
        )
        XCTAssertFalse(backup.isPasswordRestorable)
        XCTAssertTrue(backup.summary().contains("device-bound only"))
    }
}
