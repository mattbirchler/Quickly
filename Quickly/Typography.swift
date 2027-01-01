import AppKit
import CoreText
import SwiftUI

/// Both variable faces are private to Quickly. WebKit runs in a separate
/// process and gets the same files through the local panel scheme.
enum InstrumentSans {
    static let faces = ["InstrumentSans", "InstrumentSans-Italic"]

    static func register() {
        for face in faces + ["ChakraPetch-SemiBold"] {
            guard let url = Bundle.main.url(forResource: face, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func fontData(for path: String) -> Data? {
        guard let face = faces.first(where: { path == ".quickly/" + $0 + ".ttf" }),
              let url = Bundle.main.url(forResource: face, withExtension: "ttf") else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}

extension NSFont {
    static func instrument(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let face: String = switch weight {
        case .medium: "Medium"
        case .semibold: "SemiBold"
        case .bold, .heavy, .black: "Bold"
        default: "Regular"
        }
        return NSFont(name: "InstrumentSans-" + face, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }
}

extension Font {
    /// Dict's label face, for small capitals: section titles and sidebar headings.
    static func label(size: CGFloat) -> Font {
        Font(NSFont(name: "ChakraPetch-SemiBold", size: size) ?? .instrument(ofSize: size, weight: .semibold))
    }

    static func instrument(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(NSFont.instrument(ofSize: size, weight: weight))
    }
}
