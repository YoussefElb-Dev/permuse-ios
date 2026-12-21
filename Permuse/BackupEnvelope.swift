import CommonCrypto
import CryptoKit
import Foundation
import Security

enum BackupFailure: Error {
    case unavailable, invalidArchive, tooLarge, invalidPassphrase, staleReview
}

/// v1 = magic | 16-byte salt | CryptoKit combined box (nonce, ciphertext, tag).
/// Suite and work factor are fixed by the version, never supplied by an input file.
enum BackupEnvelope {
    private static let magic = Data("PMBACK01".utf8)
    static let maxPayload = 32 * 1024 * 1024
    static let maxFile = maxPayload + 52

    private static func key(_ passphrase: String, salt: Data) throws -> SymmetricKey {
        guard (1...1024).contains(passphrase.utf8.count) else { throw BackupFailure.invalidPassphrase }
        var derived = [UInt8](repeating: 0, count: 32)
        let password = Array(passphrase.utf8CString)
        let status = salt.withUnsafeBytes { bytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.count - 1,
                                 bytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &derived, 32)
        }
        guard status == kCCSuccess else { throw BackupFailure.unavailable }
        return SymmetricKey(data: Data(derived))
    }

    static func seal(_ plain: Data, passphrase: String) throws -> Data {
        guard plain.count <= maxPayload else { throw BackupFailure.tooLarge }
        guard passphrase.count >= 12 else { throw BackupFailure.invalidPassphrase }
        var salt = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, 16, &salt) == errSecSuccess else { throw BackupFailure.unavailable }
        let header = magic + Data(salt)
        let box = try AES.GCM.seal(plain, using: key(passphrase, salt: Data(salt)), authenticating: header)
        guard let combined = box.combined else { throw BackupFailure.unavailable }
        return header + combined
    }

    static func open(_ file: Data, passphrase: String) throws -> Data {
        guard (52...maxFile).contains(file.count), file.starts(with: magic) else { throw BackupFailure.invalidArchive }
        let header = file.prefix(24)
        let box = try AES.GCM.SealedBox(combined: file.dropFirst(24))
        return try AES.GCM.open(box, using: key(passphrase, salt: Data(header.suffix(16))), authenticating: header)
    }
}
