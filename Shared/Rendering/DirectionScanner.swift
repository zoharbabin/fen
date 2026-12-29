import Foundation

/// Reads rendered HTML once and records its blocks and the words in each, for `HTMLDirection`.
/// Raw HTML passes through cmark, so the input may be unbalanced or cut off: every search here either moves
/// forward or is remembered as failed, which keeps the pass linear on any input.
///
/// This file holds the block bookkeeping. Tags are read in `DirectionScanner+Markup.swift` and the words
/// between them in `DirectionScanner+Text.swift`.
struct DirectionScanner {
    /// How a block takes its direction.
    enum Role {
        /// The box follows its own words: paragraphs, quotes, lists, tables.
        case own
        /// The box follows its container and only its text order is its own: list items and table cells.
        case item
        /// The box follows the document and only its text order is its own.
        case heading
        /// Always left-to-right: code.
        case code
    }

    /// A stretch of an item's or heading's own text between its block children, which a `<span>` can wrap.
    struct Run {
        let start: Int
        let end: Int
        let words: DirectionTally
    }

    struct Block {
        let role: Role
        let name: String
        let parent: Int
        /// Where ` dir="…"` goes: right after the tag name.
        let attributeOffset: Int
        var isInListItem = false
        var authorDirection: TextDirection?
        var mark: TextDirection?
        /// Every counted word in the block and its children.
        var words = DirectionTally()
        var runs: [Run] = []
        var runStart = 0
        var runWords = DirectionTally()
        /// Whether the open run can be wrapped: no inline tag is cut in half by either end.
        var isRunBalanced = true
        /// Inline tags open in this block, kept while a child block is read.
        var inlineDepth = 0
    }

    let bytes: [UInt8]
    /// Index 0 is the document itself. A block always comes after its parent.
    var blocks = [Block(role: .own, name: "", parent: 0, attributeOffset: 0)]
    var open = [0]
    var openCounts: [String: Int] = [:]
    var position = 0
    var isWordCounted = false
    /// The inline code element being read, whose words aren't prose.
    var codeElement: String?
    /// Math closers not found before this offset, so an unmatched opener isn't searched for again.
    var missingMathUntil: [UInt8: Int] = [:]
    /// Where the next `<` is, found once per stretch of text.
    var nextTag = 0
    /// Elements whose closing tag doesn't appear anywhere further on.
    var unclosedElements: Set<String> = []

    /// The block being read.
    var top: Int {
        open[open.count - 1]
    }

    mutating func scan() {
        while position < bytes.count {
            if bytes[position] == UInt8(ascii: "<"), readMarkup() { continue }
            readText()
        }
        while open.count > 1 {
            closeTop(at: nil)
        }
    }

    // MARK: - Blocks

    mutating func push(_ block: Block, contentStart: Int) {
        var block = block
        block.runStart = contentStart
        blocks.append(block)
        open.append(blocks.count - 1)
        openCounts[block.name, default: 0] += 1
    }

    /// Closes the innermost block. `contentEnd` is where its text stops, or `nil` when the tag was never
    /// closed, which leaves its last run unwrapped.
    mutating func closeTop(at contentEnd: Int?) {
        if let contentEnd { endRun(of: top, at: contentEnd) }
        let index = open.removeLast()
        openCounts[blocks[index].name, default: 1] -= 1
        blocks[blocks[index].parent].words.add(blocks[index].words)
    }

    mutating func endRun(of index: Int, at end: Int) {
        let block = blocks[index]
        guard block.role == .item || block.role == .heading,
              block.isRunBalanced, block.inlineDepth == 0, block.runWords.total > 0
        else { return }
        blocks[index].runs.append(Run(start: block.runStart, end: end, words: block.runWords))
    }

    mutating func startRun(of index: Int, at start: Int) {
        blocks[index].runStart = start
        blocks[index].runWords = DirectionTally()
        blocks[index].isRunBalanced = blocks[index].inlineDepth == 0
    }

    mutating func countWord(_ direction: TextDirection) {
        guard !isWordCounted, codeElement == nil else { return }
        isWordCounted = true
        blocks[top].runWords.count(direction)
        blocks[top].words.count(direction)
    }

    /// A direction mark ahead of a block's first word sets that block's direction.
    mutating func mark(_ direction: TextDirection) {
        if blocks[top].words.total == 0 { blocks[top].mark = direction }
    }

    // MARK: - Bytes

    func byte(at index: Int) -> UInt8 {
        index < bytes.count ? bytes[index] : 0
    }

    func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || (0x09 ... 0x0D).contains(byte)
    }

    func isASCIILetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(byte | 0x20)
    }

    /// Case-insensitive, for a lowercase `prefix`.
    func starts(with prefix: String, at index: Int) -> Bool {
        var cursor = index
        for expected in prefix.utf8 {
            guard cursor < bytes.count, bytes[cursor] | (isASCIILetter(bytes[cursor]) ? 0x20 : 0) == expected
            else { return false }
            cursor += 1
        }
        return true
    }

    func find(_ needle: String, from start: Int, to limit: Int? = nil) -> Int? {
        guard let first = needle.utf8.first else { return nil }
        var index = start
        while index < limit ?? bytes.count {
            if bytes[index] == first, starts(with: needle, at: index) { return index }
            index += 1
        }
        return nil
    }
}
