import Foundation
import Highlightr
#if canImport(AppKit)
    import AppKit

#else
    import UIKit

#endif

extension EditorDirectionStyler {
    /// Keeps right-to-left text in one font run. The editor font has no Hebrew or Arabic, so the system switches to
    /// a fallback font at every word and back at every space. A short Hebrew note then has thousands of font runs,
    /// and `NSLayoutManager` lays all of them out again on each resize. Here the spaces, punctuation and line
    /// breaks between right-to-left words take the fallback font too. Left-to-right letters and digits keep the
    /// editor font.
    ///
    /// Returns the range it changed, if any.
    func joinFallbackFonts(in line: NSRange, text: NSString, storage: NSTextStorage) -> NSRange? {
        var changed: NSRange?
        var start = line.location
        var sample: NSRange?
        func close(at end: Int) {
            if let letter = sample,
               let range = fallBack(NSRange(location: start, length: end - start), sample: letter, text, storage) {
                changed = changed.map { NSUnionRange($0, range) } ?? range
            }
            sample = nil
        }
        var location = line.location
        while location < NSMaxRange(line) {
            let unit = text.character(at: location)
            let width = UTF16.isLeadSurrogate(unit) && location + 1 < NSMaxRange(line) ? 2 : 1
            let value = width == 2
                ? UTF16.decode(UTF16.EncodedScalar([unit, text.character(at: location + 1)])).value
                : UInt32(unit)
            let direction = Unicode.Scalar(value)?.letterDirection
            if direction == .leftToRight || (0x30 ... 0x39).contains(value) {
                close(at: location)
                start = location + width
            } else if direction == .rightToLeft, sample == nil {
                sample = NSRange(location: location, length: width)
            }
            location += width
        }
        close(at: NSMaxRange(line))
        return changed
    }

    /// Gives `range` the font the system would pick for the letter at `sample`, keeping each run's size and weight.
    private func fallBack(_ range: NSRange, sample: NSRange, _ text: NSString, _ storage: NSTextStorage) -> NSRange? {
        let letter = text.substring(with: sample) as CFString
        var changes: [(NSRange, PlatformFont)] = []
        storage.enumerateAttribute(.font, in: range) { value, run, _ in
            guard let font = value as? PlatformFont else { return }
            let fallback = CTFontCreateForString(font as CTFont, letter, CFRange(location: 0, length: sample.length))
                as PlatformFont
            if fallback.fontName != font.fontName { changes.append((run, fallback)) }
        }
        for (run, font) in changes {
            storage.addAttribute(.font, value: font, range: run)
        }
        return changes.isEmpty ? nil : range
    }
}

#if canImport(AppKit)
    extension NSTextView {
        /// The font you chose. `font` is the first character's, which is a fallback when the note starts in Hebrew.
        var editorFont: PlatformFont? {
            (textStorage as NSTextStorage? as? CodeAttributedString)?.highlightr.theme.codeFont ?? font
        }
    }
#else
    extension UITextView {
        /// The font you chose. `font` is the first character's, which is a fallback when the note starts in Hebrew.
        var editorFont: PlatformFont? {
            (textStorage as NSTextStorage? as? CodeAttributedString)?.highlightr.theme.codeFont ?? font
        }
    }
#endif
