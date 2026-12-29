import Foundation

/// Tags and comments.
extension DirectionScanner {
    private struct Tag {
        var name = ""
        var end = 0
        var direction: TextDirection?
        var classes = ""
        var selfClosing = false
    }

    private static let blockNames: Set<String> = [
        "address", "article", "aside", "blockquote", "caption", "center", "dd", "details", "dialog", "div", "dl",
        "dt", "figcaption", "figure", "footer", "h1", "h2", "h3", "h4", "h5", "h6", "header", "li", "main", "nav",
        "ol", "p", "section", "summary", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "ul",
    ]
    /// Elements whose words are not prose, though they sit inside a line of it.
    private static let inlineCodeNames: Set<String> = ["code", "kbd", "samp"]
    /// Elements Fen doesn't look inside.
    private static let opaqueNames: Set<String> = ["script", "style", "svg", "math", "textarea", "title"]
    private static let voidNames: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr",
    ]
    /// Opening one of these ends an open `<p>`, as in a browser.
    private static let paragraphEnders: Set<String> = blockNames
        .subtracting(["caption", "tbody", "td", "tfoot", "th", "thead", "tr"])
        .union(["hr", "pre"])

    /// Consumes the tag or comment at `position`. `false` means this `<` is ordinary text.
    mutating func readMarkup() -> Bool {
        let next = byte(at: position + 1)
        if starts(with: "<!--", at: position) {
            // From the opening dashes, because `<!-->` is already a whole comment.
            position = find("-->", from: position + 2).map { $0 + 3 } ?? bytes.count
        } else if next == UInt8(ascii: "!") || next == UInt8(ascii: "?") {
            position = find(">", from: position).map { $0 + 1 } ?? bytes.count
        } else if next == UInt8(ascii: "/"), isASCIILetter(byte(at: position + 2)) {
            readClosingTag()
        } else if isASCIILetter(next) {
            readOpeningTag()
        } else {
            return false
        }
        return true
    }

    private mutating func readClosingTag() {
        let start = position
        let name = readName(from: position + 2)
        position = find(">", from: position).map { $0 + 1 } ?? bytes.count
        guard Self.blockNames.contains(name) else {
            if name == codeElement { codeElement = nil }
            if !Self.voidNames.contains(name) { closeInline() }
            return
        }
        endBlockContext()
        guard openCounts[name, default: 0] > 0 else { return }
        while blocks[top].name != name {
            closeTop(at: nil)
        }
        closeTop(at: start)
        startRun(of: top, at: position)
    }

    private mutating func closeInline() {
        if blocks[top].inlineDepth > 0 {
            blocks[top].inlineDepth -= 1
        } else {
            blocks[top].isRunBalanced = false
        }
    }

    private mutating func endBlockContext() {
        isWordCounted = false
        codeElement = nil
    }

    private mutating func readOpeningTag() {
        let start = position
        // A tag with no `>` swallows the rest of the file, as it does in a browser.
        guard let tag = parseTag(at: start) else {
            position = bytes.count
            return
        }
        position = tag.end
        if Self.paragraphEnders.contains(tag.name), blocks[top].name == "p" { closeTop(at: start) }

        if Self.opaqueNames.contains(tag.name) || tag.classes.split(separator: " ").contains("fen-notice") {
            if !tag.selfClosing { skipContent(of: tag.name) }
        } else if tag.name == "pre" {
            readPreformatted(tag, at: start)
        } else if Self.blockNames.contains(tag.name), !tag.selfClosing {
            openBlock(tag, at: start)
        } else {
            readInline(tag, at: start)
        }
    }

    private mutating func readInline(_ tag: Tag, at start: Int) {
        let isCode = Self.inlineCodeNames.contains(tag.name)
        // An author's own `dir` on inline code needs nothing from Fen.
        if isCode, tag.direction == nil {
            var block = Block(
                role: .code,
                name: tag.name,
                parent: top,
                attributeOffset: start + 1 + tag.name.utf8.count
            )
            block.isInListItem = isInsideListItem
            blocks.append(block)
        }
        switch tag.name {
        case "br":
            isWordCounted = false
        case "hr":
            endRun(of: top, at: start)
            startRun(of: top, at: tag.end)
        case "input":
            // A task checkbox stays on the list's side, so the item's text starts after it.
            if blocks[top].words.total == 0, blocks[top].inlineDepth == 0 { startRun(of: top, at: tag.end) }
        default:
            guard !tag.selfClosing, !Self.voidNames.contains(tag.name) else { return }
            blocks[top].inlineDepth += 1
            if isCode {
                codeElement = tag.name
                isWordCounted = true
            }
        }
    }

    private var isInsideListItem: Bool {
        blocks[top].isInListItem || blocks[top].name == "li"
    }

    /// Code is left-to-right and its words don't count, so only its tag matters.
    private mutating func readPreformatted(_ tag: Tag, at start: Int) {
        endBlockContext()
        endRun(of: top, at: start)
        var block = Block(role: .code, name: tag.name, parent: top, attributeOffset: start + 1 + tag.name.utf8.count)
        block.authorDirection = tag.direction
        blocks.append(block)
        skipContent(of: tag.name)
        startRun(of: top, at: position)
    }

    private mutating func openBlock(_ tag: Tag, at start: Int) {
        endBlockContext()
        // `<li>`, `<tr>` and cells may be left open: the next one ends them.
        let siblings: Set = ["li"].contains(tag.name) ? ["li"]
            : ["td", "th"].contains(tag.name) ? ["td", "th"]
            : tag.name == "tr" ? ["tr", "td", "th"] : []
        while siblings.contains(blocks[top].name) {
            closeTop(at: start)
        }
        endRun(of: top, at: start)
        let isFenTitle = tag.classes.contains("markdown-alert-title")
        var block = Block(
            role: role(of: tag.name, isFenTitle: isFenTitle),
            name: tag.name,
            parent: top,
            attributeOffset: start + 1 + tag.name.utf8.count
        )
        block.isInListItem = isInsideListItem
        block.authorDirection = tag.direction
        push(block, contentStart: tag.end)
        // "Note", "Warning" and so on are Fen's words, not yours, so they aren't counted.
        if isFenTitle { skipContent(of: tag.name, keepingClosingTag: true) }
    }

    private func role(of name: String, isFenTitle: Bool) -> Role {
        if isFenTitle { return .item }
        switch name {
        case "li", "td", "th", "tr", "thead", "tbody", "tfoot": return .item
        case "h1", "h2", "h3", "h4", "h5", "h6": return .heading
        case "p": return ["li", "td", "th", "dd"].contains(blocks[top].name) ? .item : .own
        case "ul", "ol": return isInsideListItem ? .item : .own
        default: return .own
        }
    }

    /// Jumps past the element's closing tag. An element that is never closed is read like any other text.
    private mutating func skipContent(of name: String, keepingClosingTag: Bool = false) {
        guard !unclosedElements.contains(name) else { return }
        guard let close = find("</\(name)", from: position) else {
            unclosedElements.insert(name)
            return
        }
        position = keepingClosingTag ? close : find(">", from: close).map { $0 + 1 } ?? bytes.count
    }

    private func parseTag(at start: Int) -> Tag? {
        var tag = Tag()
        tag.name = readName(from: start + 1)
        var index = start + 1 + tag.name.utf8.count
        while index < bytes.count {
            let current = bytes[index]
            if current == UInt8(ascii: ">") {
                tag.end = index + 1
                return tag
            }
            if current == UInt8(ascii: "/") { tag.selfClosing = byte(at: index + 1) == UInt8(ascii: ">") }
            guard isASCIILetter(current) else {
                index += 1
                continue
            }
            let name = readName(from: index)
            index += max(name.utf8.count, 1)
            guard let value = readValue(at: &index) else { continue }
            if name == "dir" { tag.direction = TextDirection(rawValue: value.lowercased()) ?? .leftToRight }
            if name == "class" { tag.classes = value }
        }
        return nil
    }

    /// The value after an attribute name, leaving `index` past it. `nil` when the attribute has none.
    private func readValue(at index: inout Int) -> String? {
        var cursor = index
        while isSpace(byte(at: cursor)) {
            cursor += 1
        }
        guard byte(at: cursor) == UInt8(ascii: "=") else { return nil }
        cursor += 1
        while isSpace(byte(at: cursor)) {
            cursor += 1
        }
        let quote = byte(at: cursor)
        let isQuoted = quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'")
        if isQuoted { cursor += 1 }
        let start = min(cursor, bytes.count)
        while cursor < bytes.count {
            let current = bytes[cursor]
            if isQuoted ? current == quote : isSpace(current) || current == UInt8(ascii: ">") { break }
            cursor += 1
        }
        index = isQuoted ? cursor + 1 : cursor
        return String(bytes: bytes[start ..< min(cursor, bytes.count)], encoding: .utf8)
    }

    private func readName(from start: Int) -> String {
        var index = start
        while index < bytes.count {
            let current = bytes[index]
            let isNameByte = isASCIILetter(current) || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(current)
                || current == UInt8(ascii: "-")
            guard isNameByte else { break }
            index += 1
        }
        return String(bytes: bytes[start ..< index], encoding: .utf8)?.lowercased() ?? ""
    }
}
