import Foundation
import Sodium

/// The encrypted container `.mirrorsoul-backup` (docs/BACKUP.md §4.1–4.2):
/// Argon2id key from the passphrase, then an XChaCha20-Poly1305 secretstream in 64 KiB chunks.
/// The whole plain header is authenticated with chunk 0, and the last chunk carries the FINAL tag,
/// so an edited or truncated file never opens.
enum BackupCrypto {
    struct KDF: Codable, Equatable {
        var alg = "argon2id13"
        var opsLimit = 3
        var memLimitBytes = 64 * 1024 * 1024
        var salt: Data
    }

    private struct Header: Codable {
        var format = BackupCrypto.format
        var kdf: KDF
        var cipher = "xchacha20poly1305-secretstream"
        var chunkBytes = BackupCrypto.chunkBytes
        var createdAt: Date
        var appVersion: String
    }

    static let format = 1
    static let chunkBytes = 65_536
    private static let magic = Data("MSBACKUP".utf8)
    /// The header comes from an untrusted file: refuse parameters that would exhaust the phone.
    private static let maxMemLimit = 512 * 1024 * 1024
    private static let maxOpsLimit = 12
    private static let maxHeaderBytes = 16_384

    private typealias Stream = SecretStream.XChaCha20Poly1305

    static func seal(_ plaintext: Data, passphrase: String, createdAt: Date) throws -> Data {
        let sodium = Sodium()
        guard let salt = sodium.randomBytes.buf(length: sodium.pwHash.SaltBytes) else { throw BackupError.failed }
        let kdf = KDF(salt: Data(salt))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let json = try encoder.encode(Header(kdf: kdf, createdAt: createdAt, appVersion: AppConfig.fullVersionString))
        var plainHeader = magic
        withUnsafeBytes(of: UInt32(json.count).littleEndian) { plainHeader.append(contentsOf: $0) }
        plainHeader.append(json)

        var key = try deriveKey(passphrase, kdf: kdf, sodium: sodium)
        defer { sodium.utils.zero(&key) }
        guard let stream = sodium.secretStream.xchacha20poly1305.initPush(secretKey: key) else { throw BackupError.failed }

        var out = plainHeader
        out.append(contentsOf: stream.header())
        let bytes = Data(plaintext)
        var offset = 0
        repeat {
            let end = min(offset + chunkBytes, bytes.count)
            let isLast = end == bytes.count
            guard let sealed = stream.push(message: Bytes(bytes[offset..<end]), tag: isLast ? .FINAL : .MESSAGE,
                                           ad: offset == 0 ? Bytes(plainHeader) : nil)
            else { throw BackupError.failed }
            out.append(contentsOf: sealed)
            offset = end
        } while offset < bytes.count
        return out
    }

    static func open(_ file: Data, passphrase: String) throws -> Data {
        let file = Data(file)
        let (header, headerEnd) = try readHeader(file)
        let sodium = Sodium()
        var key = try deriveKey(passphrase, kdf: header.kdf, sodium: sodium)
        defer { sodium.utils.zero(&key) }

        let streamStart = headerEnd + Stream.HeaderBytes
        guard file.count > streamStart,
              let stream = sodium.secretStream.xchacha20poly1305.initPull(secretKey: key, header: Bytes(file[headerEnd..<streamStart]))
        else { throw BackupError.wrongPassphraseOrDamaged }

        var plaintext = Data(capacity: file.count)
        var offset = streamStart
        var finished = false
        while offset < file.count {
            // Nothing may follow the FINAL chunk.
            guard !finished else { throw BackupError.wrongPassphraseOrDamaged }
            let end = min(offset + header.chunkBytes + Stream.ABytes, file.count)
            guard let (message, tag) = stream.pull(cipherText: Bytes(file[offset..<end]),
                                                   ad: offset == streamStart ? Bytes(file[0..<headerEnd]) : nil)
            else { throw BackupError.wrongPassphraseOrDamaged }
            plaintext.append(contentsOf: message)
            finished = tag == .FINAL
            offset = end
        }
        guard finished else { throw BackupError.wrongPassphraseOrDamaged }
        return plaintext
    }

