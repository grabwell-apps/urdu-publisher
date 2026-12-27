import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Composer
@testable import InpFormat

/// M110 saving: InPage 4.1's ranges, backups (.B01…, the backup folder, a failed backup), which documents auto save
/// saves, the check before printing, and Collect for Output as a copy.
@Suite struct SavingTests {
    /// A fresh folder in the temporary directory, removed by the caller.
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("saving-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func rangesAndDefaults() {
        #expect(SavingRules.backups(stored: nil) == 1)
        #expect(SavingRules.backups(stored: 0) == 0)
        #expect(SavingRules.backups(stored: 7) == 7)
        #expect(SavingRules.backups(stored: 99) == 20)      // an earlier version allowed up to 99
        #expect(SavingRules.backups(stored: -3) == 0)
        #expect(SavingRules.autoSaveMinutes(stored: nil) == 10)
        #expect(SavingRules.autoSaveMinutes(stored: 0) == 10)
        #expect(SavingRules.autoSaveMinutes(stored: 1) == 1)
        #expect(SavingRules.autoSaveMinutes(stored: 120) == 60)  // an earlier version allowed up to 120
    }

    @Test func backupNamesAndFolder() {
        let doc = URL(fileURLWithPath: "/tmp/x/Books/Kitab.inp")
        #expect(BackupFiles.url(for: doc, number: 1, folder: nil).path == "/tmp/x/Books/Kitab.B01")
        #expect(BackupFiles.url(for: doc, number: 12, folder: nil).path == "/tmp/x/Books/Kitab.B12")
        let folder = URL(fileURLWithPath: "/tmp/x/Backups", isDirectory: true)
        #expect(BackupFiles.url(for: doc, number: 3, folder: folder).path == "/tmp/x/Backups/Kitab.B03")
        #expect(BackupFiles.nextSlot(for: doc, keeping: 0, folder: nil) == nil)
    }

