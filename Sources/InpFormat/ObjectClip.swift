import CoreGraphics
import Foundation

/// Objects on the clipboard: each object's own records, a picture's data, and a text box's text when the box
/// holds its story alone; with the box around them all and the colour list their colour numbers refer to, so
/// they can be pasted into any document.
public struct ObjectClip: Codable, Equatable {
    public struct Item: Codable, Equatable {
        public var kind: UInt16
        /// Each record as its code (2 bytes, low first) and value.
        public var records: [[UInt8]]
        public var picture: [UInt8]?
        public var text: TextClip?
    }

    public var items: [Item]
    /// The box around all the objects (x, y, width, height in points) where they were copied.
    public var bounds: [Double]
    public var colours: [[UInt8]]

    public var rect: CGRect { bounds.count == 4 ? CGRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3]) : .zero }
}

/// One pasted object: where it went and, for a text box, its story's start and the text to put there.
public struct PastedObject {
    public var ref: ObjectRef
    public var storyStart: Int?
    public var text: TextClip?
}

extension InpFile {
    /// The objects as a clip: pictures, drawn shapes, lines and text boxes (copies of master objects are left out).
    /// A text box takes its story's text along when it is the only box of its story (our choice: a box from a
    /// chain is copied empty).
    public func objectClip(_ refs: [ObjectRef]) -> ObjectClip? {
        var items: [ObjectClip.Item] = [], box: CGRect?
        for ref in refs {
            guard ref.group < main.groups.count, ref.index < main.groups[ref.group].objects.count,
                  case .parsed(var recs) = main.groups[ref.group].objects[ref.index].records else { continue }
            let o = main.placedObjects(group: ref.group)[ref.index]
            guard [3, 4, 5].contains(o.kind), !o.isMasterCopy else { continue }
            var rect: CGRect
            if let e = o.lineFrame {
                rect = CGRect(x: min(e.x, e.x + e.width), y: min(e.y, e.y + e.height), width: abs(e.width), height: abs(e.height))
            } else if let f = o.frame {
                rect = CGRect(x: f.x, y: f.y, width: f.width, height: f.height)
            } else if o.kind == 3 {
                // The automatic text box fills the margins: the copy gets that geometry of its own.
                let m = main.pageSetup.marginBox(group: ref.group)
                rect = CGRect(x: m.x, y: m.y, width: m.width, height: m.height)
                recs.removeAll { (0x7E00...0x7E03).contains($0.code) }
                func u(_ pt: Double) -> UInt32 { UInt32(bitPattern: Int32((pt * 2000).rounded())) }
                recs += [Record(code: 0x7E00, u32: u(m.x)), Record(code: 0x7E01, u32: u(m.y)),
                         Record(code: 0x7E02, u32: u(m.width)), Record(code: 0x7E03, u32: u(m.height))]
            } else { continue }
            var item = ObjectClip.Item(kind: o.kind, records: recs.map(TextClip.pack))
            if o.kind == 5, !o.frameOnly, let name = o.pictureName {
                let part = name.hasPrefix("*") ? String(name.dropFirst()) : name
                item.picture = container[part]
            }
            if o.kind == 3, let s = main.storyIndex(of: ref), main.chainBoxes(story: s).count == 1 {
                let r = main.storyIndexes[s].textRange
                // Without the story's last paragraph mark: the new story brings its own.
                let end = r.upperBound > r.lowerBound && main.textUnits[r.upperBound - 1] == 0x0D ? r.upperBound - 1 : r.upperBound
                if end > r.lowerBound { item.text = main.textClip(r.lowerBound..<end) }
            }
            items.append(item)
            box = box.map { $0.union(rect) } ?? rect
        }
        guard let b = box, !items.isEmpty else { return nil }
        return ObjectClip(items: items, bounds: [b.minX, b.minY, b.width, b.height], colours: main.colours ?? [])
    }

