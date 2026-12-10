import Foundation
import Testing

/// Settings that act on more than one pane (or on the window) live in General. A user who
/// wonders where "Show line numbers" went should find it in one predictable place, not in Editor
/// while it also draws the preview's gutter.
///
/// SwiftUI's view tree isn't readable from a unit test (an off-screen `Form` exposes no
/// accessibility children), so this reads each tab's source. The live window is checked by eye.
@Suite("Settings placement")
struct SettingsPlacementTests {
    private static let source: String = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 {
            url.deleteLastPathComponent()
        }
        url.appendPathComponent("Shared/Views/SettingsView.swift")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }()

    /// The body of `struct <name>: View { ... }`, up to the next top-level `struct`.
    private static func tab(_ name: String) -> String {
        guard let start = source.range(of: "struct \(name): View") else { return "" }
        let rest = source[start.upperBound...]
        let end = rest.range(of: "\nstruct ")?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }

    /// The preference each cross-mode toggle writes, with the label users see.
    private static let crossMode: [(key: String, label: String)] = [
        ("fontSize", "Font size"),
        ("editorOnRight", "Editor on right"),
        ("editorShowLineNumbers", "Show line numbers"),
        ("editorShowWordCount", "Show word count"),
        ("editorSyncScrolling", "Sync scrolling between editor and preview"),
        ("editorFocusModeEnabled", "Focus mode"),
        ("editorFocusModeDimsText", "Dim surrounding text"),
        ("editorFocusModeCentersCaret", "Center active line"),
    ]

    @Test("The source file is found")
    func sourceIsReadable() {
        #expect(!Self.source.isEmpty && !Self.tab("GeneralSettingsTab").isEmpty)
    }

    @Test("Each cross-mode setting is in General, with its label", arguments: crossMode)
    func inGeneral(setting: (key: String, label: String)) {
        let general = Self.tab("GeneralSettingsTab")
        #expect(general.contains("$prefs.\(setting.key)"), "\(setting.key) is not in General")
        #expect(general.contains("\"\(setting.label)"), "the label \"\(setting.label)\" is not in General")
    }

    @Test("None of them is still in Editor", arguments: crossMode)
    func notInEditor(setting: (key: String, label: String)) {
        let editor = Self.tab("EditorSettingsTab")
        try? #require(!editor.isEmpty)
        #expect(!editor.contains("$prefs.\(setting.key)"), "\(setting.key) is still in Editor")
    }

    @Test("Editor-only settings stay in Editor")
    func editorOnlyStays() {
        let editor = Self.tab("EditorSettingsTab")
        for key in ["editorLivePreviewEnabled", "editorScrollsPastEnd", "editorConvertTabs", "editorThemeFamily"] {
            #expect(editor.contains("$prefs.\(key)"), "\(key) left Editor")
        }
    }

    @Test("Each group in General that spans panes has a footer that says which ones")
    func footersNameThePanes() {
        let footers = Self.tab("GeneralSettingsTab").components(separatedBy: "footer: {").dropFirst()
        #expect(footers.count >= 4, "found \(footers.count) footers")
        let text = footers.joined(separator: " ")
        #expect(text.contains("editor and the preview") && text.contains("editor and in the preview"))
    }
}
