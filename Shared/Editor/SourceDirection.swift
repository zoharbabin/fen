import Foundation

/// Reads one line of Markdown source for the editor's writing direction (issue #285): what kind of line it is,
/// and which way its words go. It follows the preview's rule (`DirectionScanner`), but works on source, one line
/// at a time, so an edit only re-reads the lines it changed.
enum SourceDirection {
    enum Kind: Equatable {
        /// Fenced or indented code, display math and front matter. Always left-to-right.
        case code
        case blank
        /// A blank line between two items of a list.
        case listGap
        case paragraph
        case heading
        case item
        /// An indented or lazy line that belongs to the item above it.
        case continuation
        case row
        /// A horizontal rule or a setext underline.
        case separator
    }

    /// A construct that spans lines.
    enum Block: Equatable {
        case body
        case frontMatter
        case fence(unit: unichar, count: Int, quoteDepth: Int)
        case math
    }

    /// What the lines above leave open.
    struct State: Equatable {
        var block = Block.body
        var isInList = false
        /// Whether an indented line here is a code block: the line above is blank or indented code.
        var allowsIndentedCode = true
    }

    struct Line: Equatable {
        var length: Int
        var kind: Kind
        var quoteDepth = 0
        /// Where the text starts, after `>`, `#` and list markers.
        var content = 0
        var tally = DirectionTally()
        var mark: TextDirection?
        var after = State()
    }

    /// Front matter is only looked for when it closes within this many lines.
    static let frontMatterLimit = 100

    /// `units` is the line with its line break. `closesFrontMatter` is asked only for a first line of `---`.
    static func read(
        _ units: [unichar], isFirst: Bool, state: State, closesFrontMatter: () -> Bool
    ) -> Line {
        var reader = LineReader(units: units, state: state)
        return reader.read(isFirst: isFirst, closesFrontMatter: closesFrontMatter)
    }
}

private struct LineReader {
    private let units: [unichar]
    private let end: Int
    private var state: SourceDirection.State
    private var position = 0
    private var quoteDepth = 0

    init(units: [unichar], state: SourceDirection.State) {
        self.units = units
        var end = units.count
        while end > 0, units[end - 1] == 10 || units[end - 1] == 13 {
            end -= 1
        }
        self.end = end
        self.state = state
    }

    mutating func read(isFirst: Bool, closesFrontMatter: () -> Bool) -> SourceDirection.Line {
        if let line = readInsideBlock() { return line }
        if isFirst, isExactly("---"), closesFrontMatter() {
            state.block = .frontMatter
            return line(.code)
        }
        while skipQuoteMarker() {
            quoteDepth += 1
        }
        var result = readBlockStart()
        result.quoteDepth = quoteDepth
        return result
    }

    /// A line inside front matter, a fence or display math.
    private mutating func readInsideBlock() -> SourceDirection.Line? {
        switch state.block {
        case .body:
            return nil
        case .frontMatter:
            skipSpaces()
            if isExactly("---", from: position) || isExactly("...", from: position) { state.block = .body }
        case let .fence(unit, opening, depth):
            var found = 0
            while found < depth, skipQuoteMarker() {
                found += 1
            }
            // A fence inside a quote ends where the quote ends.
            if found < depth {
                state.block = .body
                position = 0
                return nil
            }
            skipSpaces()
            let run = count(of: unit, at: position)
            if run >= opening, isBlank(from: position + run) { state.block = .body }
        case .math:
            // Display math holds no blank line, so a lone `$$` can't turn the rest of the note left-to-right.
            if isBlank(from: 0) {
                state.block = .body
                return nil
            }
            if ends(with: "$$") { state.block = .body }
        }
        return line(.code)
    }

    private mutating func readBlockStart() -> SourceDirection.Line {
        let indent = skipSpaces()
        if position >= end {
            state.allowsIndentedCode = true
            return line(state.isInList ? .listGap : .blank)
        }
        let followsBlank = state.allowsIndentedCode
        if indent >= 4, followsBlank, !state.isInList { return line(.code) }
        if let fence = fenceStart() { return fence }
        state.allowsIndentedCode = false
        if opensDisplayMath() { return line(.code) }
        if isSeparator() {
            state.isInList = false
            return line(.separator)
        }
        if skipHeadingMarker() {
            state.isInList = false
            return words(.heading)
        }
        if skipListMarker() {
            state.isInList = true
            if position < end, let fence = fenceStart() { return fence }
            return words(.item)
        }
        if units[position] == 0x7C { // |
            state.isInList = false
            return words(.row, separator: 0x7C)
        }
        if state.isInList, indent >= 2 || !followsBlank { return words(.continuation) }
        state.isInList = false
        return words(.paragraph)
    }

