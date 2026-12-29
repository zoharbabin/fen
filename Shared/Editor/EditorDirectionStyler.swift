import Foundation
import Highlightr
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

extension NSAttributedString {
    /// Whether the paragraph at `location` was given a right-to-left direction.
    func isRightToLeft(at location: Int) -> Bool {
        guard location >= 0, location < length else { return false }
        let style = attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
        return style?.baseWritingDirection == .rightToLeft
    }
}

extension TextDirectionMode {
    /// The direction of a new note before you type a letter. The styler takes over once there is text.
    var emptyNoteDirection: NSWritingDirection {
        self == .rightToLeft ? .rightToLeft : .natural
    }
}

/// Gives each paragraph of the editor its writing direction (issue #285), by the preview's rule.
///
/// The text itself is never changed. A paragraph gets a `baseWritingDirection`, and a heading, list item or table
/// cell that reads the other way gets a `writingDirection` embedding, the same split the preview makes between
/// `dir` on a block and `dir` on a span. Right-to-left text is never left on "natural": `NSLayoutManager` takes
/// quadratic time to resolve that itself.
///
/// It hangs off the text storage, so a restyle by the syntax highlighter puts the direction back before anything
/// lays the text out. It keeps one record per line, so typing re-reads only the lines you changed.
final class EditorDirectionStyler {
    /// From this many UTF-16 units, a right-to-left note is slow to lay out in full. AppKit redoes the glyphs
    /// of right-to-left text on every change of width, at about 7 ms per thousand characters.
    static let heavyLength = 5000

    private weak var storage: CodeAttributedString?
    private var index = SourceDirectionIndex()
    /// Stays off for a note with no right-to-left text, which is left exactly as it was.
    private(set) var isActive = false
    private var override: TextDirectionMode?
    private var parsedFrontMatter: (block: String, override: TextDirectionMode?)?

    /// A long right-to-left note. Its editor skips work that needs the whole text laid out.
    var isHeavy: Bool {
        isActive && (storage?.length ?? 0) >= Self.heavyLength
    }

    /// Your setting. The document's front matter wins over it.
    var mode: TextDirectionMode {
        didSet {
            if mode != oldValue { reset() }
        }
    }

    /// Follows the "Detect front matter" setting, as the preview does.
    var readsFrontMatter: Bool {
        didSet {
            if readsFrontMatter != oldValue { reset() }
        }
    }

    init(storage: CodeAttributedString, mode: TextDirectionMode = .auto, readsFrontMatter: Bool = true) {
        self.storage = storage
        self.mode = mode
        self.readsFrontMatter = readsFrontMatter
        storage.afterCharacterEdit = { [weak self] range, delta in self?.textChanged(in: range, delta: delta) }
        storage.afterHighlight = { [weak self] range in self?.restore(in: range) }
        reset()
    }

    private var forced: TextDirection? {
        (override ?? mode).forced
    }

    private var documentDirection: TextDirection {
        forced ?? index.document.direction ?? .leftToRight
    }

    /// Reads the whole note again.
    private func reset() {
        guard let storage, storage.length > 0 else {
            index = SourceDirectionIndex()
            override = nil
            return
        }
        let text = storage.string as NSString
        override = frontMatterOverride(in: text)
        if !isActive {
            guard forced == .rightToLeft || TextDirection.mayContainRightToLeft(storage.string) else { return }
            isActive = true
        }
        index.rebuild(text)
        apply(0 ..< index.lines.count)
    }

    private func textChanged(in range: NSRange, delta: Int) {
        guard let storage else { return }
        let text = storage.string as NSString
        let previousOverride = override
        override = frontMatterOverride(in: text)
        guard isActive else {
            // The whole line, so that `&rlm;` typed one character at a time is seen.
            let added = text.substring(with: text.lineRange(for: range))
            if forced == .rightToLeft || TextDirection.mayContainRightToLeft(added) {
                isActive = true
                reset()
            }
            return
        }
        let previousDirection = documentDirection
        let changed = index.update(text, editedRange: range, changeInLength: delta)
        // Headings and blocks with no letters follow the note, so a change of its direction touches them all.
        if override != previousOverride || documentDirection != previousDirection {
            apply(0 ..< index.lines.count)
        } else {
            apply(changed)
        }
    }

    /// The highlighter replaced every attribute in `range`.
    private func restore(in range: NSRange) {
        guard isActive else { return }
        apply(index.lineIndices(touching: range))
    }

