import CommonCrypto
import CryptoKit
import Foundation

enum BackupError: Error, Equatable, LocalizedError {
    case weakPassword
    case notABackup
    case unsupportedVersion
    case wrongPasswordOrDamaged
    case invalidContents
    case tooLarge
    case keyDerivationFailed
    /// Export stopped because the file would be larger than import accepts.
    case exportTooLarge
    /// Restore stopped because the backup has amounts above the largest amount the app accepts
    /// and the user hasn't confirmed restoring them at that limit.
    case limitedAmountsNeedConfirmation

    var errorDescription: String? {
        switch self {
        case .weakPassword: "Use a password of at least \(BackupCrypto.minimumPasswordLength) characters."
        case .notABackup: "This file isn't a TallySeam backup."
        case .unsupportedVersion: "This backup was made by a newer version of TallySeam. Update the app, then import it again. Nothing was imported."
        case .wrongPasswordOrDamaged: "The password is wrong or the file is damaged."
        case .invalidContents: "The backup contains invalid data. Nothing was imported."
        case .tooLarge: "The file is too large to be a TallySeam backup."
        case .keyDerivationFailed: "The encryption key couldn't be created."
        case .exportTooLarge:
            "The backup would be larger than \(BackupCrypto.maximumFileBytes / (1024 * 1024)) MB, the most TallySeam can import, so it wasn't saved. Delete receipts you no longer need, then try again."
        case .limitedAmountsNeedConfirmation:
            "Some amounts in this backup are larger than TallySeam accepts. Nothing was imported. Import the backup again and choose Restore at Limit to restore them at the largest amount TallySeam accepts."
        }
    }
}

/// Password-based encryption for backup files.
///
/// - key = PBKDF2-HMAC-SHA256(password, NFC-normalised, UTF-8; random 16-byte salt; `iterations`) → 32 bytes
/// - payload sealed with AES-256-GCM (random 12-byte nonce, 16-byte tag)
/// - the header (format, version, iterations, salt) is authenticated as additional data,
///   so it can't be altered without detection.
///
/// File layout, version 2: `binaryMagic`, a one-line JSON `Header`, a newline, then the raw
/// nonce ‖ ciphertext ‖ tag. Version 1 (builds before 2) was a JSON `Envelope` holding the same
/// fields with the sealed bytes in base64, and the password used exactly as typed. Both still open.
enum BackupCrypto {
    /// Format tag written into every new backup.
    static let format = "TallySeam-Backup"
    /// Tags that can still be opened: the second is the tag used by early builds, so their
    /// backups can still be imported.
    static let readableFormats: Set<String> = [format, "MyMoneyAI-Backup"]
    /// The version new backups are written in.
    static let version = 2
    /// The JSON envelope version.
    static let legacyVersion = 1
    /// Starts every version 2 file. Later versions keep it and raise `Header.version`.
    static let binaryMagic = Data("TSBK\n".utf8)
    static let kdfName = "PBKDF2-HMAC-SHA256"
    static let cipherName = "AES-256-GCM"
    static let defaultIterations = 600_000
    static let allowedIterations = 100_000...10_000_000
    static let minimumPasswordLength = 8
    static let maximumFileBytes = 300 * 1024 * 1024
    /// More than the magic, header and nonce/tag of a version 2 file take.
    private static let fileOverheadBytes = 1_024

    struct Header: Codable, Equatable {
        var format: String
        var version: Int
        var kdf: String
        var iterations: Int
        var salt: Data
        var cipher: String
    }

    /// The version 1 file.
    struct Envelope: Codable, Equatable {
        var format: String
        var version: Int
        var kdf: String
        var iterations: Int
        var salt: Data
        var cipher: String
        /// nonce ‖ ciphertext ‖ tag
        var sealed: Data
    }

    static func isAcceptable(password: String) -> Bool {
        password.count >= minimumPasswordLength
    }

    /// The form of the password used for the key: the same text typed or pasted in different
    /// Unicode forms gives the same key.
    static func normalizedPassword(_ password: String) -> String {
        password.precomposedStringWithCanonicalMapping
    }

    /// Encrypts a backup. Throws `exportTooLarge` rather than write a file over `maximumBytes`,
    /// which import would refuse. `legacyEnvelope` writes a version 1 file exactly as builds before
    /// version 2 did (raw password, JSON envelope); only tests use it.
    static func encrypt(_ plaintext: Data, password: String, iterations: Int = defaultIterations, format: String = BackupCrypto.format,
                        maximumBytes: Int = maximumFileBytes, legacyEnvelope: Bool = false) throws -> Data {
        guard isAcceptable(password: password) else { throw BackupError.weakPassword }
        // Checked before the slow key derivation; the exact size is checked at the end.
        guard plaintext.count <= maximumBytes - fileOverheadBytes else { throw BackupError.exportTooLarge }
        let salt = randomBytes(16)
        let fileVersion = legacyEnvelope ? legacyVersion : version
        let key = try deriveKey(password: legacyEnvelope ? password : normalizedPassword(password), salt: salt, iterations: iterations)
        let aad = additionalData(format: format, version: fileVersion, iterations: iterations, salt: salt)
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        guard let combined = box.combined else { throw BackupError.keyDerivationFailed }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let out: Data
        if legacyEnvelope {
            out = try encoder.encode(Envelope(format: format, version: fileVersion, kdf: kdfName, iterations: iterations,
                                              salt: salt, cipher: cipherName, sealed: combined))
        } else {
            var file = binaryMagic
            file.append(try encoder.encode(Header(format: format, version: fileVersion, kdf: kdfName, iterations: iterations,
                                                  salt: salt, cipher: cipherName)))
            file.append(Data("\n".utf8))
            file.append(combined)
            out = file
        }
        guard out.count <= maximumBytes else { throw BackupError.exportTooLarge }
        return out
    }

