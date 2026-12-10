import os
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static var markdown: UTType {
        UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
    }
}

/// A Markdown document that can be opened, edited, and saved on both macOS and iOS.
/// Conforms to ReferenceFileDocument (reference-type variant) for use with @Observable.
@Observable
public final class MarkdownDocument: ReferenceFileDocument, @unchecked Sendable {
    public typealias Snapshot = String

    /// Observed by hand: the `@Observable` setter compares the old and new `String` on every write,
    /// and for a text view's bridged string that compare costs about 30 ms on a 500 KB note,
    /// on every keystroke. A write here is always a real edit, so skip the compare.
    @ObservationIgnored private var storedText: String
    var text: String {
        get {
            access(keyPath: \.text)
            return storedText
        }
        set {
            withMutation(keyPath: \.text) { storedText = newValue }
            textRevision &+= 1
        }
    }

    /// Counts the writes to `text`. A view that reacts to an edit watches this instead of `text`:
    /// SwiftUI would compare the old and new text with `==`, which scans the unchanged start of a
    /// multi-megabyte note on every keystroke.
    private(set) var textRevision = 0

    /// The file URL this document was loaded from (set externally by the document group).
    public var fileURL: URL?

    /// The text the document started with, then the last few saves Fen made. A save lands while you keep typing, so the
    /// file can lag
    /// the buffer, and on a slow disk it can lag by more than one save. `ExternalChangeController` uses
    /// this to tell Fen's own save from an outside one.
    @ObservationIgnored let recentSavedTexts = OSAllocatedUnfairLock<[String]>(initialState: [])

    public static var readableContentTypes: [UTType] {
        [.markdown, .plainText]
    }

    public static var writableContentTypes: [UTType] {
        [.markdown, .plainText]
    }

    public init(text: String = "") {
        storedText = text
        recordSave(text)
    }

    /// The document a fresh `DocumentGroup(newDocument:)` should create -- the bundled welcome
    /// document the very first time (issue #37), blank every time after. `preferences` defaults
    /// to `.shared` since this always runs in-process on the real app, never across a process
    /// boundary the way the Quick Look extension does.
    public static func makeNew(preferences: Preferences = .shared) -> MarkdownDocument {
        MarkdownDocument(text: FirstRunContent.welcomeDocumentText(preferences: preferences) ?? "")
    }

    public required init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        storedText = String(data: data, encoding: .utf8) ?? ""
        recordSave(storedText)
    }

    public func snapshot(contentType _: UTType) throws -> String {
        var content = text
        if Preferences.shared.editorEnsuresNewlineAtEndOfFile, !content.hasSuffix("\n") {
            content += "\n"
        }
        return content
    }

    func recordSave(_ snapshot: String) {
        recentSavedTexts.withLock {
            $0.append(snapshot)
            if $0.count > 8 {
                $0.removeFirst()
            }
        }
    }

    public func fileWrapper(snapshot: String, configuration _: WriteConfiguration) throws -> FileWrapper {
        guard let data = snapshot.data(using: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        recordSave(snapshot)
        // The file lands a moment after this returns. Enrich on save waits for a quiet period anyway.
        if let url = fileURL {
            Task { @MainActor in EnrichOnSave.shared.noteSaved(url) }
        }
        return FileWrapper(regularFileWithContents: data)
    }

    /// Title derived from the document text (first heading or front matter title).
    /// Reads one line at a time and stops at the first line that isn't blank, so a large note
    /// without a heading doesn't pay for splitting the whole text on every call.
    var title: String? {
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let newline = text.rangeOfCharacter(from: .newlines, range: lineStart ..< text.endIndex)
            let trimmed = text[lineStart ..< (newline?.lowerBound ?? text.endIndex)]
                .trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                return String(trimmed.dropFirst(2))
            }
            if !trimmed.isEmpty, !trimmed.hasPrefix("---") {
                break
            }
            guard let newline else { break }
            lineStart = newline.upperBound
        }
        return nil
    }
}
