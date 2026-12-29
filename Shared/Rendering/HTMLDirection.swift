import Foundation

/// Adds `dir` attributes to rendered HTML so right-to-left text lays out correctly (issue #285).
///
/// It's markup rather than CSS or JavaScript so that export, PDF, print, Quick Look and rich-text copy carry
/// the same result as the preview. An attribute is written only where a block differs from its container, and
/// the page itself stays left-to-right, so a document with no right-to-left text comes out unchanged.
enum HTMLDirection {
    private struct Insertion {
        let offset: Int
        let text: String
    }

    static func annotate(_ html: String, mode: TextDirectionMode) -> String {
        guard mode == .rightToLeft || TextDirection.mayContainRightToLeft(html) else { return html }

        let bytes = Array(html.utf8)
        var scanner = DirectionScanner(bytes: bytes)
        scanner.scan()
        let insertions = insertions(for: scanner.blocks, in: bytes, forced: mode.forced)
        guard !insertions.isEmpty else { return html }
        return splice(insertions, into: bytes)
    }

    private static func insertions(
        for blocks: [DirectionScanner.Block],
        in bytes: [UInt8],
        forced: TextDirection?
    ) -> [Insertion] {
        let document = forced ?? blocks[0].words.direction ?? .leftToRight
        var boxes = [TextDirection](repeating: .leftToRight, count: blocks.count)
        // Inside an element you gave a `dir` yourself, Fen changes nothing.
        var isAuthored = [Bool](repeating: false, count: blocks.count)
        var insertions: [Insertion] = []

        for index in blocks.indices.dropFirst() {
            let block = blocks[index]
            let inherited = boxes[block.parent]
            if isAuthored[block.parent] || block.authorDirection != nil {
                isAuthored[index] = true
                boxes[index] = block.authorDirection ?? inherited
                continue
            }
            let box: TextDirection = switch block.role {
            case .code: .leftToRight
            case .item: inherited
            case .heading: block.mark ?? document
            case .own: block.mark ?? forced ?? block.words.direction ?? document
            }
            boxes[index] = box
            if box != inherited {
                insertions.append(Insertion(offset: block.attributeOffset, text: " dir=\"\(box.rawValue)\""))
            }
            for (number, run) in block.runs.enumerated() {
                let text = (number == 0 ? block.mark : nil) ?? forced ?? run.words.direction ?? box
                if text != box { insertions += span(text, around: run, in: bytes) }
            }
        }
        return insertions
    }

    /// The spaces at either end stay outside, or they would move to the far side of the text.
    private static func span(
        _ direction: TextDirection,
        around run: DirectionScanner.Run,
        in bytes: [UInt8]
    ) -> [Insertion] {
        var start = run.start
        var end = run.end
        while start < end, bytes[start] == 0x20 || bytes[start] == 0x0A {
            start += 1
        }
        while end > start, bytes[end - 1] == 0x20 || bytes[end - 1] == 0x0A {
            end -= 1
        }
        return [
            Insertion(offset: start, text: "<span dir=\"\(direction.rawValue)\">"),
            Insertion(offset: end, text: "</span>"),
        ]
    }

    private static func splice(_ insertions: [Insertion], into bytes: [UInt8]) -> String {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count + insertions.count * 18)
        var cursor = 0
        // Offsets are distinct in well-formed HTML; the index keeps equal ones in the order they were added.
        let ordered = insertions.enumerated().sorted {
            ($0.element.offset, $0.offset) < ($1.element.offset, $1.offset)
        }
        for (_, insertion) in ordered {
            result += bytes[cursor ..< insertion.offset]
            result += insertion.text.utf8
            cursor = insertion.offset
        }
        result += bytes[cursor...]
        return String(bytes: result, encoding: .utf8) ?? String(bytes: bytes, encoding: .utf8) ?? ""
    }
}
