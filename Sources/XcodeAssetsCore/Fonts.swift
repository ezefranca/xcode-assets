import Foundation
#if canImport(CoreText)
import CoreText
#endif

enum Fonts {
    /// The names code uses for a font: its PostScript name, its full name and its family. They are in the file, not in its name.
    static func names(of url: URL) -> [String] {
        #if canImport(CoreText)
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return [] }
        var names: Set<String> = []
        for descriptor in descriptors {
            for attribute in [kCTFontNameAttribute, kCTFontDisplayNameAttribute, kCTFontFamilyNameAttribute] {
                if let name = CTFontDescriptorCopyAttribute(descriptor, attribute) as? String, !name.isEmpty { names.insert(name) }
            }
        }
        return names.sorted()
        #else
        return []
        #endif
    }
}