    /// Checks that this is a file we can open, before asking for a passphrase.
    static func validateHeader(_ file: Data) throws { _ = try readHeader(Data(file)) }

    private static func readHeader(_ file: Data) throws -> (Header, end: Int) {
        let prefix = magic.count + 4
        guard file.count > prefix, file[0..<magic.count] == magic else { throw BackupError.notABackup }
        let length = file[magic.count..<prefix].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= maxHeaderBytes, file.count >= prefix + length else {
            throw BackupError.wrongPassphraseOrDamaged
        }
        let json = file[prefix..<prefix + length]
        struct Version: Decodable { var format: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let version = try? decoder.decode(Version.self, from: json) else { throw BackupError.wrongPassphraseOrDamaged }
        guard version.format <= format else { throw BackupError.tooNew }
        guard let header = try? decoder.decode(Header.self, from: json),
              header.kdf.alg == "argon2id13",
              (1...maxOpsLimit).contains(header.kdf.opsLimit),
              (8_192...maxMemLimit).contains(header.kdf.memLimitBytes),
              (1...(1 << 20)).contains(header.chunkBytes)
        else { throw BackupError.wrongPassphraseOrDamaged }
        return (header, prefix + length)
    }

    private static func deriveKey(_ passphrase: String, kdf: KDF, sodium: Sodium) throws -> Bytes {
        // NFKC, so the same passphrase typed on another keyboard or platform gives the same key.
        let normalized = Bytes(passphrase.precomposedStringWithCompatibilityMapping.utf8)
        guard let key = sodium.pwHash.hash(outputLength: Stream.KeyBytes, passwd: normalized, salt: Bytes(kdf.salt),
                                           opsLimit: kdf.opsLimit, memLimit: kdf.memLimitBytes, alg: .Argon2ID13)
        else { throw BackupError.failed }
        return key
    }
}

/// How hard a passphrase is to guess. A file can be attacked offline forever, so weak ones are refused.
enum PassphraseStrength: Int, Comparable {
    case weak, fair, strong

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    static func of(_ passphrase: String) -> PassphraseStrength {
        let bits = estimatedBits(passphrase)
        return bits < 45 ? .weak : (bits < 70 ? .fair : .strong)
    }

    /// Length × alphabet, where repeated characters and runs (aaaa, 1234, abcd) count for almost nothing.
    static func estimatedBits(_ passphrase: String) -> Double {
        var pool = 0.0
        let scalars = Array(passphrase.unicodeScalars)
        if scalars.contains(where: { ("a"..."z").contains($0) }) { pool += 26 }
        if scalars.contains(where: { ("A"..."Z").contains($0) }) { pool += 26 }
        if scalars.contains(where: { ("0"..."9").contains($0) }) { pool += 10 }
        if scalars.contains(where: { $0.isASCII && !$0.properties.isAlphabetic && !("0"..."9").contains($0) }) { pool += 20 }
        if scalars.contains(where: { !$0.isASCII }) { pool += 1_000 }
        guard pool > 0 else { return 0 }
        var useful = 0.0
        for (index, scalar) in scalars.enumerated() {
            let step = index == 0 ? 99 : Int(scalar.value) - Int(scalars[index - 1].value)
            useful += abs(step) <= 1 ? 0.2 : 1
        }
        let variety = Double(Set(scalars).count) / Double(scalars.count)
        return useful * log2(pool) * min(1, variety * 1.6)
    }

    /// Four groups of five from an alphabet without look-alikes: about 98 bits, the same in every language.
    static func generate() -> String {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        var random = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String((0..<5).map { _ in alphabet.randomElement(using: &random)! }) }.joined(separator: "-")
    }
}
