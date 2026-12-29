import Foundation

/// One `SourceDirection.Line` per line of the note, kept current edit by edit.
struct SourceDirectionIndex {
    private(set) var lines: [SourceDirection.Line] = []
    private(set) var starts: [Int] = []
    /// The words of the whole note, code aside.
    private(set) var document = DirectionTally()

    mutating func rebuild(_ text: NSString) {
        self = SourceDirectionIndex()
        var state = SourceDirection.State()
        var location = 0
        while location < text.length {
            let line = Self.read(text, at: location, state: state)
            lines.append(line)
            starts.append(location)
            document.add(line.tally)
            state = line.after
            location += line.length
        }
    }

    /// Reads the edited lines again, and any below that the edit changed (a new fence changes all of them).
    /// Returns the lines it read.
    mutating func update(_ text: NSString, editedRange: NSRange, changeInLength delta: Int) -> Range<Int> {
        var first = max(line(at: editedRange.location) - 1, 0)
        // Whether line 1 opens front matter depends on a closing line further down.
        if first < SourceDirection.frontMatterLimit, text.hasPrefix("---") { first = 0 }
        let oldEditEnd = NSMaxRange(editedRange) - delta

        var location = first < starts.count ? starts[first] : 0
        var state = first > 0 ? lines[first - 1].after : SourceDirection.State()
        var read: [SourceDirection.Line] = []
        var readStarts: [Int] = []
        var old = first
        while location < text.length {
            if location >= NSMaxRange(editedRange) {
                while old < lines.count, starts[old] < location - delta {
                    old += 1
                }
                // A line that moved to or from the top is read again: only there does `---` open front matter.
                if old < lines.count, starts[old] == location - delta, starts[old] >= oldEditEnd,
                   (starts[old] == 0) == (location == 0),
                   state == (old > 0 ? lines[old - 1].after : SourceDirection.State()) {
                    break
                }
            }
            let line = Self.read(text, at: location, state: state)
            read.append(line)
            readStarts.append(location)
            state = line.after
            location += line.length
        }
        if location >= text.length { old = lines.count }

        var removed = DirectionTally()
        for line in lines[first ..< old] {
            removed.add(line.tally)
        }
        var added = DirectionTally()
        for line in read {
            added.add(line.tally)
        }
        document.remove(removed)
        document.add(added)
        lines.replaceSubrange(first ..< old, with: read)
        starts.replaceSubrange(first ..< old, with: readStarts)
        for number in (first + read.count) ..< starts.count {
            starts[number] += delta
        }
        return first ..< first + read.count
    }

    func tally(of range: Range<Int>) -> DirectionTally {
        var result = DirectionTally()
        for line in lines[range] {
            result.add(line.tally)
        }
        return result
    }

    func lineIndices(touching range: NSRange) -> Range<Int> {
        guard !lines.isEmpty else { return 0 ..< 0 }
        return line(at: range.location) ..< line(at: max(NSMaxRange(range) - 1, range.location)) + 1
    }

    /// The line that holds `location`, or the last line for the end of the text.
    private func line(at location: Int) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] > location {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return max(low - 1, 0)
    }

    // MARK: - Blocks

    func blockStart(of number: Int) -> Int {
        var number = number
        while number > 0, joinsPrevious(number) {
            number -= 1
        }
        return number
    }

    func blockEnd(of start: Int) -> Int {
        var end = start + 1
        while end < lines.count, joinsPrevious(end) {
            end += 1
        }
        return end
    }

    /// Whether the line is judged together with the one above. A blank line goes with the text before it, so the
    /// caret stays on that side when you press Return.
    private func joinsPrevious(_ number: Int) -> Bool {
        let line = lines[number]
        let previous = lines[number - 1]
        if line.kind == .blank {
            return previous.kind != .code && previous.kind != .separator
        }
        guard line.quoteDepth == previous.quoteDepth else { return false }
        switch line.kind {
        case .paragraph: return previous.kind == .paragraph
        case .row: return previous.kind == .row
        case .item, .continuation, .listGap: return [.item, .continuation, .listGap].contains(previous.kind)
        case .code, .blank, .heading, .separator: return false
        }
    }

    // MARK: - Reading

    private static func read(_ text: NSString, at location: Int, state: SourceDirection.State) -> SourceDirection.Line {
        let range = text.lineRange(for: NSRange(location: location, length: 0))
        var units = [unichar](repeating: 0, count: range.length)
        text.getCharacters(&units, range: range)
        return SourceDirection.read(units, isFirst: location == 0, state: state) {
            frontMatterLength(in: text) != nil
        }
    }

    /// The words of a piece of a line, such as a table cell.
    static func words(in text: String) -> SourceDirection.Line {
        SourceDirection.read(Array(text.utf16), isFirst: false, state: SourceDirection.State()) { false }
    }

    /// The length of the front matter that opens the note, or `nil` when there is none.
    static func frontMatterLength(in text: NSString) -> Int? {
        var location = 0
        for number in 0 ..< SourceDirection.frontMatterLimit {
            guard location < text.length else { return nil }
            let range = text.lineRange(for: NSRange(location: location, length: 0))
            // A long line is not a delimiter, and is not worth copying.
            let line = range.length < 16
                ? text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            if number == 0, line != "---" || text.character(at: 0) != 0x2D { return nil }
            if number > 0, line == "---" || line == "..." { return NSMaxRange(range) }
            location = NSMaxRange(range)
        }
        return nil
    }
}
