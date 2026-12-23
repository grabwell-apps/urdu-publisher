import Foundation

/// An .inp file: its container and its parsed main part. Every other part (DocumentInfo, PPicts…, unknown parts)
/// is kept as it is, which is also what InPage does when it saves.
public struct InpFile: Equatable {
    public var container: CompoundFile
    public var main: MainPart
    /// Name the main part had when opened. Saving always writes `InPage300`, like InPage.
    public private(set) var openedMainName: String

    public static let oldHeader = Array("This is an InPage Document.".utf8) + [0x1A, 0x0A, 0x0A, 0x0A, 0x0A]

    public init(bytes: [UInt8]) throws {
        if bytes.count > 32 && Array(bytes[0..<32]) == InpFile.oldHeader {
            // A very old file: no container, the main part follows the 32-byte text.
            main = try MainPart(bytes: Array(bytes[32...]))
            container = CompoundFile(parts: [])
            openedMainName = ""
            return
        }
        let c = try CompoundFile(bytes: bytes)
        // InPage looks for InPage100 first, then InPage300.
        guard let name = ["InPage100", "InPage300"].first(where: { c[$0] != nil }) else {
            throw InpError.noMainPart
        }
        container = c
        openedMainName = name
        main = try MainPart(bytes: c[name]!)
    }

    /// A document made in memory (a new document): saving writes it as `InPage300`.
    init(container: CompoundFile, main: MainPart, openedMainName: String = "InPage300") {
        self.container = container; self.main = main; self.openedMainName = openedMainName
    }

    public init(contentsOf url: URL) throws {
        try self.init(bytes: [UInt8](try Data(contentsOf: url)))
    }

    /// The file as InPage would save it: main part as `InPage300`, any `InPage100` removed, `DocumentInfo` present.
    public func bytes() throws -> [UInt8] {
        var c = container
        c["InPage100"] = nil
        c["InPage300"] = main.bytes()
        if c["DocumentInfo"] == nil { c["DocumentInfo"] = DocumentInfo().bytes }
        return try c.bytes()
    }

    /// The main part rewritten from the model (for checks against the original part).
    public var mainBytes: [UInt8] { main.bytes() }

    public func write(to url: URL) throws {
        try Data(try bytes()).write(to: url, options: .atomic)
    }

    public var documentInfo: DocumentInfo {
        get { DocumentInfo(bytes: container["DocumentInfo"] ?? []) }
        set { container["DocumentInfo"] = newValue.bytes }
    }

    /// Picture data for a picture object's record 0x0500 name (`*PPicts<id>` → part `PPicts<id>`).
    public func pictureData(named name: String) -> [UInt8]? {
        let part = name.hasPrefix("*") ? String(name.dropFirst()) : name
        return container[part]
    }
}

/// The 1,316-byte `DocumentInfo` part: the Summary fields.
public struct DocumentInfo: Equatable {
    public static let size = 0x524
    public static let fieldNames = ["Title", "Author", "Company", "Keywords", "Template"]
    public var raw: [UInt8]

    public init(bytes: [UInt8] = []) {
        raw = Array(bytes.prefix(DocumentInfo.size))
        raw += [UInt8](repeating: 0, count: DocumentInfo.size - raw.count)
    }

    public var bytes: [UInt8] { raw }

    /// Field i (0 Title, 1 Author, 2 Company, 3 Keywords, 4 Template): 8-bit text in 256 bytes.
    public subscript(field i: Int) -> String {
        get {
            let slice = raw[(256 * i)..<(256 * i + 256)]
            let text = slice.prefix { $0 != 0 }
            return String(decoding: text, as: UTF8.self)
        }
        set {
            var b = Array(newValue.utf8.prefix(255))
            b += [UInt8](repeating: 0, count: 256 - b.count)
            raw.replaceSubrange((256 * i)..<(256 * i + 256), with: b)
        }
    }
}