    private func frontMatterOverride(in text: NSString) -> TextDirectionMode? {
        guard readsFrontMatter, let length = SourceDirectionIndex.frontMatterLength(in: text) else { return nil }
        let block = text.substring(to: length)
        if let parsedFrontMatter, parsedFrontMatter.block == block { return parsedFrontMatter.override }
        let result = block.contains("direction")
            ? DocumentPreviewOverrides.textDirection(frontMatter: MarkdownRenderer().peekFrontMatter(block))
            : nil
        parsedFrontMatter = (block, result)
        return result
    }

    // MARK: - Applying

    /// Sets the direction of the blocks that hold `lines`.
    private func apply(_ lines: Range<Int>) {
        guard let storage, !lines.isEmpty else { return }
        let text = storage.string as NSString
        var restyled: NSRange?
        storage.beginEditing()
        var line = index.blockStart(of: lines.lowerBound)
        // One line past the edit: a block that the edit split off starts there.
        let end = min(lines.upperBound + 1, index.lines.count)
        while line < end {
            let block = line ..< index.blockEnd(of: line)
            apply(block: block, edited: lines, text: text, storage: storage) { range in
                restyled = restyled.map { NSUnionRange($0, range) } ?? range
            }
            line = block.upperBound
        }
        var refonted: NSRange?
        for number in lines where index.lines[number].kind != .code {
            let range = NSRange(location: index.starts[number], length: index.lines[number].length)
            if let range = joinFallbackFonts(in: range, text: text, storage: storage) {
                refonted = refonted.map { NSUnionRange($0, range) } ?? range
            }
        }
        storage.endEditing()
        #if os(macOS)
            layOutLazilyIfHeavy()
        #endif
        // The layout managers were told about the edit before these attributes changed, so a line away from it
        // would stay where it was drawn.
        for manager in storage.layoutManagers {
            if let refonted {
                manager.invalidateGlyphs(forCharacterRange: refonted, changeInLength: 0, actualCharacterRange: nil)
                manager.invalidateLayout(forCharacterRange: refonted, actualCharacterRange: nil)
            }
            guard let restyled else { continue }
            manager.invalidateLayout(forCharacterRange: restyled, actualCharacterRange: nil)
            redisplay(restyled, in: manager)
        }
    }

    private func redisplay(_ range: NSRange, in manager: NSLayoutManager) {
        #if os(macOS)
            // With lazy layout this can generate glyphs, which AppKit refuses while the text is being edited.
            if manager.allowsNonContiguousLayout {
                nonisolated(unsafe) let target = manager
                DispatchQueue.main.async {
                    let length = target.textStorage?.length ?? 0
                    target.invalidateDisplay(forCharacterRange: NSIntersectionRange(
                        range,
                        NSRange(location: 0, length: length)
                    ))
                }
                return
            }
        #endif
        manager.invalidateDisplay(forCharacterRange: range)
    }

    #if os(macOS)
        /// Lays out what you can see first, so a resize doesn't wait for the whole note. Not right now: the text
        /// storage is mid-edit here, and AppKit raises if a layout manager changes mode then.
        private func layOutLazilyIfHeavy() {
            guard isHeavy,
                  storage?.layoutManagers.contains(where: { !$0.allowsNonContiguousLayout }) == true else { return }
            nonisolated(unsafe) let edited = storage // the editor's storage is only touched on the main thread
            DispatchQueue.main.async {
                for manager in edited?.layoutManagers ?? [] {
                    manager.allowsNonContiguousLayout = true
                }
            }
        }
    #endif

