import Foundation

/// Counts a line's words by direction, skipping what the preview skips: code, math, addresses and tags.
struct SourceWordCounter {
    let units: [unichar]
    var position: Int
    let end: Int
    let separator: unichar?
    private(set) var tally = DirectionTally()
    private(set) var mark: TextDirection?
    private var isWordCounted = false
    /// Closers already looked for and not found. Without this, a line of unclosed `](` takes quadratic time.
    private var missingClosers: Set<String> = []

    init(units: [unichar], position: Int, end: Int, separator: unichar?) {
        self.units = units
        self.position = position
        self.end = end
        self.separator = separator
    }

    mutating func count() {
        while position < end {
            let unit = units[position]
            if unit == 0x20 || unit == 9 || unit == 0xA0 || unit == separator {
                isWordCounted = false
                position += 1
            } else if !skip(unit) {
                readLetter()
            }
        }
    }

    /// Skips the construct that starts at `position`. Returns `false` when there is none.
    private mutating func skip(_ unit: unichar) -> Bool {
        switch unit {
        case 0x60: // inline code
            skipPast("`", from: position + 1)
        case 0x26: // &
            readEntity()
        case 0x24 where next == 0x24: // $$
            skipPast("$$", from: position + 2)
        case 0x5C where next == 0x28: // \(
            skipPast("\\)", from: position + 2)
        case 0x5C where next == 0x5B: // \[
            skipPast("\\]", from: position + 2)
        case 0x5D where next == 0x28: // ](address)
            skipPast(")", from: position + 2)
        case 0x21 where next == 0x5B: // ![alt]: an image's alt text isn't shown as words
            skipPast("]", from: position + 2)
        case 0x3C where isTagStart(next): // <tag>
            skipPast(">", from: position + 1)
        case 0x68, 0x77 where !isWordCounted: // h, w
            skipAddress()
        default:
            false
        }
    }

    private var next: unichar {
        position + 1 < end ? units[position + 1] : 0
    }

    private func isTagStart(_ unit: unichar) -> Bool {
        (0x41 ... 0x5A).contains(unit) || (0x61 ... 0x7A).contains(unit) || unit == 0x2F || unit == 0x21
    }

    private mutating func skipPast(_ text: String, from start: Int) -> Bool {
        guard !missingClosers.contains(text) else { return false }
        let closer = Array(text.utf16)
        var index = start
        while index + closer.count <= end {
            if units[index ..< index + closer.count].elementsEqual(closer) {
                position = index + closer.count
                return true
            }
            index += 1
        }
        missingClosers.insert(text)
        return false
    }

    private mutating func skipAddress() -> Bool {
        let rest = units[position ..< end]
        guard rest.starts(with: "http://".utf16) || rest.starts(with: "https://".utf16)
            || rest.starts(with: "www.".utf16)
        else { return false }
        while position < end, units[position] != 0x20, units[position] != 9, units[position] != separator {
            position += 1
        }
        return true
    }

    /// An entity's own letters (`&quot;`) are not text.
    private mutating func readEntity() -> Bool {
        let limit = min(position + 32, end)
        guard let semicolon = units[position ..< limit].firstIndex(of: 0x3B) else { return false }
        switch String(decoding: units[(position + 1) ..< semicolon], as: UTF16.self) {
        case "rlm": setMark(.rightToLeft)
        case "lrm": setMark(.leftToRight)
        case "nbsp": isWordCounted = false
        default: break
        }
        position = semicolon + 1
        return true
    }

    private mutating func readLetter() {
        var value = UInt32(units[position])
        var width = 1
        if (0xD800 ... 0xDBFF).contains(value), (0xDC00 ... 0xDFFF).contains(next) {
            value = 0x10000 + ((value - 0xD800) << 10) + (UInt32(next) - 0xDC00)
            width = 2
        }
        position += width
        switch value {
        case 0x200E: setMark(.leftToRight)
        case 0x200F: setMark(.rightToLeft)
        default:
            if !isWordCounted, let direction = Unicode.Scalar(value)?.letterDirection {
                tally.count(direction)
                isWordCounted = true
            }
        }
    }

    /// A mark counts only before the first word.
    private mutating func setMark(_ direction: TextDirection) {
        if tally.total == 0, mark == nil { mark = direction }
    }
}
