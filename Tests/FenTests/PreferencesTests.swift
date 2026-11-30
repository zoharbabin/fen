@testable import FenCore
import Foundation
import Testing

@Suite("Preferences Tests")
struct PreferencesTests {
    /// Each test gets a fresh isolated UserDefaults suite so tests cannot
    /// contaminate each other or the app's real UserDefaults.
    private static func isolated() -> (Preferences, UserDefaults) {
        let suiteName = "test.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suiteName)!
        return (Preferences(defaults: ud), ud)
    }

    @Test("Default values are correct")
    func defaults() {
        let (prefs, _) = Self.isolated()
        #expect(prefs.editorFontName == "Menlo-Regular")
        #expect(prefs.fontSize == 14)
        #expect(prefs.editorThemeFamily == "xcode")
        #expect(prefs.editorAppearanceMode == .system)
        #expect(prefs.editorAdvancedThemeOverride == nil)
        #expect(prefs.htmlStyleName == "GitHub2")
        #expect(prefs.extensionTables == true)
        #expect(prefs.extensionAutolink == true)
        #expect(prefs.extensionStrikethrough == true)
        #expect(prefs.htmlSyntaxHighlighting == true)
        #expect(prefs.htmlDetectFrontMatter == true)
        #expect(prefs.htmlTaskList == true)
        #expect(prefs.editorFocusModeDimsText == true)
        #expect(prefs.editorFocusModeCentersCaret == true)
    }

    @Test("Stored properties immediately reflect assigned values")
    func storedPropertyReflectsAssignment() {
        // Regression: when properties were computed (delegating to UserDefaults),
        // @Observable could not track changes — pickers reverted after selection.
        let (prefs, _) = Self.isolated()

        prefs.htmlStyleName = "GitHub2 Dark"
        #expect(prefs.htmlStyleName == "GitHub2 Dark")

        prefs.htmlStyleName = "Clearness"
        #expect(prefs.htmlStyleName == "Clearness")
    }

    @Test("renderRevision increments on render-affecting changes")
    func renderRevisionIncrements() {
        // Regression: settings only took effect after app restart because
        // SplitEditorView had no way to observe preference changes.
        // renderRevision is the stored @Observable sentinel it watches.
        let (prefs, _) = Self.isolated()
        let base = prefs.renderRevision

        prefs.htmlStyleName = "Clearness Dark"
        #expect(prefs.renderRevision == base + 1)

        prefs.htmlSyntaxHighlighting.toggle()
        #expect(prefs.renderRevision == base + 2)

        prefs.extensionTables.toggle()
        #expect(prefs.renderRevision == base + 3)

        prefs.extensionStrikethrough.toggle()
        #expect(prefs.renderRevision == base + 4)

        prefs.extensionAutolink.toggle()
        #expect(prefs.renderRevision == base + 5)

        prefs.htmlMathJax.toggle()
        #expect(prefs.renderRevision == base + 6)

        prefs.htmlMermaid.toggle()
        #expect(prefs.renderRevision == base + 7)

        prefs.htmlTaskList.toggle()
        #expect(prefs.renderRevision == base + 8)

        prefs.htmlHardWrap.toggle()
        #expect(prefs.renderRevision == base + 9)

        prefs.htmlRendersTOC.toggle()
        #expect(prefs.renderRevision == base + 10)

        prefs.htmlDetectFrontMatter.toggle()
        #expect(prefs.renderRevision == base + 11)

        prefs.extensionSmartyPants.toggle()
        #expect(prefs.renderRevision == base + 12)

        prefs.htmlHighlightingThemeName = "xcode"
        #expect(prefs.renderRevision == base + 13)

        prefs.htmlLineNumbers.toggle()
        #expect(prefs.renderRevision == base + 14)

        prefs.htmlMathJaxInlineDollar.toggle()
        #expect(prefs.renderRevision == base + 15)
    }

