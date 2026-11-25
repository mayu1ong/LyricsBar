import AppKit
import SwiftUI
import LyricsCore

enum StatusFont {
    static let doubleLineSize: CGFloat = 9

    static func nsFont(family: String, size: CGFloat) -> NSFont {
        if !family.isEmpty,
           let f = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            return f
        }
        return .systemFont(ofSize: size)
    }

    static func textWidth(_ s: String, _ font: NSFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width)
    }
}

extension Font {
    init(_ ns: NSFont) { self.init(ns as CTFont) }
}
