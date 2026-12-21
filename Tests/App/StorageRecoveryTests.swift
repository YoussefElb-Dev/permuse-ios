import Foundation
import XCTest
@testable import Permuse

final class StorageRecoveryTests: XCTestCase {
    func testMissingLibraryReturnsEmptyLibrary() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }

        XCTAssertEqual(try disk.read(),Library())
    }

    func testMalformedLibraryThrowsTypedCorruption() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        try write(Data("{not-json".utf8),to:disk)

        XCTAssertThrowsError(try disk.read()) { error in
            guard let error = error as? ShelfDisk.CorruptLibrary,
                  case .decoding = error else {
                return XCTFail("Expected a typed decoding error, got \(error)")
            }
        }
    }

    func testUnsupportedVersionThrowsTypedCorruption() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        var library = Library()
        library.version = 2
        try write(JSONEncoder().encode(library),to:disk)

        XCTAssertThrowsError(try disk.read()) { error in
            guard let error = error as? ShelfDisk.CorruptLibrary,
                  case .unsupportedVersion(2) = error else {
                return XCTFail("Expected an unsupported-version error, got \(error)")
            }
        }
    }

    func testReadAccessErrorRemainsDistinctFromCorruption() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        try FileManager.default.createDirectory(at:disk.file,withIntermediateDirectories:true)

        XCTAssertThrowsError(try disk.read()) { error in
            XCTAssertFalse(error is ShelfDisk.CorruptLibrary)
        }
    }

    func testPreserveReadAccessErrorDoesNotCreateRecoveryCopy() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        try FileManager.default.createDirectory(at:disk.file,withIntermediateDirectories:true)

        XCTAssertThrowsError(try disk.preserveCorruptFile()) { error in
            XCTAssertFalse(error is ShelfDisk.CorruptLibrary)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath:disk.folder.appendingPathComponent("Recovery").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:disk.file.path))
    }

    func testPreserveCorruptFileCopiesBytesAndAppliesProtectionAndBackupExclusion() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        let original = Data("unreadable-library-bytes".utf8)
        try write(original,to:disk)

        let recoveryCopy = try disk.preserveCorruptFile()

        XCTAssertNotEqual(recoveryCopy, disk.file)
        XCTAssertEqual(try Data(contentsOf:recoveryCopy),original)
        XCTAssertEqual(try Data(contentsOf:disk.file),original)
        #if !targetEnvironment(simulator)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath:recoveryCopy.path)[.protectionKey] as? FileProtectionType,.complete)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath:recoveryCopy.deletingLastPathComponent().path)[.protectionKey] as? FileProtectionType,.complete)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath:disk.folder.path)[.protectionKey] as? FileProtectionType,.complete)
        #endif
        XCTAssertTrue(try recoveryCopy.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup ?? false)
        XCTAssertTrue(try recoveryCopy.deletingLastPathComponent().resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup ?? false)
        XCTAssertTrue(try disk.folder.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup ?? false)
        XCTAssertThrowsError(try JSONDecoder().decode(Library.self,from:Data(contentsOf:recoveryCopy)))
    }

    func testPreserveReadableLibraryIsRefused() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        try write(JSONEncoder().encode(Library()),to:disk)

        XCTAssertThrowsError(try disk.preserveCorruptFile()) { error in
            guard let error = error as? ShelfDisk.PreservationError,
                  case .libraryIsReadable = error else {
                return XCTFail("Expected preservation to be refused, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath:disk.folder.appendingPathComponent("Recovery").path))
    }

    func testUnsupportedVersionCanBePreservedWithoutChangingOriginal() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at:disk.folder) }
        var library = Library()
        library.version = 2
        let original = try JSONEncoder().encode(library)
        try write(original,to:disk)

        let recoveryCopy = try disk.preserveCorruptFile()

        XCTAssertEqual(try Data(contentsOf:recoveryCopy),original)
        XCTAssertEqual(try Data(contentsOf:disk.file),original)
        XCTAssertThrowsError(try disk.read()) { error in
            guard let error = error as? ShelfDisk.CorruptLibrary,
                  case .unsupportedVersion(2) = error else {
                return XCTFail("Expected the original to remain unsupported, got \(error)")
            }
        }
    }

    private func makeDisk() -> ShelfDisk {
        ShelfDisk(folder:FileManager.default.temporaryDirectory.appendingPathComponent("Permuse-Recovery-Test-\(UUID().uuidString)",isDirectory:true))
    }

    func testRepeatedPreservationKeepsEachVerifiedCopyAndOriginal() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at: disk.folder) }
        let original = Data("{incomplete-library".utf8)
        try write(original, to: disk)

        let first = try disk.preserveCorruptFile()
        let second = try disk.preserveCorruptFile()

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), original)
        XCTAssertEqual(try Data(contentsOf: second), original)
        XCTAssertEqual(try Data(contentsOf: disk.file), original)
    }

    func testMissingLibraryCannotBePreserved() throws {
        let disk = makeDisk()
        defer { try? FileManager.default.removeItem(at: disk.folder) }

        XCTAssertThrowsError(try disk.preserveCorruptFile()) { error in
            XCTAssertFalse(error is ShelfDisk.CorruptLibrary)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: disk.folder.path))
    }

    private func write(_ data: Data,to disk: ShelfDisk) throws {
        try FileManager.default.createDirectory(at:disk.folder,withIntermediateDirectories:true)
        try data.write(to:disk.file)
    }
}