    /// Opens a file sealed with one of `formats`. A backup and a family snapshot (Momentum Phase 18) use different
    /// format tags, authenticated with the contents, so neither can be opened as the other.
    static func decrypt(_ file: Data, password: String, formats: Set<String> = readableFormats) throws -> Data {
        guard file.count <= maximumFileBytes else { throw BackupError.tooLarge }
        let header: Header
        let sealed: Data
        if file.starts(with: binaryMagic) {
            let rest = file.dropFirst(binaryMagic.count)
            guard let newline = rest.firstIndex(of: 0x0A),
                  let h = try? JSONDecoder().decode(Header.self, from: Data(rest[rest.startIndex..<newline])),
                  formats.contains(h.format) else { throw BackupError.notABackup }
            // A binary file is never older than version 2, so a lower version isn't a newer backup.
            guard h.version >= version else { throw BackupError.notABackup }
            guard h.version == version else { throw BackupError.unsupportedVersion }
            header = h
            sealed = rest[rest.index(after: newline)...]
        } else {
            guard let envelope = try? JSONDecoder().decode(Envelope.self, from: file), formats.contains(envelope.format) else {
                throw BackupError.notABackup
            }
            guard envelope.version == legacyVersion else { throw BackupError.unsupportedVersion }
            header = Header(format: envelope.format, version: envelope.version, kdf: envelope.kdf, iterations: envelope.iterations,
                            salt: envelope.salt, cipher: envelope.cipher)
            sealed = envelope.sealed
        }
        guard header.kdf == kdfName, header.cipher == cipherName,
              allowedIterations.contains(header.iterations), header.salt.count >= 16 else { throw BackupError.notABackup }
        let aad = additionalData(format: header.format, version: header.version, iterations: header.iterations, salt: header.salt)
        let box: AES.GCM.SealedBox
        do { box = try AES.GCM.SealedBox(combined: sealed) } catch { throw BackupError.wrongPasswordOrDamaged }

        let normalized = normalizedPassword(password)
        if let opened = try openBox(box, password: normalized, header: header, aad: aad) { return opened }
        // Backups made before passwords were normalised (version 1 only) used the password exactly as typed.
        if header.version == legacyVersion, !normalized.utf8.elementsEqual(password.utf8), let opened = try openBox(box, password: password, header: header, aad: aad) {
            return opened
        }
        throw BackupError.wrongPasswordOrDamaged
    }

    /// What a file says it is, read from its first bytes without a password: enough to tell the user they chose a backup
    /// instead of a family snapshot. nil for anything TallySeam didn't seal. It proves nothing by itself: `decrypt`
    /// checks the tag again together with the contents.
    static func label(of file: Data) -> (format: String, version: Int)? {
        if file.starts(with: binaryMagic) {
            let start = file.dropFirst(binaryMagic.count).prefix(fileOverheadBytes)
            guard let newline = start.firstIndex(of: 0x0A),
                  let h = try? JSONDecoder().decode(Header.self, from: Data(start[start.startIndex..<newline])) else { return nil }
            return (h.format, h.version)
        }
        // Version 1 is one JSON object with sorted keys, so its tag comes before the long sealed text.
        let start = String(decoding: file.prefix(fileOverheadBytes), as: UTF8.self)
        guard start.hasPrefix("{"), let tag = start.range(of: "\"format\":\"") else { return nil }
        return (String(start[tag.upperBound...].prefix { $0 != "\"" }), legacyVersion)
    }

    /// Reads a backup file the user picked. File I/O only, so it can run off the main actor.
    static func readFile(at url: URL) throws -> Data {
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maximumFileBytes {
            throw BackupError.tooLarge
        }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumFileBytes else { throw BackupError.tooLarge }
        return data
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let passwordData = Data(password.utf8)
        var derived = Data(count: 32)
        let status = derived.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { saltBytes in
                passwordData.withUnsafeBytes { pw in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                         pw.baseAddress?.assumingMemoryBound(to: CChar.self), passwordData.count,
                                         saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                                         out.baseAddress?.assumingMemoryBound(to: UInt8.self), 32)
                }
            }
        }
        guard status == kCCSuccess else { throw BackupError.keyDerivationFailed }
        return SymmetricKey(data: derived)
    }

    /// nil when the key doesn't open the box (wrong password or damaged file).
    private static func openBox(_ box: AES.GCM.SealedBox, password: String, header: Header, aad: Data) throws -> Data? {
        let key = try deriveKey(password: password, salt: header.salt, iterations: header.iterations)
        return try? AES.GCM.open(box, using: key, authenticating: aad)
    }

    private static func additionalData(format: String, version: Int, iterations: Int, salt: Data) -> Data {
        Data("\(format)|\(version)|\(iterations)|\(salt.base64EncodedString())".utf8)
    }

    private static func randomBytes(_ count: Int) -> Data {
        Data(SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Array($0) })
    }
}