    private func apply(
        block: Range<Int>, edited: Range<Int>, text: NSString, storage: NSTextStorage, restyled: (NSRange) -> Void
    ) {
        let base = baseDirection(of: block)
        var item = base
        for number in block {
            let line = index.lines[number]
            let range = NSRange(location: index.starts[number], length: line.length)
            // Outside the edit, a line that depends on nothing but itself and the block's side is already right.
            // Without this, a keystroke in a long table reads every row again.
            if !edited.contains(number), ![.heading, .item, .continuation].contains(line.kind),
               storage.isRightToLeft(at: range.location) == (base == .rightToLeft),
               storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) != nil {
                continue
            }
            var embeds: [(NSRange, TextDirection)] = []
            var pipes: [Int] = []
            switch line.kind {
            case .heading:
                embeds = content(of: number, in: text, direction: line.mark ?? forced ?? line.tally.direction ?? base)
            case .item:
                var end = number + 1
                while end < block.upperBound, index.lines[end].kind != .item {
                    end += 1
                }
                item = line.mark ?? forced ?? index.tally(of: number ..< end).direction ?? base
                embeds = content(of: number, in: text, direction: item)
            case .continuation:
                embeds = content(of: number, in: text, direction: item)
            case .row:
                (embeds, pipes) = cells(of: range, in: text, base: base)
            default:
                break
            }
            // An embedding's value is its direction: `NSWritingDirectionFormatType.embedding` is zero.
            var wanted = embeds.filter { $0.1 != base }.map { ($0.0, Self.value(of: $0.1)) }
            // A pipe takes the table's direction. Left alone, `| Acme Player | 2.0 |` reads as one English run in
            // a right-to-left table, and the two cells swap places.
            let override = Self.value(of: base) | NSWritingDirectionFormatType.override.rawValue
            wanted += pipes.map { (NSRange(location: $0, length: 1), override) }
            let movedSide = setBase(base, on: range, storage: storage)
            let movedWords = setEmbeddings(wanted.sorted { $0.0.location < $1.0.location }, on: range, storage: storage)
            if movedSide || movedWords { restyled(range) }
        }
    }

    /// The direction a block is laid out in: which side it starts from, and where its markers go.
    private func baseDirection(of block: Range<Int>) -> TextDirection {
        let head = index.lines[block.lowerBound]
        return switch head.kind {
        case .code: .leftToRight
        case .heading: forced ?? head.mark ?? documentDirection
        case .item, .continuation, .listGap, .row: forced ?? index.tally(of: block).direction ?? documentDirection
        case .paragraph: head.mark ?? forced ?? index.tally(of: block).direction ?? documentDirection
        case .blank, .separator: documentDirection
        }
    }

    /// The text of a line after its markers, without trailing spaces.
    private func content(of number: Int, in text: NSString, direction: TextDirection) -> [(NSRange, TextDirection)] {
        let line = index.lines[number]
        let start = index.starts[number] + line.content
        var end = index.starts[number] + line.length
        while end > start, [9, 10, 13, 32].contains(text.character(at: end - 1)) {
            end -= 1
        }
        return end > start ? [(NSRange(location: start, length: end - start), direction)] : []
    }

    /// Each table cell keeps its own word order. The columns follow the table. Also returns where the pipes are.
    private func cells(
        of row: NSRange, in text: NSString, base: TextDirection
    ) -> (embeds: [(NSRange, TextDirection)], pipes: [Int]) {
        var result: [(NSRange, TextDirection)] = []
        var pipes: [Int] = []
        var start = row.location
        for location in row.location ..< NSMaxRange(row) {
            let unit = text.character(at: location)
            let isPipe = unit == 0x7C && (location == row.location || text.character(at: location - 1) != 0x5C)
            guard isPipe || unit == 10 || location == NSMaxRange(row) - 1 else { continue }
            if isPipe { pipes.append(location) }
            let end = isPipe || unit == 10 ? location : location + 1
            let cell = text.substring(with: NSRange(location: start, length: end - start))
            let trimmed = (cell as NSString).range(of: "\\S(.*\\S)?", options: .regularExpression)
            if trimmed.location != NSNotFound {
                let words = SourceDirectionIndex.words(in: cell)
                if let direction = words.mark ?? forced ?? words.tally.direction, direction != base {
                    let range = NSRange(location: start + trimmed.location, length: trimmed.length)
                    result.append((range, direction))
                }
            }
            start = location + 1
        }
        return (result, pipes)
    }

    private static func value(of direction: TextDirection) -> Int {
        (direction == .rightToLeft ? NSWritingDirection.rightToLeft : .leftToRight).rawValue
    }

    /// Returns whether anything changed.
    private func setBase(_ direction: TextDirection, on line: NSRange, storage: NSTextStorage) -> Bool {
        let wanted: NSWritingDirection = direction == .rightToLeft ? .rightToLeft : .leftToRight
        var changes: [(NSRange, NSParagraphStyle?)] = []
        storage.enumerateAttribute(.paragraphStyle, in: line) { value, range, _ in
            let current = value as? NSParagraphStyle
            if current?.baseWritingDirection != wanted { changes.append((range, current)) }
        }
        for (range, current) in changes {
            let style = current?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.baseWritingDirection = wanted
            storage.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return !changes.isEmpty
    }

    /// Writes only what differs, so that typing in a big block doesn't rewrite all of it. Returns whether
    /// anything changed.
    private func setEmbeddings(_ wanted: [(NSRange, Int)], on line: NSRange, storage: NSTextStorage) -> Bool {
        var current: [(NSRange, Int)] = []
        storage.enumerateAttribute(.writingDirection, in: line) { value, range, _ in
            if let value = (value as? [Int])?.first { current.append((range, value)) }
        }
        guard !current.elementsEqual(wanted, by: ==) else { return false }
        if !current.isEmpty { storage.removeAttribute(.writingDirection, range: line) }
        for (range, value) in wanted {
            storage.addAttribute(.writingDirection, value: [value], range: range)
        }
        return true
    }
}