    @Test("renderRevision does not increment for editor-only changes or fontSize")
    func renderRevisionStableForEditorPrefs() {
        let (prefs, _) = Self.isolated()
        let base = prefs.renderRevision

        prefs.editorThemeFamily = "github"
        prefs.editorAppearanceMode = .dark
        prefs.editorAdvancedThemeOverride = "github-dark"
        prefs.editorScrollsPastEnd.toggle()
        prefs.editorShowWordCount.toggle()
        prefs.editorConvertTabs.toggle()
        prefs.editorFocusModeEnabled.toggle()
        prefs.editorFocusModeDimsText.toggle()
        prefs.editorFocusModeCentersCaret.toggle()
        // fontSize is applied to the preview live via a CSS custom property (see
        // PreviewWebView.applyFontSize), not by recomposing/reloading, so it must not
        // bump renderRevision -- that would cause the exact reload-flash this avoids.
        prefs.fontSize += 1
        #expect(prefs.renderRevision == base)
    }

    @Test("htmlFullWidth defaults off, persists, and triggers a re-render")
    func htmlFullWidthPersistsAndRerenders() throws {
        let ud = try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)"))
        let prefsA = Preferences(defaults: ud)
        #expect(prefsA.htmlFullWidth == false)

        let base = prefsA.renderRevision
        prefsA.htmlFullWidth = true
        #expect(prefsA.renderRevision == base + 1)

        #expect(Preferences(defaults: ud).htmlFullWidth == true)
    }

    @Test("editorFocusModeEnabled persists across instances sharing UserDefaults (issue #19 rule 1.3)")
    func editorFocusModeEnabledPersists() throws {
        let suiteName = "test.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        let prefsA = Preferences(defaults: ud)
        #expect(prefsA.editorFocusModeEnabled == false)

        prefsA.editorFocusModeEnabled = true

        let prefsB = Preferences(defaults: ud)
        #expect(prefsB.editorFocusModeEnabled == true)
    }

    @Test("editorFocusModeDimsText and editorFocusModeCentersCaret persist independently (issue #127 rule 2.4)")
    func editorFocusModePreferencesPersistIndependently() throws {
        let suiteName = "test.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        let prefsA = Preferences(defaults: ud)
        #expect(prefsA.editorFocusModeDimsText == true)
        #expect(prefsA.editorFocusModeCentersCaret == true)

        prefsA.editorFocusModeDimsText = false

        let prefsB = Preferences(defaults: ud)
        #expect(prefsB.editorFocusModeDimsText == false, "Dimming toggle must persist")
        #expect(prefsB.editorFocusModeCentersCaret == true, "Centering toggle must be unaffected by the dim toggle")

        prefsB.editorFocusModeCentersCaret = false

        let prefsC = Preferences(defaults: ud)
        #expect(prefsC.editorFocusModeDimsText == false)
        #expect(prefsC.editorFocusModeCentersCaret == false)
    }

    @Test("editorLivePreviewEnabled persists across instances sharing UserDefaults (issue #2 rule 1.2)")
    func editorLivePreviewEnabledPersists() throws {
        let suiteName = "test.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        let prefsA = Preferences(defaults: ud)
        #expect(prefsA.editorLivePreviewEnabled == false)

        prefsA.editorLivePreviewEnabled = true

        let prefsB = Preferences(defaults: ud)
        #expect(prefsB.editorLivePreviewEnabled == true)
    }

    @Test("hasCompletedFirstRun persists across instances sharing UserDefaults (issue #37 rule 1.1)")
    func hasCompletedFirstRunPersists() throws {
        let suiteName = "test.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        let prefsA = Preferences(defaults: ud)
        #expect(prefsA.hasCompletedFirstRun == false)

        prefsA.hasCompletedFirstRun = true

        let prefsB = Preferences(defaults: ud)
        #expect(prefsB.hasCompletedFirstRun == true)
    }

    @Test("increaseFontSize/decreaseFontSize/resetFontSize clamp and reset correctly")
    func fontSizeZoomControls() {
        let (prefs, _) = Self.isolated()

        prefs.fontSize = Preferences.maxFontSize
        prefs.increaseFontSize()
        #expect(prefs.fontSize == Preferences.maxFontSize)

        prefs.fontSize = Preferences.minFontSize
        prefs.decreaseFontSize()
        #expect(prefs.fontSize == Preferences.minFontSize)

        prefs.fontSize = 30
        prefs.resetFontSize()
        #expect(prefs.fontSize == Preferences.defaultFontSize)
    }
}
