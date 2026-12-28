import Compression
import Foundation

/// Reads the text files out of a .zip (other apps' exports). Photos and anything else stay behind.
enum ZipReader {
    enum Failure: Error { case unreadable, tooLarge }
    /// All text together; a file claiming more is refused before unpacking.
    static let limit = 200_000_000

    static func isZip(_ data: Data) -> Bool { data.starts(with: [0x50, 0x4B, 0x03, 0x04]) }

    static func files(in archive: Data, extensions: Set<String>) throws -> [(name: String, data: Data)] {
        let bytes = [UInt8](archive)
        func u16(_ i: Int) throws -> Int {
            guard i >= 0, i + 2 <= bytes.count else { throw Failure.unreadable }
            return Int(bytes[i]) | Int(bytes[i + 1]) << 8
        }
        func u32(_ i: Int) throws -> Int { try u16(i) | u16(i + 2) << 16 }

        // The directory at the end lists every file.
        guard bytes.count >= 22 else { throw Failure.unreadable }
        var end = bytes.count - 22
        while end >= max(0, bytes.count - 65_557), try u32(end) != 0x0605_4B50 { end -= 1 }
        guard end >= 0, try u32(end) == 0x0605_4B50 else { throw Failure.unreadable }
        var at = try u32(end + 16)
        var result: [(String, Data)] = []
        var total = 0
        for _ in 0..<(try u16(end + 10)) {
            guard try u32(at) == 0x0201_4B50 else { throw Failure.unreadable }
            let method = try u16(at + 10), packed = try u32(at + 20), size = try u32(at + 24)
            let nameLength = try u16(at + 28), local = try u32(at + 42)
            guard at + 46 + nameLength <= bytes.count else { throw Failure.unreadable }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            at += 46 + nameLength + (try u16(at + 30)) + (try u16(at + 32))
            guard extensions.contains((name as NSString).pathExtension.lowercased()), !name.hasPrefix("__MACOSX") else { continue }
            total += size
            guard total <= limit else { throw Failure.tooLarge }
            guard try u32(local) == 0x0403_4B50 else { throw Failure.unreadable }
            let start = local + 30 + (try u16(local + 26)) + (try u16(local + 28))
            guard packed >= 0, start + packed <= bytes.count else { throw Failure.unreadable }
            let content = bytes[start..<(start + packed)]
            switch method {
            case 0: result.append((name, Data(content)))
            case 8: result.append((name, try inflate(Array(content), size: size)))
            default: throw Failure.unreadable
            }
        }
        return result
    }

    private static func inflate(_ packed: [UInt8], size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var out = [UInt8](repeating: 0, count: size)
        let written = compression_decode_buffer(&out, size, packed, packed.count, nil, COMPRESSION_ZLIB)
        guard written == size else { throw Failure.unreadable }
        return Data(out)
    }
}
