import Foundation

extension Preferences {
    /// Reads the HTML / Preview settings back from `defaults` at launch. Lives outside
    /// `Preferences.swift` to keep that file under SwiftLint's `file_length` limit.
    func loadHTMLDefaults(from defaults: UserDefaults) {
        // Normalizes a pre-#96 persisted filename (e.g. "GitHub2 Dark") to its family name --
        // htmlStyleName/printStyleName only ever hold family names from here on.
        htmlStyleName = HTMLComposer.familyName(
            forFileName: defaults.string(forKey: "htmlStyleName") ?? "GitHub2"
        )
        printStyleName = defaults.string(forKey: "printStyleName").map(HTMLComposer.familyName(forFileName:))
        previewAppearanceMode = defaults.string(forKey: "previewAppearanceMode")
            .flatMap(PreviewAppearanceMode.init(rawValue:)) ?? .system
        printAppearanceMode = defaults.string(forKey: "printAppearanceMode")
            .flatMap(PreviewAppearanceMode.init(rawValue:))
        customCSSEnabled = defaults.bool(forKey: "customCSSEnabled")
        customCSS = defaults.string(forKey: "customCSS") ?? ""
        textDirection = defaults.string(forKey: "textDirection").flatMap(TextDirectionMode.init(rawValue:)) ?? .auto
        htmlDetectFrontMatter = defaults.object(forKey: "htmlDetectFrontMatter") != nil
            ? defaults.bool(forKey: "htmlDetectFrontMatter") : true
        htmlTaskList = defaults.object(forKey: "htmlTaskList") != nil
            ? defaults.bool(forKey: "htmlTaskList") : true
        htmlHardWrap = defaults.bool(forKey: "htmlHardWrap")
        htmlMathJax = defaults.bool(forKey: "htmlMathJax")
        htmlMathJaxInlineDollar = defaults.bool(forKey: "htmlMathJaxInlineDollar")
        htmlSyntaxHighlighting = defaults.object(forKey: "htmlSyntaxHighlighting") != nil
            ? defaults.bool(forKey: "htmlSyntaxHighlighting") : true
        htmlHighlightingThemeName = HTMLComposer.highlightFamilyName(
            forFileName: defaults.string(forKey: "htmlHighlightingThemeName") ?? "github"
        )
        htmlLineNumbers = defaults.bool(forKey: "htmlLineNumbers")
        htmlCopyButton = defaults.object(forKey: "htmlCopyButton") != nil
            ? defaults.bool(forKey: "htmlCopyButton") : true
        htmlFullWidth = defaults.bool(forKey: "htmlFullWidth")
        htmlMermaid = defaults.bool(forKey: "htmlMermaid")
        htmlSTLViewer = defaults.bool(forKey: "htmlSTLViewer")
        htmlRendersTOC = defaults.bool(forKey: "htmlRendersTOC")
        htmlGeoJSONMaps = defaults.bool(forKey: "htmlGeoJSONMaps")
    }
}
