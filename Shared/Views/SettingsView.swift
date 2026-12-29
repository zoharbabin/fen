import SwiftUI

public struct SettingsView: View {
    public init() {}

    public var body: some View {
        #if os(macOS)
            TabView {
                Tab("General", systemImage: "gearshape") {
                    GeneralSettingsTab()
                }
                Tab("Editor", systemImage: "pencil") {
                    EditorSettingsTab()
                }
                Tab("Markdown", systemImage: "doc.text") {
                    MarkdownSettingsTab()
                }
                Tab("Rendering", systemImage: "eye") {
                    RenderingSettingsTab()
                }
                Tab("AI", systemImage: "sparkles") {
                    AISettingsTab()
                }
                // The MCP server needs a listening socket, which the sandboxed App Store build doesn't have.
                if !AppSandbox.isActive() {
                    Tab("Agents", systemImage: "point.3.connected.trianglepath.dotted") {
                        MCPSettingsTab()
                    }
                }
            }
            .frame(width: 500)
        #else
            NavigationStack {
                Form {
                    NavigationLink("General") { GeneralSettingsTab() }
                    NavigationLink("Editor") { EditorSettingsTab() }
                    NavigationLink("Markdown") { MarkdownSettingsTab() }
                    NavigationLink("Rendering") { RenderingSettingsTab() }
                    NavigationLink("AI") { AISettingsTab() }
                }
                .navigationTitle("Settings")
            }
        #endif
    }
}

// MARK: - General

/// Settings that act on more than one pane, or on the window. A setting that only changes the
/// editor lives in Editor, and one that only changes the preview lives in Rendering. Each
/// toggle says which panes it affects.
struct GeneralSettingsTab: View {
    @Bindable private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section {
                Stepper(
                    "Font size: \(Int(prefs.fontSize))",
                    value: $prefs.fontSize,
                    in: Preferences.minFontSize ... Preferences.maxFontSize
                )
            } header: {
                Text("Text Size")
            } footer: {
                Text("Applies to the editor and the preview.")
            }

            Section {
                Toggle("Editor on right", isOn: $prefs.editorOnRight)
                Toggle("Sync scrolling between editor and preview", isOn: $prefs.editorSyncScrolling)
            } header: {
                Text("Split View")
            } footer: {
                Text(
                    "Editor on right puts the preview on the left. Sync scrolling moves one pane with the other."
                )
            }

            Section {
                Toggle("Show line numbers", isOn: $prefs.editorShowLineNumbers)
                Toggle("Show word count", isOn: $prefs.editorShowWordCount)
            } header: {
                Text("Display")
            } footer: {
                Text("Line numbers show in the editor and in the preview. The word count shows in the toolbar.")
            }

            Section {
                Toggle("Focus mode", isOn: $prefs.editorFocusModeEnabled)
                if prefs.editorFocusModeEnabled {
                    Toggle("Dim surrounding text", isOn: $prefs.editorFocusModeDimsText)
                    Toggle("Center active line", isOn: $prefs.editorFocusModeCentersCaret)
                }
            } header: {
                Text("Focus Mode")
            } footer: {
                if prefs.editorFocusModeEnabled {
                    Text(
                        "Dimming applies to the editor and the preview. Centering the line applies to the editor."
                    )
                } else {
                    Text("Dims all but the paragraph you're in, in the editor and in the preview.")
                }
            }

            Section("Files") {
                Toggle("Ensure newline at end of file", isOn: $prefs.editorEnsuresNewlineAtEndOfFile)
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
            .padding()
        #else
            .navigationTitle("General")
        #endif
    }
}

// MARK: - Editor