    /// Whether the line is display math, or opens it. `$$x$$ and more` is a paragraph with a formula in it.
    private mutating func opensDisplayMath() -> Bool {
        guard starts(with: "$$", at: position) else { return false }
        guard let closer = find("$$", from: position + 2) else {
            state.block = .math
            return true
        }
        return isBlank(from: closer + 2)
    }

    // MARK: - Markers

    private mutating func skipQuoteMarker() -> Bool {
        var index = position
        while index < end, index - position < 3, units[index] == 0x20 {
            index += 1
        }
        guard index < end, units[index] == 0x3E else { return false } // >
        index += 1
        if index < end, units[index] == 0x20 { index += 1 }
        position = index
        return true
    }

    @discardableResult
    private mutating func skipSpaces() -> Int {
        var columns = 0
        while position < end, units[position] == 0x20 || units[position] == 9 {
            columns += units[position] == 9 ? 4 : 1
            position += 1
        }
        return columns
    }

    private mutating func fenceStart() -> SourceDirection.Line? {
        let unit = units[position]
        guard unit == 0x60 || unit == 0x7E else { return nil } // ` or ~
        let run = count(of: unit, at: position)
        guard run >= 3 else { return nil }
        // A backtick fence's info string has no backtick, or the line is inline code.
        if unit == 0x60, units[(position + run) ..< end].contains(unit) { return nil }
        state.block = .fence(unit: unit, count: run, quoteDepth: quoteDepth)
        return line(.code)
    }

    private func isSeparator() -> Bool {
        let unit = units[position]
        guard unit == 0x2D || unit == 0x2A || unit == 0x5F || unit == 0x3D else { return false } // - * _ =
        var found = 0
        for index in position ..< end {
            if units[index] == unit {
                found += 1
            } else if units[index] != 0x20 {
                return false
            }
        }
        return found >= 3
    }

    private mutating func skipHeadingMarker() -> Bool {
        let run = count(of: 0x23, at: position) // #
        guard (1 ... 6).contains(run), position + run >= end || units[position + run] == 0x20 else { return false }
        position += run
        skipSpaces()
        return true
    }

    private mutating func skipListMarker() -> Bool {
        var index = position
        if units[index] == 0x2D || units[index] == 0x2A || units[index] == 0x2B { // - * +
            index += 1
        } else {
            while index < end, index - position < 9, (0x30 ... 0x39).contains(units[index]) {
                index += 1
            }
            guard index > position, index < end, units[index] == 0x2E || units[index] == 0x29 else { return false }
            index += 1
        }
        guard index >= end || units[index] == 0x20 || units[index] == 9 else { return false }
        position = index
        skipSpaces()
        // A task box is a marker too. Its "x" is not a word.
        if position + 2 < end, units[position] == 0x5B, units[position + 2] == 0x5D,
           [0x20, 0x78, 0x58].contains(units[position + 1]) {
            position += 3
            skipSpaces()
        }
        return true
    }

    // MARK: - Words

    private mutating func words(_ kind: SourceDirection.Kind, separator: unichar? = nil) -> SourceDirection.Line {
        var result = line(kind)
        result.content = position
        var counter = SourceWordCounter(units: units, position: position, end: end, separator: separator)
        counter.count()
        result.tally = counter.tally
        result.mark = counter.mark
        return result
    }

    private func line(_ kind: SourceDirection.Kind) -> SourceDirection.Line {
        SourceDirection.Line(length: units.count, kind: kind, after: state)
    }

    // MARK: - Matching

    private func count(of unit: unichar, at index: Int) -> Int {
        var cursor = index
        while cursor < end, units[cursor] == unit {
            cursor += 1
        }
        return cursor - index
    }

    private func isBlank(from index: Int) -> Bool {
        units[min(index, end) ..< end].allSatisfy { $0 == 0x20 || $0 == 9 }
    }

    private func isExactly(_ text: String, from index: Int = 0) -> Bool {
        var last = end
        while last > index, units[last - 1] == 0x20 || units[last - 1] == 9 {
            last -= 1
        }
        return units[index ..< max(last, index)].elementsEqual(text.utf16)
    }

    private func find(_ text: String, from index: Int) -> Int? {
        let text = Array(text.utf16)
        var index = index
        while index + text.count <= end {
            if units[index ..< index + text.count].elementsEqual(text) { return index }
            index += 1
        }
        return nil
    }

    private func starts(with text: String, at index: Int) -> Bool {
        units[min(index, end) ..< end].starts(with: text.utf16)
    }

    private func ends(with text: String) -> Bool {
        var last = end
        while last > 0, units[last - 1] == 0x20 {
            last -= 1
        }
        return units[0 ..< last].reversed().starts(with: text.utf16.reversed())
    }
}