    @Test func backupsFillThenReplaceTheOldest() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = dir.appendingPathComponent("Kitab.inp")
        // Nothing to keep before the first save.
        #expect(try BackupFiles.keep(doc, keeping: 2, folder: nil) == nil)
        try Data("one".utf8).write(to: doc)
        let first = try BackupFiles.keep(doc, keeping: 2, folder: nil)
        #expect(first?.lastPathComponent == "Kitab.B01")
        try Data("two".utf8).write(to: doc)
        #expect(try BackupFiles.keep(doc, keeping: 2, folder: nil)?.lastPathComponent == "Kitab.B02")
        // Both taken: the one changed longest ago (B01) is replaced.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)],
                                              ofItemAtPath: dir.appendingPathComponent("Kitab.B01").path)
        try Data("three".utf8).write(to: doc)
        #expect(try BackupFiles.keep(doc, keeping: 2, folder: nil)?.lastPathComponent == "Kitab.B01")
        #expect(try Data(contentsOf: dir.appendingPathComponent("Kitab.B01")) == Data("three".utf8))
        #expect(try Data(contentsOf: dir.appendingPathComponent("Kitab.B02")) == Data("two".utf8))
        // Keeping none writes nothing.
        #expect(try BackupFiles.keep(doc, keeping: 0, folder: nil) == nil)
    }

    @Test func backupsGoToTheBackupFolder() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = dir.appendingPathComponent("Kitab.inp")
        try Data("one".utf8).write(to: doc)
        let folder = dir.appendingPathComponent("Backups", isDirectory: true)   // made when needed
        let b = try BackupFiles.keep(doc, keeping: 1, folder: folder)
        #expect(b?.path == folder.appendingPathComponent("Kitab.B01").path)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Kitab.B01").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Kitab.B01").path))
    }

    /// A backup that can't be written throws, naming the backup file: the save must then not go ahead.
    @Test func failedBackupThrows() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = dir.appendingPathComponent("Kitab.inp")
        try Data("one".utf8).write(to: doc)
        // The "folder" is a file, so nothing can be written in it.
        let notAFolder = dir.appendingPathComponent("Backups")
        try Data().write(to: notAFolder)
        do {
            try BackupFiles.keep(doc, keeping: 1, folder: notAFolder)
            Issue.record("expected the backup to fail")
        } catch let e as BackupFiles.Failure {
            #expect(e.backup.lastPathComponent == "Kitab.B01")
        }
        #expect(try Data(contentsOf: doc) == Data("one".utf8))
    }

    @Test func autoSaveSavesOnlyChangedNamedDocuments() {
        typealias D = AutoSavePlan.Document
        #expect(AutoSavePlan.decide(D(edited: true, hasFile: true)) == .save)
        #expect(AutoSavePlan.decide(D(edited: false, hasFile: true)) == .unchanged)
        #expect(AutoSavePlan.decide(D(edited: false, hasFile: false)) == .unchanged)
        #expect(AutoSavePlan.decide(D(edited: true, hasFile: false)) == .untitled)
        #expect(AutoSavePlan.decide(D(edited: true, hasFile: true, readOnly: true)) == .readOnly)
        #expect(AutoSavePlan.decide(D(edited: true, hasFile: true, asksFirst: true)) == .asksFirst)
    }

    @Test func autoSaveRunsNeverOverlap() {
        var gate = AutoSavePlan.Gate()
        let first = gate.begin()
        let duringRun = gate.begin()      // a tick during a run is skipped
        gate.end()
        let afterRun = gate.begin()
        #expect(first && !duringRun && afterRun)
    }

    /// The check before Print and Save as PDF: Windows paths are missing; a file on this Mac is up to date,
    /// modified or unreadable.
    @Test func picturesNeedingAttention() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        var f = try ComposerTests.load(url)
        let link = try #require(PictureLinkCheck.linkedPictures(f).first)
        #expect(PictureLinkCheck.state(link, in: f) == .missing)
        #expect(PictureLinkCheck.needingAttention(f).contains { $0.name == link.name })

        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("A025.png")
        try Self.onePixelPNG(red: true).write(to: png)
        let prepared = try #require(PictureFiles.prepare(try Data(contentsOf: png)))
        f.replacePicture(group: link.group, object: link.object, with: prepared.bytes, metafile: prepared.metafile,
                         natural: prepared.natural, path: png.path)
        let relinked = try #require(f.main.pictureLinks.first { $0.group == link.group && $0.object == link.object })
        #expect(PictureLinkCheck.state(relinked, in: f) == .upToDate)
        #expect(!PictureLinkCheck.needingAttention(f).contains { $0.group == link.group && $0.object == link.object })

        try Self.onePixelPNG(red: false).write(to: png)
        #expect(PictureLinkCheck.state(relinked, in: f) == .modified)
        try Data("not a picture".utf8).write(to: png)
        #expect(PictureLinkCheck.state(relinked, in: f) == .unreadable)
        try FileManager.default.removeItem(at: png)
        #expect(PictureLinkCheck.state(relinked, in: f) == .missing)
    }

    /// Collect for Output: the copy's links point into the folder; the document it came from is unchanged.
    @Test func collectMakesACopy() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let f = try ComposerTests.load(url)
        let before = f.main.pictureLinks
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = OutputCollection.plan(f, folder: folder)
        // The original keeps its Windows paths.
        #expect(f.main.pictureLinks.map(\.path) == before.map(\.path))
        #expect(plan.files.count == 2 && plan.written == 2 && plan.copied == 0)
        #expect(Set(plan.files.map { $0.name.lowercased() }).count == plan.files.count)
        let reread = try InpFile(bytes: try plan.copy.bytes())
        let after = reread.main.pictureLinks
        #expect(after.map(\.name) == before.map(\.name))
        for l in after {
            let path = try #require(l.path)
            #expect(path.hasPrefix(folder.path + "/"))
            #expect(plan.files.contains { folder.appendingPathComponent($0.name).path == path })
            #expect(reread.pictureData(named: l.name) == f.pictureData(named: l.name))
        }
        // Nothing else in the copy changed.
        #expect(reread.main.textUnits == f.main.textUnits)
        // Once the files are written, the copy's pictures are up to date: printing it asks nothing.
        for p in plan.files { try p.data.write(to: folder.appendingPathComponent(p.name)) }
        #expect(PictureLinkCheck.needingAttention(reread).isEmpty)
    }

    /// A bitmap kept in the document is written as a .bmp file; that file counts as the same picture.
    @Test func collectedBitmapIsUpToDate() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        let f = try ComposerTests.load(url)
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = OutputCollection.plan(f, folder: folder)
        #expect(plan.files.contains { $0.name.hasSuffix(".bmp") })
        for p in plan.files { try p.data.write(to: folder.appendingPathComponent(p.name)) }
        #expect(PictureLinkCheck.needingAttention(plan.copy).isEmpty)
        #expect(!PictureLinkCheck.needingAttention(f).isEmpty)     // the original's Windows paths are missing
    }

    /// A 1×1 PNG, red or blue.
    static func onePixelPNG(red: Bool) -> Data {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red ? CGColor(red: 1, green: 0, blue: 0, alpha: 1) : CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let image = ctx.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }
}