struct EditorSettingsTab: View {
    @Bindable private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("Editor font")
                    Spacer()
                    Text(prefs.editorFontName)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Font")
            } footer: {
                Text("The text size for the editor and the preview is in General.")
            }

            Section("Theme") {
                Picker("Editor Theme", selection: $prefs.editorThemeFamily) {
                    ForEach(MarkdownSyntaxHighlighter.availableEditorThemeFamilyNames(), id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                Picker("Appearance", selection: $prefs.editorAppearanceMode) {
                    Text("Follow System").tag(PreviewAppearanceMode.system)
                    Text("Light").tag(PreviewAppearanceMode.light)
                    Text("Dark").tag(PreviewAppearanceMode.dark)
                }
                Picker("Advanced (all themes)", selection: $prefs.editorAdvancedThemeOverride) {
                    Text("None (use Theme + Appearance above)").tag(String?.none)
                    ForEach(MarkdownSyntaxHighlighter.availableThemes, id: \.self) { theme in
                        Text(theme).tag(String?.some(theme))
                    }
                }
            }

            Section("Layout") {
                HStack {
                    Text("Horizontal Inset")
                    Slider(value: $prefs.editorHorizontalInset, in: 0 ... 50)
                }
                HStack {
                    Text("Vertical Inset")
                    Slider(value: $prefs.editorVerticalInset, in: 0 ... 80)
                }
                HStack {
                    Text("Line Spacing")
                    Slider(value: $prefs.editorLineSpacing, in: 0 ... 20)
                }
                Toggle("Limit editor width", isOn: $prefs.editorWidthLimited)
                if prefs.editorWidthLimited {
                    Stepper(
                        "Max Width: \(Int(prefs.editorMaximumWidth))",
                        value: $prefs.editorMaximumWidth,
                        in: 400 ... 2000,
                        step: 50
                    )
                }
            }

            Section("Behavior") {
                Toggle("Auto-increment numbered lists", isOn: $prefs.editorAutoIncrementNumberedLists)
                Toggle("Convert tabs to spaces", isOn: $prefs.editorConvertTabs)
                Toggle("Insert prefix in block", isOn: $prefs.editorInsertPrefixInBlock)
                Toggle("Complete matching characters", isOn: $prefs.editorCompleteMatchingCharacters)
                Toggle("Scroll past end", isOn: $prefs.editorScrollsPastEnd)
                Toggle("Live preview (Experimental)", isOn: $prefs.editorLivePreviewEnabled)
                if prefs.editorLivePreviewEnabled {
                    Text(
                        "Renders bold/italic/strikethrough, inline code, headings, blockquotes, " +
                            "checkboxes, links, images, rules, lists, footnotes, tables, and code " +
                            "block panels inline as you type. Mermaid, math, and map blocks, and " +
                            "inline formulas, show as pictures until you put the caret in them."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                #if os(macOS)
                    Toggle("Smart Home key", isOn: $prefs.editorSmartHome)
                    Toggle("Vim keys (Normal and Insert mode)", isOn: $prefs.editorVimMode)
                    if prefs.editorVimMode {
                        Text(
                            "Esc leaves Insert mode. In Normal mode: h j k l, w b, 0 $, gg G move; " +
                                "i a I A start typing. Nothing else is supported."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                #endif
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
            .padding()
        #else
            .navigationTitle("Editor")
        #endif
    }
}

// MARK: - Markdown

struct MarkdownSettingsTab: View {
    @Bindable private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section("Extensions") {
                Toggle("Tables", isOn: $prefs.extensionTables)
                Toggle("Autolinks", isOn: $prefs.extensionAutolink)
                Toggle("Strikethrough", isOn: $prefs.extensionStrikethrough)
                Toggle("Highlight", isOn: $prefs.extensionHighlight)
                Toggle("Footnotes", isOn: $prefs.extensionFootnotes)
                Toggle("Alerts", isOn: $prefs.extensionAlerts)
                Toggle("Emoji shortcodes", isOn: $prefs.extensionEmoji)
                Toggle("Raw HTML (sanitized)", isOn: $prefs.extensionSanitizeRawHTML)
            }

            Section("Processing") {
                Toggle("SmartyPants", isOn: $prefs.extensionSmartyPants)
                Toggle("Update preview instantly (skip typing delay)", isOn: $prefs.markdownManualRender)
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
            .padding()
        #else
            .navigationTitle("Markdown")
        #endif
    }
}

// MARK: - Rendering

struct RenderingSettingsTab: View {
    @Bindable private var prefs = Preferences.shared

    private var themeFamilyNames: [String] {
        HTMLComposer.availableThemeFamilyNames()
    }

    var body: some View {
        Form {
            Section("Preview Style") {
                Picker("Theme", selection: $prefs.htmlStyleName) {
                    ForEach(themeFamilyNames, id: \.self) { family in
                        themeRow(family).tag(family)
                    }
                }
                Picker("Appearance", selection: $prefs.previewAppearanceMode) {
                    Text("Follow System").tag(PreviewAppearanceMode.system)
                    Text("Light").tag(PreviewAppearanceMode.light)
                    Text("Dark").tag(PreviewAppearanceMode.dark)
                }
            }

            Section("Print / PDF Theme") {
                Picker("Theme", selection: $prefs.printStyleName) {
                    Text("Same as Preview").tag(String?.none)
                    ForEach(themeFamilyNames, id: \.self) { family in
                        themeRow(family).tag(String?.some(family))
                    }
                }
                Picker("Appearance", selection: $prefs.printAppearanceMode) {
                    Text("Same as Preview").tag(PreviewAppearanceMode?.none)
                    Text("Follow System").tag(PreviewAppearanceMode?.some(.system))
                    Text("Light").tag(PreviewAppearanceMode?.some(.light))
                    Text("Dark").tag(PreviewAppearanceMode?.some(.dark))
                }
            }

            Section("Layout") {
                Toggle("Stretch to full width", isOn: $prefs.htmlFullWidth)
                Text(
                    "Fills the whole preview window instead of the theme's centered column. " +
                        "Works with every theme. Print and HTML export keep the theme's width."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Custom CSS") {
                Toggle("Layer custom CSS on the preview", isOn: $prefs.customCSSEnabled)
                if prefs.customCSSEnabled {
                    TextEditor(text: $prefs.customCSS)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 120)
                    Text("\(prefs.customCSS.count)/\(HTMLComposer.customCSSCharacterLimit)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Features") {
                Toggle("Detect front matter", isOn: $prefs.htmlDetectFrontMatter)
                Toggle("Task lists", isOn: $prefs.htmlTaskList)
                Toggle("Hard wrap", isOn: $prefs.htmlHardWrap)
                Toggle("Render table of contents", isOn: $prefs.htmlRendersTOC)
                Picker("Text direction", selection: $prefs.textDirection) {
                    Text("Automatic").tag(TextDirectionMode.auto)
                    Text("Right to left").tag(TextDirectionMode.rightToLeft)
                    Text("Left to right").tag(TextDirectionMode.leftToRight)
                }
            }

            Section("Syntax Highlighting") {
                Toggle("Enable syntax highlighting", isOn: $prefs.htmlSyntaxHighlighting)
                if prefs.htmlSyntaxHighlighting {
                    Picker("Highlighting theme", selection: $prefs.htmlHighlightingThemeName) {
                        ForEach(HTMLComposer.availableHighlightThemeFamilyNames(), id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    Toggle("Show line numbers in code blocks", isOn: $prefs.htmlLineNumbers)
                }
                Toggle("Show copy button on code blocks", isOn: $prefs.htmlCopyButton)
            }

            Section("Math & Diagrams") {
                Toggle("MathJax", isOn: $prefs.htmlMathJax)
                if prefs.htmlMathJax {
                    Toggle("Inline $ delimiters", isOn: $prefs.htmlMathJaxInlineDollar)
                }
                Toggle("Mermaid diagrams", isOn: $prefs.htmlMermaid)
                Toggle("STL 3D viewer", isOn: $prefs.htmlSTLViewer)
            }

            Section("GeoJSON & TopoJSON Maps") {
                Toggle("Interactive maps", isOn: $prefs.htmlGeoJSONMaps)
                Text(
                    "Renders geojson/topojson code blocks as an interactive map. This is the only " +
                        "Fen feature that makes network requests: turning it on fetches basemap tiles " +
                        "from OpenStreetMap over the internet every time such a block is previewed."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
            .padding()
        #else
            .navigationTitle("Rendering")
        #endif
    }

    private func themeRow(_ family: String) -> some View {
        HStack {
            if let colors = HTMLComposer.themeSwatchColors(forFamily: family) {
                VStack(spacing: 0) {
                    Rectangle().fill(colors.background).frame(width: 16, height: 8)
                    Rectangle().fill(colors.text).frame(width: 16, height: 8)
                }
                .overlay(Rectangle().strokeBorder(.secondary, lineWidth: 0.5))
            }
            Text(family)
        }
    }
}
