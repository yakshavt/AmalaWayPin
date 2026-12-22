import Foundation

/// A minimal zip writer (stored, no compression): enough for a few text files, with no dependency.
/// Entries are UTF-8 names with a CRC-32 and the DOS date of `date`.
public enum ZipWriter {
    private static let crcTable: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    private static func dos(_ date: Date) -> (time: UInt16, day: UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: date)
        let year = max(1980, c.year ?? 1980)
        let time = UInt16(((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | ((c.second ?? 0) / 2))
        let day = UInt16(((year - 1980) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1))
        return (time, day)
    }

    public static func build(files: [(name: String, data: Data)], date: Date = Date()) -> Data {
        var out = Data()
        var central = Data()
        let (t, d) = dos(date)
        func u16(_ v: UInt16, _ to: inout Data) { var x = v.littleEndian; withUnsafeBytes(of: &x) { to.append(contentsOf: $0) } }
        func u32(_ v: UInt32, _ to: inout Data) { var x = v.littleEndian; withUnsafeBytes(of: &x) { to.append(contentsOf: $0) } }
        for f in files {
            let name = Data(f.name.utf8)
            let crc = crc32(f.data)
            let offset = UInt32(out.count)
            // local file header
            u32(0x04034B50, &out); u16(20, &out); u16(0x0800, &out); u16(0, &out)     // version, UTF-8 flag, stored
            u16(t, &out); u16(d, &out); u32(crc, &out)
            u32(UInt32(f.data.count), &out); u32(UInt32(f.data.count), &out)
            u16(UInt16(name.count), &out); u16(0, &out)
            out.append(name); out.append(f.data)
            // central directory entry
            u32(0x02014B50, &central); u16(20, &central); u16(20, &central); u16(0x0800, &central); u16(0, &central)
            u16(t, &central); u16(d, &central); u32(crc, &central)
            u32(UInt32(f.data.count), &central); u32(UInt32(f.data.count), &central)
            u16(UInt16(name.count), &central); u16(0, &central); u16(0, &central)       // extra, comment
            u16(0, &central); u16(0, &central); u32(0, &central); u32(offset, &central)  // disk, attrs, offset
            central.append(name)
        }
        let centralOffset = UInt32(out.count)
        out.append(central)
        u32(0x06054B50, &out); u16(0, &out); u16(0, &out)
        u16(UInt16(files.count), &out); u16(UInt16(files.count), &out)
        u32(UInt32(central.count), &out); u32(centralOffset, &out); u16(0, &out)
        return out
    }
}
