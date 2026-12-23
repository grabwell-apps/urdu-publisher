import Foundation

/// Compound-file (OLE2 / CFB) container, written from the public [MS-CFB] specification. Reading accepts version 3
/// and 4 files with any directory shape. Writing produces version 3 with 512-byte sectors and every part directly
/// under the root, which is how InPage files are laid out.
public struct CompoundFile: Equatable {
    /// Parts by path ("InPage300", or "Storage/Part" for nested parts), in directory order.
    public var parts: [(name: String, data: [UInt8])]
    /// The root entry's modification time (Windows FILETIME), kept when rewriting.
    public var rootModified: UInt64 = 0

    public init(parts: [(name: String, data: [UInt8])], rootModified: UInt64 = 0) {
        self.parts = parts
        self.rootModified = rootModified
    }

    public static func == (a: CompoundFile, b: CompoundFile) -> Bool {
        a.rootModified == b.rootModified && a.parts.count == b.parts.count
            && zip(a.parts, b.parts).allSatisfy { $0.name == $1.name && $0.data == $1.data }
    }

    public subscript(name: String) -> [UInt8]? {
        get { parts.first { $0.name == name }?.data }
        set {
            if let i = parts.firstIndex(where: { $0.name == name }) {
                if let v = newValue { parts[i].data = v } else { parts.remove(at: i) }
            } else if let v = newValue {
                parts.append((name, v))
            }
        }
    }

    static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    static let free: UInt32 = 0xFFFF_FFFF, endOfChain: UInt32 = 0xFFFF_FFFE
    static let fatSector: UInt32 = 0xFFFF_FFFD, difSector: UInt32 = 0xFFFF_FFFC
    static let noStream: UInt32 = 0xFFFF_FFFF

    public static func isCompoundFile(_ b: [UInt8]) -> Bool { b.count >= 512 && Array(b[0..<8]) == signature }

    // MARK: reading

    public init(bytes b: [UInt8]) throws {
        var notes: [String] = []
        try self.init(bytes: b, lenient: false, notes: &notes)
    }

    /// Recovery mode: a sector past the end of the file reads as zeros, a broken chain ends where it breaks, a
    /// short part is padded with zeros, and each such repair is described in `notes`. Only a missing header or
    /// directory still fails.
    public init(salvaging b: [UInt8], notes: inout [String]) throws {
        try self.init(bytes: b, lenient: true, notes: &notes)
    }

