import CoreText
import Foundation

/// Chooses a Mac font for each InPage font name. A font with the same name installed on the Mac wins; otherwise
/// Nastaliq faces fall back to Noto Nastaliq Urdu (ships with macOS), Naskh/Arabic faces to a Naskh face, and Latin
/// faces to a system face. InPage's own fonts are never read from its files.
public final class FontMapper {
    public static let shared = FontMapper()
    private var cache: [String: String] = [:]
    private let lock = NSLock()

    public static let nastaliq = "Noto Nastaliq Urdu"
    /// Naskh fonts for Arabic-named fonts that aren't installed. DecoType Naskh first: its widths agree best with
    /// InPage's stored lines (it doesn't join the Urdu ہ, see `urduNaskhCandidates`).
    public static let naskhCandidates = ["DecoType Naskh", "Geeza Pro", "Al Nile"]
    /// Naskh fonts that join every Urdu letter (ہ ھ ے), for the Story Editor's view of Nastaliq text.
    public static let urduNaskhCandidates = ["Geeza Pro", "Damascus", "Times New Roman"]

    public static func isInstalled(_ family: String) -> Bool { installed(family) }

    static func installed(_ family: String) -> Bool {
        let d = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        return !(CTFontDescriptorCreateMatchingFontDescriptors(d, nil) as? [CTFontDescriptor] ?? []).isEmpty
    }

    public static func isNastaliqName(_ n: String) -> Bool {
        let l = n.lowercased()
        return ["nastaliq", "nastaleeq", "noori", "jameel", "faiz", "inpage", "alvi", "mehr"].contains { l.contains($0) }
    }

    public static func isArabicName(_ n: String) -> Bool {
        let l = n.lowercased()
        return ["naskh", "arab", "rouqa", "ruqaa", "kufi", "thuluth", "aadil", "urdu", "nafees"].contains { l.contains($0) }
    }

    /// The Mac font family to use for an InPage font name.
    public func family(for name: String, urdu: Bool) -> String {
        let key = "\(name)|\(urdu)"
        lock.lock()
        let hit = cache[key]
        lock.unlock()
        if let hit { return hit }
        // Font lookups may wait on the system's font service: done outside the lock, so other threads don't queue.
        var result: String
        if !name.isEmpty && FontMapper.installed(name) {
            result = name
        } else if urdu || FontMapper.isNastaliqName(name) {
            result = FontMapper.isNastaliqName(name) || name.isEmpty || !FontMapper.isArabicName(name)
                ? FontMapper.nastaliq
                : (FontMapper.naskhCandidates.first(where: FontMapper.installed) ?? FontMapper.nastaliq)
        } else {
            result = "Helvetica Neue"
        }
        lock.lock()
        cache[key] = result
        lock.unlock()
        return result
    }

    public func font(for name: String, urdu: Bool, size: Double, bold: Bool = false, italic: Bool = false,
                     widthPermille: Double = 1000) -> CTFont {
        var traits: UInt32 = 0
        if bold { traits |= CTFontSymbolicTraits.traitBold.rawValue }
        if italic { traits |= CTFontSymbolicTraits.traitItalic.rawValue }
        var attrs: [CFString: Any] = [kCTFontFamilyNameAttribute: family(for: name, urdu: urdu)]
        if traits != 0 { attrs[kCTFontTraitsAttribute] = [kCTFontSymbolicTrait: traits] }
        let d = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
        if widthPermille == 1000 { return CTFontCreateWithFontDescriptor(d, size, nil) }
        var m = CGAffineTransform(scaleX: widthPermille / 1000, y: 1)
        return CTFontCreateWithFontDescriptor(d, size, &m)
    }
}

/// True for characters that are written right to left (Arabic-script blocks).
public func isArabicScript(_ u: UInt16) -> Bool {
    (0x0600...0x06FF).contains(u) || (0x0750...0x077F).contains(u) || (0xFB50...0xFDFF).contains(u)
        || (0xFE70...0xFEFF).contains(u) || (0x08A0...0x08FF).contains(u)
}
