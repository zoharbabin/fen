import Foundation

extension HTMLComposer {
    /// Scopes a table wider than the viewport to its own horizontal scrollbar, the same way
    /// `pre { overflow: auto }` already scopes an overlong code line -- without this, no theme
    /// constrains `table`'s width, so an oversized table stretches `body` itself and the whole
    /// *document* becomes horizontally scrollable. That's a problem beyond the table looking
    /// wrong: the line-number gutter's `.fen-gutter-line` divs (`position: absolute`, anchored to
    /// the document's initial containing block per `lineNumberGutterTags`'s doc comment) scroll
    /// away with the rest of the document's content instead of staying pinned under the
    /// viewport-fixed `.fen-gutter-rail`, which is the actual bug report this fixes. `width:
    /// max-content` keeps the table at its natural (possibly overflowing) width instead of
    /// shrinking its columns to fit; `max-width: 100%` is what actually triggers `overflow-x` once
    /// that natural width exceeds the container.
    static let tableOverflowCSS = """
    table { display: block; width: max-content; max-width: 100%; overflow-x: auto; }
    """

    /// The layout rules the `dir` attributes from `HTMLDirection` rely on (issue #285). A right-to-left table
    /// moves to the right, since `tableOverflowCSS` makes it a block as wide as its content. Diagrams, formulas
    /// and maps draw themselves left-to-right even inside a right-to-left block, because an inherited `rtl` flips
    /// SVG text anchors. A label still reads by its own first letter.
    static let textDirectionCSS = """
    table[dir="rtl"] { margin-left: auto; margin-right: 0; }
    svg, mjx-container, .leaflet-container { direction: ltr; }
    svg text, svg foreignObject div { unicode-bidi: plaintext; }
    """
}