    init(bytes b: [UInt8], lenient: Bool, notes: inout [String]) throws {
        guard CompoundFile.isCompoundFile(b) else { throw InpError.notCompoundFile }
        let shift = Int(b.u16(at: 30)), miniShift = Int(b.u16(at: 32))
        guard (9...12).contains(shift), miniShift == 6 else { throw InpError.damagedContainer("sector size") }
        let ss = 1 << shift
        let nFat = Int(b.u32(at: 44)), dirStart = b.u32(at: 48), cutoff = Int(b.u32(at: 56))
        let miniFatStart = b.u32(at: 60), nMiniFat = Int(b.u32(at: 64))
        var difSect = b.u32(at: 68)
        let nDif = Int(b.u32(at: 72))

        var missingSectors = 0
        func sector(_ s: UInt32) throws -> ArraySlice<UInt8> {
            let off = (Int(s) + 1) * ss
            let end = min(off + ss, b.count)
            guard s < 0xFFFF_FFFA, off < end else {
                guard lenient, s < 0xFFFF_FFFA else { throw InpError.damagedContainer("sector \(s)") }
                missingSectors += 1
                return ArraySlice([UInt8](repeating: 0, count: ss))
            }
            if lenient && end - off < ss {
                missingSectors += 1
                return ArraySlice(Array(b[off..<end]) + [UInt8](repeating: 0, count: ss - (end - off)))
            }
            return b[off..<end]
        }

        // FAT sectors: 109 in the header, the rest in the DIFAT chain.
        var fatSectors: [UInt32] = []
        for i in 0..<109 { let v = b.u32(at: 76 + 4 * i); if v != CompoundFile.free { fatSectors.append(v) } }
        var guardCount = 0
        while difSect != CompoundFile.endOfChain && difSect != CompoundFile.free && guardCount < nDif + 1 {
            let sec = Array(try sector(difSect))
            for i in 0..<(ss / 4 - 1) {
                let v = sec.u32(at: 4 * i); if v != CompoundFile.free { fatSectors.append(v) }
            }
            difSect = sec.u32(at: ss - 4)
            guardCount += 1
        }
        fatSectors = Array(fatSectors.prefix(nFat))
        var fat: [UInt32] = []
        fat.reserveCapacity(fatSectors.count * ss / 4)
        for s in fatSectors {
            let sec = Array(try sector(s))
            for i in 0..<(sec.count / 4) { fat.append(sec.u32(at: 4 * i)) }
        }

        func chain(_ start: UInt32) throws -> [UInt8] {
            var out: [UInt8] = [], s = start, seen = 0
            while s != CompoundFile.endOfChain && s != CompoundFile.free {
                guard Int(s) < fat.count, seen <= fat.count else {
                    if lenient { notes.append("part of the file is cut off"); break }
                    throw InpError.damagedContainer("sector chain")
                }
                out += try sector(s)
                s = fat[Int(s)]
                seen += 1
            }
            return out
        }

        let dir = try chain(dirStart)
        let nEntries = dir.count / 128
        guard nEntries > 0, dir[66] == 5 else { throw InpError.damagedContainer("no root entry") }
        func entryName(_ i: Int) -> String {
            let o = i * 128, len = Int(dir.u16(at: o + 64))
            let units = (0..<max(0, len / 2 - 1)).map { dir.u16(at: o + 2 * $0) }
            return String(decoding: units, as: UTF16.self)
        }
        let rootStart = dir.u32(at: 116)
        let ministream = try chain(rootStart)
        var minifat: [UInt32] = []
        if nMiniFat > 0 {
            let mf = try chain(miniFatStart)
            for i in 0..<(mf.count / 4) { minifat.append(mf.u32(at: 4 * i)) }
        }
        func miniChain(_ start: UInt32, size: Int) throws -> [UInt8] {
            var out: [UInt8] = [], s = start, seen = 0
            while s != CompoundFile.endOfChain && s != CompoundFile.free && out.count < size {
                let off = Int(s) * 64
                guard Int(s) < minifat.count, off + 64 <= ministream.count, seen <= minifat.count else {
                    if lenient { notes.append("part of the file is cut off"); break }
                    throw InpError.damagedContainer("mini chain")
                }
                out += ministream[off..<off + 64]
                s = minifat[Int(s)]
                seen += 1
            }
            return Array(out.prefix(size))
        }

        // Walk the directory tree in order (left, self, right), descending into storages.
        var found: [(String, [UInt8])] = []
        var visited = Set<Int>()
        func walk(_ i: UInt32, prefix: String) throws {
            guard i != CompoundFile.noStream, Int(i) < nEntries, !visited.contains(Int(i)) else { return }
            visited.insert(Int(i))
            let o = Int(i) * 128
            try walk(dir.u32(at: o + 68), prefix: prefix)
            let type = dir[o + 66], name = prefix + entryName(Int(i))
            if type == 2 {
                let size = Int(shift == 9 ? UInt64(dir.u32(at: o + 120)) : dir.u64(at: o + 120))
                let start = dir.u32(at: o + 116)
                var data = size < cutoff ? try miniChain(start, size: size) : Array(try chain(start).prefix(size))
                if data.count != size {
                    guard lenient else { throw InpError.damagedContainer("part \(name) is short") }
                    notes.append(name.hasPrefix("PPicts") ? "a picture is incomplete"
                                 : name.hasPrefix("InPage") ? "the document's main part is incomplete"
                                 : "the document's \(name) part is incomplete")
                    data += [UInt8](repeating: 0, count: max(0, size - data.count))
                }
                found.append((name, data))
            } else if type == 1 {
                try walk(dir.u32(at: o + 76), prefix: name + "/")
            }
            try walk(dir.u32(at: o + 72), prefix: prefix)
        }
        try walk(dir.u32(at: 76), prefix: "")
        if missingSectors > 0 {
            notes.append("the end of the file is missing (about \(max(1, missingSectors * ss / 1024)) KB)")
        }
        parts = found.map { (name: $0.0, data: $0.1) }
        rootModified = dir.u64(at: 108)
    }

