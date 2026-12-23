import Compression
import Foundation

/// A small ZIP writer (PKWARE's published APPNOTE layout): local headers, data, central directory. Entries are
/// stored or DEFLATE-compressed (Apple's Compression framework gives raw DEFLATE). Names are UTF-8.
public struct ZipWriter {
    private var out = Data()
    private var central = Data()
    private var count = 0
    private let dosTime: UInt16, dosDate: UInt16

    public init(date: Date = Date()) {
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        dosTime = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2)
        dosDate = UInt16(max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
    }

    public mutating func add(_ name: String, _ data: Data, compress: Bool = true) {
        let crc = Self.crc32(data)
        var body = data, method: UInt16 = 0
        if compress, data.count > 64, let d = Self.deflate(data), d.count < data.count { body = d; method = 8 }
        let nameBytes = Data(name.utf8)
        let offset = UInt32(out.count)
        var local = Data()
        local.le32(0x0403_4B50); local.le16(20); local.le16(0x0800); local.le16(method)
        local.le16(dosTime); local.le16(dosDate); local.le32(crc)
        local.le32(UInt32(body.count)); local.le32(UInt32(data.count))
        local.le16(UInt16(nameBytes.count)); local.le16(0)
        out += local + nameBytes + body

        var c = Data()
        c.le32(0x0201_4B50); c.le16(20); c.le16(20); c.le16(0x0800); c.le16(method)
        c.le16(dosTime); c.le16(dosDate); c.le32(crc)
        c.le32(UInt32(body.count)); c.le32(UInt32(data.count))
        c.le16(UInt16(nameBytes.count)); c.le16(0); c.le16(0); c.le16(0); c.le16(0); c.le32(0)
        c.le32(offset)
        central += c + nameBytes
        count += 1
    }

    public func finished() -> Data {
        var end = Data()
        end.le32(0x0605_4B50); end.le16(0); end.le16(0)
        end.le16(UInt16(count)); end.le16(UInt16(count))
        end.le32(UInt32(central.count)); end.le32(UInt32(out.count)); end.le16(0)
        return out + central + end
    }

    static func deflate(_ data: Data) -> Data? {
        let capacity = data.count + data.count / 10 + 1024
        var dst = [UInt8](repeating: 0, count: capacity)
        let n = data.withUnsafeBytes { src -> Int in
            compression_encode_buffer(&dst, capacity, src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                      nil, COMPRESSION_ZLIB)
        }
        return n > 0 ? Data(dst[0..<n]) : nil
    }

    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in data { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

extension Data {
    mutating func le16(_ v: UInt16) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8)) }
    mutating func le32(_ v: UInt32) { for k in 0..<4 { append(UInt8((v >> (8 * UInt32(k))) & 0xFF)) } }
}
