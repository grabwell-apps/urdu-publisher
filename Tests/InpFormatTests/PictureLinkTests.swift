import Foundation
import Testing
@testable import InpFormat

/// Collect for Output: picture links read in both stored forms and rewritten to new paths.
@Suite struct PictureLinkTests {
    @Test func readsBothFormsOfLink() throws {
        if let url = Samples.named("lite-sample-1.inp") {
            let links = try ComposerTests.load(url).main.pictureLinks
            #expect(links.contains { $0.name == "*PPicts13b44aae1" && $0.path?.hasSuffix("\\Cliparts\\A025.tif") == true })
        }
        if let url = Samples.named("two-page-native.inp") {
            let links = try ComposerTests.load(url).main.pictureLinks
            #expect(links.map(\.name).sorted() == ["*PPicts1658eb5e", "*PPicts265d09ff"])
            #expect(links.allSatisfy { $0.path?.hasPrefix("E:\\inpage.net\\") == true })
        }
        if let url = Samples.named("AboutFaiz-native-saved.inp") {
            let links = try ComposerTests.load(url).main.pictureLinks
            #expect(links.count == 1 && links[0].path == nil)
        }
    }

    @Test func newPathsSurviveSaving() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var f = try ComposerTests.load(url)
        let before = f.main.pictureLinks
        for (k, l) in before.enumerated() {
            f.main.setPicturePath(group: l.group, object: l.object, to: "/tmp/collected/picture \(k).jpg")
        }
        let reread = try InpFile(bytes: try f.bytes())
        let after = reread.main.pictureLinks
        #expect(after.map(\.name) == before.map(\.name))
        #expect(after.enumerated().allSatisfy { $0.element.path == "/tmp/collected/picture \($0.offset).jpg" })
        // The pictures themselves are untouched.
        for l in after { #expect(reread.pictureData(named: l.name) == f.pictureData(named: l.name)) }
    }

    /// Edit Links / Update Links: new picture data in the same part; the box keeps scale and offsets.
    @Test func replacingAPicture() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        var f = try ComposerTests.load(url)
        let link = try #require(f.main.pictureLinks.first)
        let ref = ObjectRef(group: link.group, index: link.object)
        let before = f.main.placedObjects(group: ref.group)[ref.index]
        let parts = f.container.parts.count
        let data: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: 7, count: 60)
        f.replacePicture(group: link.group, object: link.object, with: data, metafile: false,
                         natural: CGSize(width: 50, height: 25), path: "/tmp/new/A025.jpg")
        let reread = try InpFile(bytes: try f.bytes())
        let after = try #require(reread.main.pictureLinks.first { $0.group == link.group && $0.object == link.object })
        #expect(after.name == link.name && after.path == "/tmp/new/A025.jpg")
        #expect(reread.pictureData(named: after.name) == data)
        #expect(reread.container.parts.count == parts)
        let o = reread.main.placedObjects(group: ref.group)[ref.index]
        #expect(o.records[0x0503]?.u32 == 100_000 && o.records[0x0504]?.u32 == 50_000)
        for code: UInt16 in [0x0501, 0x0502, 0x0508, 0x0509] { #expect(o.records[code]?.u32 == before.records[code]?.u32) }
        #expect(o.bounds == before.bounds)
    }

    /// Two boxes sharing one part (a duplicated box): only the relinked one changes.
    @Test func replacingASharedPicture() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        var f = try ComposerTests.load(url)
        let link = try #require(f.main.pictureLinks.first)
        let ref = ObjectRef(group: link.group, index: link.object)
        let copies = f.main.duplicateObjects([ref], dx: 10, dy: 10)
        let copy = try #require(copies.first)
        let old = f.pictureData(named: link.name)
        f.replacePicture(group: copy.group, object: copy.index, with: [1, 2, 3], metafile: false,
                         natural: CGSize(width: 1, height: 1), path: "/tmp/x.png")
        let links = f.main.pictureLinks
        let original = try #require(links.first { $0.group == ref.group && $0.object == ref.index })
        let moved = try #require(links.first { $0.group == copy.group && $0.object == copy.index })
        #expect(original.name == link.name && f.pictureData(named: original.name) == old)
        #expect(moved.name != link.name && f.pictureData(named: moved.name) == [1, 2, 3])
    }
}
