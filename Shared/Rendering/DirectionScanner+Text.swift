import Foundation

/// The words between tags: which ones count, and what is skipped.
extension DirectionScanner {
    mutating func readText() {
        repeat {
            let current = bytes[position]
            if isSpace(current) {
                isWordCounted = false
                position += 1
            } else if current == UInt8(ascii: "&") {
                readEntity()
            } else if current == UInt8(ascii: "\\") || current == UInt8(ascii: "$"), skipMath() {
                continue
            } else if !isWordCounted, skipURL() {
                continue
            } else if current < 0x80 {
                if isASCIILetter(current) { countWord(.leftToRight) }
                position += 1
            } else {
                readScalar()
            }
        } while position < bytes.count && bytes[position] != UInt8(ascii: "<")
    }

    private mutating func readScalar() {
        let lead = bytes[position]
        let length = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : 2
        var value = UInt32(lead) & (0x7F >> length)
        for offset in 1 ..< length {
            value = value << 6 | UInt32(byte(at: position + offset) & 0x3F)
        }
        position += length
        guard let scalar = Unicode.Scalar(value) else { return }
        switch value {
        case 0x200E: mark(.leftToRight)
        case 0x200F: mark(.rightToLeft)
        case 0xA0, 0x2000 ... 0x200A, 0x3000: isWordCounted = false
        default:
            if let direction = scalar.letterDirection { countWord(direction) }
        }
    }

    /// An entity's own letters (`&quot;`) are not text.
    private mutating func readEntity() {
        let limit = min(position + 32, bytes.count)
        guard let end = bytes[position ..< limit].firstIndex(of: UInt8(ascii: ";")) else {
            position += 1
            return
        }
        switch String(bytes: bytes[position + 1 ..< end], encoding: .utf8) {
        case "rlm": mark(.rightToLeft)
        case "lrm": mark(.leftToRight)
        case "nbsp": isWordCounted = false
        default: break
        }
        position = end + 1
    }

    /// Skips `\(…\)`, `\[…\]` and `$$…$$`, which MathJax draws left-to-right. A formula's `<` is escaped, so
    /// the closer is only looked for up to the next tag: a lone `$$` can't swallow the blocks after it.
    private mutating func skipMath() -> Bool {
        let next = byte(at: position + 1)
        let closer: String
        if bytes[position] == UInt8(ascii: "$"), next == UInt8(ascii: "$") {
            closer = "$$"
        } else if bytes[position] == UInt8(ascii: "\\"), next == UInt8(ascii: "(") {
            closer = "\\)"
        } else if bytes[position] == UInt8(ascii: "\\"), next == UInt8(ascii: "[") {
            closer = "\\]"
        } else {
            return false
        }
        guard position >= missingMathUntil[next, default: 0] else { return false }
        if position >= nextTag { nextTag = bytes[position...].firstIndex(of: UInt8(ascii: "<")) ?? bytes.count }
        guard let end = find(closer, from: position + 2, to: nextTag) else {
            missingMathUntil[next] = nextTag
            return false
        }
        position = end + 2
        return true
    }

    /// A link address is not prose, so it isn't counted.
    private mutating func skipURL() -> Bool {
        let current = bytes[position]
        guard current == UInt8(ascii: "h") || current == UInt8(ascii: "w"),
              starts(with: "http://", at: position) || starts(with: "https://", at: position)
              || starts(with: "www.", at: position)
        else { return false }
        while position < bytes.count, !isSpace(bytes[position]), bytes[position] != UInt8(ascii: "<") {
            position += 1
        }
        return true
    }
}