    /// Pastes a clip's objects into group `g`, moved by (dx, dy) points, in front of the objects there; each gets a
    /// new object number, a picture its own part, a text box a new empty story (the caller puts the text in, last
    /// first). Colours are matched by name, and added when this document lacks them. Returns the new objects.
    public mutating func pasteObjects(_ clip: ObjectClip, group g: Int, dx: Double, dy: Double) -> [PastedObject] {
        guard g < main.groups.count else { return [] }
        func units(_ pt: Double) -> Int32 { Int32((pt * 2000).rounded()) }
        let colourFor = main.colourMap(clip.colours)
        var out: [PastedObject] = []
        for item in clip.items {
            var recs = item.records.compactMap(TextClip.unpack)
            for k in recs.indices {
                switch recs[k].code {
                case 0x7E00, 0x7E01:
                    let d = units(recs[k].code == 0x7E00 ? dx : dy)
                    recs[k] = Record(code: recs[k].code, u32: UInt32(bitPattern: (recs[k].i32 ?? 0) &+ d))
                case 0x7E1B:
                    var v = recs[k].value
                    for p in stride(from: 4, to: v.count - 7, by: 8) {
                        v.putI32(v.i32(at: p) &+ units(dx), at: p)
                        v.putI32(v.i32(at: p + 4) &+ units(dy), at: p + 4)
                    }
                    recs[k] = Record(code: 0x7E1B, value: v)
                case 0x7E06, 0x7E0E:
                    if let v = recs[k].u16, let j = colourFor[Int(v)] { recs[k] = Record(code: recs[k].code, u16: UInt16(j)) }
                default: break
                }
            }
            if item.kind == 3 {
                guard let pasted = pasteTextBox(recs, group: g) else { continue }
                out.append(PastedObject(ref: pasted.ref, storyStart: pasted.storyStart, text: item.text))
                continue
            }
            var serial = max(main.text.header.count >= 26 ? main.text.header.u32(at: 22) : 0, 1)
            recs.removeAll { $0.code == 0x0080 || $0.code == 0x0082 }
            recs.insert(Record(code: 0x0080, u32: 0xFFFF_FFFF), at: 0)
            recs.insert(Record(code: 0x0082, u32: serial), at: 1)
            serial += 1
            if main.text.header.count >= 26 { main.text.header.put32(serial, at: 22) }
            let index = main.groups[g].objects.count
            main.groups[g].objects.append(DocObject(kind: item.kind, id: UInt32(g) << 16 | UInt32(index), records: .parsed(recs)))
            let ref = ObjectRef(group: g, index: index)
            if let pic = item.picture {
                let name = newPictureName()
                container.parts.append((name: name, data: pic))
                let path = main.placedObjects(group: g)[index].picturePath
                main.setObjectRecord(ref, MainPart.pictureNameRecord(name, path: path))
            }
            main.addMasterCopies(of: ref, kind: item.kind)
            out.append(PastedObject(ref: ref))
        }
        main.regroupCopies(out.map(\.ref))
        return out
    }

    /// A text box from a clip's records: a new box with its own story, then the clip's other records on it.
    private mutating func pasteTextBox(_ recs: [Record], group g: Int) -> (ref: ObjectRef, storyStart: Int)? {
        func pt(_ c: UInt16) -> Double? { recs.first { $0.code == c }?.i32.map { Double($0) / 2000 } }
        guard let x = pt(0x7E00), let y = pt(0x7E01), let w = pt(0x7E02), let h = pt(0x7E03) else { return nil }
        let title = (recs.first { $0.code == 0x0300 }?.u16 ?? 0) != 0
        let columns = Int(recs.first { $0.code == 0x0305 }?.u16 ?? 1)
        guard let made = main.addTextBox(group: g, bounds: ObjectBounds(x: x, y: y, width: w, height: h),
                                         columns: columns, gutter: pt(0x0306), title: title) else { return nil }
        // The box's own structure is the new one's; its looks come from the clip.
        let own: Set<UInt16> = [0x0080, 0x0082, 0x0300, 0x0301, 0x0302, 0x0305, 0x0306, 0x0308, 0x7E00, 0x7E01, 0x7E02, 0x7E03, 0x7E10]
        for r in recs where !own.contains(r.code) { main.setObjectRecord(made.ref, r) }
        return made
    }
}

extension PlacedObject {
    /// A line's start and signed offset to its end, in points.
    var lineFrame: (x: Double, y: Double, width: Double, height: Double)? {
        guard kind == 4, let x = points(0x7E00), let y = points(0x7E01) else { return nil }
        return (x, y, points(0x7E02) ?? 0, points(0x7E03) ?? 0)
    }
}

extension MainPart {
    /// Where another document's colour numbers go in this one: matched by name, added when missing (when the list
    /// can be changed), else kept.
    mutating func colourMap(_ theirs: [[UInt8]]) -> [Int: Int] {
        let mine = documentColours
        var out: [Int: Int] = [:]
        for (k, e) in theirs.enumerated() {
            let c = DocColour(entry: e)
            if c.isRemoved { continue }
            if let j = documentColours.firstIndex(where: { !$0.isRemoved && $0.name.caseInsensitiveCompare(c.name) == .orderedSame }) {
                out[k] = j
            } else if !c.isNone, let j = try? addColour(c) {
                out[k] = j
            } else if k < mine.count, !mine[k].isRemoved {
                out[k] = k
            }
        }
        return out
    }
}
