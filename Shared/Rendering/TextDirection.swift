import Foundation

/// The base direction of a block of text.
enum TextDirection: String {
    case leftToRight = "ltr"
    case rightToLeft = "rtl"
}

/// What you choose: let each block follow its own text, or force one direction on all of them (issue #285).
public enum TextDirectionMode: String, Sendable, CaseIterable {
    case auto
    case rightToLeft = "rtl"
    case leftToRight = "ltr"

    var forced: TextDirection? {
        switch self {
        case .auto: nil
        case .rightToLeft: .rightToLeft
        case .leftToRight: .leftToRight
        }
    }
}

/// Counts words by the direction of their first letter. A block is right-to-left when more than 40% of its
/// words are, the threshold Google's Closure library uses. The first letter alone gets a Hebrew sentence wrong
/// when it starts with a product name, and counting letters gets it wrong around a long English term.
struct DirectionTally: Equatable {
    private(set) var rightToLeft = 0
    private(set) var total = 0

    var direction: TextDirection? {
        guard total > 0 else { return nil }
        return rightToLeft * 5 > total * 2 ? .rightToLeft : .leftToRight
    }

    mutating func count(_ direction: TextDirection) {
        total += 1
        if direction == .rightToLeft { rightToLeft += 1 }
    }

    mutating func add(_ other: DirectionTally) {
        total += other.total
        rightToLeft += other.rightToLeft
    }

    mutating func remove(_ other: DirectionTally) {
        total -= other.total
        rightToLeft -= other.rightToLeft
    }
}

extension Unicode.Scalar {
    /// The direction of a letter, or `nil` for anything that isn't one: digits, punctuation, marks and spaces.
    var letterDirection: TextDirection? {
        switch value {
        case 0x41 ... 0x5A, 0x61 ... 0x7A: return .leftToRight
        case 0 ..< 0xAA: return nil
        case 0x05D0 ... 0x05EA, 0x0621 ... 0x064A: return .rightToLeft
        default: break
        }
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return isInRightToLeftBlock ? .rightToLeft : .leftToRight
        default:
            return nil
        }
    }

    private var isInRightToLeftBlock: Bool {
        switch value {
        case 0x0590 ... 0x08FF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFC, 0x10800 ... 0x10FFF, 0x1E800 ... 0x1EFFF: true
        default: false
        }
    }
}

extension TextDirection {
    /// A cheap test on UTF-8 lead bytes: `false` means the text has no right-to-left letter and no right-to-left
    /// mark, so there is nothing to judge. It may say `true` for a few neighboring characters, which only costs
    /// a full pass.
    static func mayContainRightToLeft(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { bytes in
            let count = bytes.count
            func byte(_ index: Int) -> UInt8 {
                index < count ? bytes[index] : 0
            }
            for index in 0 ..< count {
                let lead = bytes[index]
                // Everything below is plain ASCII or a left-to-right script, except the `&` of `&rlm;`.
                if lead < 0xD6, lead != UInt8(ascii: "&") { continue }
                switch lead {
                case 0xD6 ... 0xDF: return true
                case 0xE0 where (0xA0 ... 0xA3).contains(byte(index + 1)): return true
                case 0xE2 where byte(index + 1) == 0x80 && byte(index + 2) == 0x8F: return true
                case 0xEF where (0xAC ... 0xBB).contains(byte(index + 1)): return true
                case 0xF0 where (byte(index + 1) == 0x90 || byte(index + 1) == 0x9E) && byte(index + 2) >= 0xA0:
                    return true
                case UInt8(ascii: "&")
                    where byte(index + 1) == UInt8(ascii: "r") && byte(index + 2) == UInt8(ascii: "l")
                    && byte(index + 3) == UInt8(ascii: "m") && byte(index + 4) == UInt8(ascii: ";"):
                    return true
                default: continue
                }
            }
            return false
        }
    }
}