    // MARK: writing

    /// Directory order: names compare by length, then by upper-cased text ([MS-CFB] 2.6.4).
    static func less(_ a: String, _ b: String) -> Bool {
        let ua = Array(a.uppercased().utf16), ub = Array(b.uppercased().utf16)
        return ua.count != ub.count ? ua.count < ub.count : ua.lexicographicallyPrecedes(ub)
    }

    public func bytes() throws -> [UInt8] {
        let ss = 512, mini = 64, cutoff = 4096
        guard !parts.contains(where: { $0.name.contains("/") }) else {
            throw InpError.unsupported("parts inside storages can't be written")
        }
        let names = parts.map(\.name).sorted(by: CompoundFile.less)
        let data = Dictionary(uniqueKeysWithValues: parts.map { ($0.name, $0.data) })
        var sectors: [[UInt8]] = [], fat: [UInt32] = []

        func putChain(_ d: [UInt8]) -> UInt32 {
            let n = (d.count + ss - 1) / ss
            guard n > 0 else { return CompoundFile.endOfChain }
            let first = sectors.count
            for i in 0..<n {
                var s = Array(d[(i * ss)..<min(d.count, (i + 1) * ss)])
                s += [UInt8](repeating: 0, count: ss - s.count)
                sectors.append(s)
                fat.append(i < n - 1 ? UInt32(first + i + 1) : CompoundFile.endOfChain)
            }
            return UInt32(first)
        }

        var ministream: [UInt8] = [], minifat: [UInt32] = [], starts: [String: UInt32] = [:]
        for nm in names {
            let d = data[nm]!
            if !d.isEmpty && d.count < cutoff {
                let n = (d.count + mini - 1) / mini, first = ministream.count / mini
                ministream += d + [UInt8](repeating: 0, count: n * mini - d.count)
                for i in 0..<n { minifat.append(i < n - 1 ? UInt32(first + i + 1) : CompoundFile.endOfChain) }
                starts[nm] = UInt32(first)
            }
        }
        for nm in names {
            let d = data[nm]!
            if d.count >= cutoff { starts[nm] = putChain(d) } else if d.isEmpty { starts[nm] = CompoundFile.endOfChain }
        }
        let rootStart = ministream.isEmpty ? CompoundFile.endOfChain : putChain(ministream)
        var mfw = ByteWriter()
        for v in minifat { mfw.u32(v) }
        var mfBytes = mfw.bytes
        if !mfBytes.isEmpty { mfBytes += [UInt8](repeating: 0xFF, count: (ss - mfBytes.count % ss) % ss) }
        let miniFatStart = minifat.isEmpty ? CompoundFile.endOfChain : putChain(mfBytes)
        let nMiniFat = mfBytes.count / ss

        // Directory: root, then the parts as a balanced tree (all black, which the spec allows).
        var left: [Int: UInt32] = [:], right: [Int: UInt32] = [:]
        func build(_ lo: Int, _ hi: Int) -> UInt32 {
            guard lo <= hi else { return CompoundFile.noStream }
            let mid = (lo + hi) / 2
            left[mid] = build(lo, mid - 1)
            right[mid] = build(mid + 1, hi)
            return UInt32(mid + 1)
        }
        let top = build(0, names.count - 1)
        func entry(_ name: String, type: UInt8, l: UInt32, r: UInt32, child: UInt32, start: UInt32, size: Int,
                   modified: UInt64) -> [UInt8] {
            var w = ByteWriter()
            let units = Array(name.utf16).prefix(31)
            for u in units { w.u16(u) }
            w.raw([UInt8](repeating: 0, count: 64 - 2 * units.count))
            w.u16(name.isEmpty ? 0 : UInt16(2 * units.count + 2))
            w.u8(type); w.u8(1)
            w.u32(l); w.u32(r); w.u32(child)
            w.raw([UInt8](repeating: 0, count: 20))     // class id, state bits
            w.u64(0); w.u64(modified)
            w.u32(start); w.u64(UInt64(size))
            return w.bytes
        }
        var dir = entry("Root Entry", type: 5, l: CompoundFile.noStream, r: CompoundFile.noStream, child: top,
                        start: rootStart, size: ministream.count, modified: rootModified)
        for (i, nm) in names.enumerated() {
            dir += entry(nm, type: 2, l: left[i]!, r: right[i]!, child: CompoundFile.noStream, start: starts[nm]!,
                         size: data[nm]!.count, modified: 0)
        }
        while dir.count % ss != 0 {
            dir += entry("", type: 0, l: CompoundFile.noStream, r: CompoundFile.noStream, child: CompoundFile.noStream,
                         start: 0, size: 0, modified: 0)
        }
        let dirStart = putChain(dir)

        // FAT (and DIFAT sectors when more than 109 FAT sectors are needed).
        var nFat = 0, nDif = 0
        while true {
            let total = sectors.count + nFat + nDif
            let nf = (total + ss / 4 - 1) / (ss / 4)
            let nd = nf <= 109 ? 0 : (nf - 109 + 126) / 127
            if nf == nFat && nd == nDif { break }
            nFat = nf; nDif = nd
        }
        let fatFirst = sectors.count
        fat += [UInt32](repeating: CompoundFile.fatSector, count: nFat)
        fat += [UInt32](repeating: CompoundFile.difSector, count: nDif)
        fat += [UInt32](repeating: CompoundFile.free, count: nFat * (ss / 4) - fat.count)
        let fatIDs = (0..<nFat).map { UInt32(fatFirst + $0) }
        for i in 0..<nFat {
            var w = ByteWriter()
            for v in fat[(i * ss / 4)..<((i + 1) * ss / 4)] { w.u32(v) }
            sectors.append(w.bytes)
        }
        let difFirst = nDif > 0 ? UInt32(sectors.count) : CompoundFile.endOfChain
        let rest = Array(fatIDs.dropFirst(109))
        for k in 0..<nDif {
            var w = ByteWriter()
            let part = rest[(k * 127)..<min(rest.count, (k + 1) * 127)]
            for v in part { w.u32(v) }
            for _ in part.count..<127 { w.u32(CompoundFile.free) }
            w.u32(k < nDif - 1 ? difFirst + UInt32(k) + 1 : CompoundFile.endOfChain)
            sectors.append(w.bytes)
        }

        var h = ByteWriter()
        h.raw(CompoundFile.signature)
        h.raw([UInt8](repeating: 0, count: 16))
        h.u16(0x3E); h.u16(3); h.u16(0xFFFE); h.u16(9); h.u16(6)
        h.raw([UInt8](repeating: 0, count: 6))
        for v in [0, UInt32(nFat), dirStart, 0, UInt32(cutoff), miniFatStart, UInt32(nMiniFat), difFirst, UInt32(nDif)] {
            h.u32(v)
        }
        for i in 0..<109 { h.u32(i < fatIDs.count ? fatIDs[i] : CompoundFile.free) }
        var out = h.bytes
        out.reserveCapacity(512 + sectors.count * ss)
        for s in sectors { out += s }
        return out
    }
}
