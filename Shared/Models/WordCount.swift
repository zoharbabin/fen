import Foundation

/// Counts whitespace-separated words. Scans unicode scalars, which is far cheaper than
/// splitting a `String` into `Character`s (grapheme breaking dominates on large notes).
public enum WordCount {
    public static func count(in text: String) -> Int {
        var words = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            let isSpace: Bool = scalar.value < 0x80
                ? (scalar.value == 0x20 || (scalar.value >= 0x09 && scalar.value <= 0x0D))
                : scalar.properties.isWhitespace
            if isSpace {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return words
    }
}
