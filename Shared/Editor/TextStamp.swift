import Foundation

/// What the editor knows about its text at one moment, kept to tell later whether the text changed.
///
/// Comparing two copies of a multi-megabyte note with `==` takes hundreds of milliseconds, and it is
/// slowest when the copies differ only near the end. The text storage counts its edits instead
/// (`CodeAttributedString.editGeneration`), so a stamp holds that count and the length. A storage
/// without a count (a test double) falls back to keeping the text.
struct TextStamp: Equatable {
    private let generation: Int?
    private let length: Int
    private let fallbackText: String?

    init(text: String, generation: Int?) {
        self.generation = generation
        length = text.utf16.count
        fallbackText = generation == nil ? text : nil
    }
}
