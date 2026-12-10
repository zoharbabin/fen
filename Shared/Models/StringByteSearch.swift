import Foundation

extension String {
    /// Whether the string holds `needle`, found by comparing UTF-8 bytes. `needle` must be ASCII.
    ///
    /// `contains(_:)` searches by `Character` and takes about 70 ms on a 5 MB note. This takes a
    /// few milliseconds when the string is a native Swift string, and the editor asks it several
    /// times for every keystroke. The byte search finds a superset of the matches: it also finds a
    /// needle followed by a combining mark, which `contains(_:)` doesn't, and a caller that guards
    /// a security check (`HTMLSanitizer.mayContainRawHTML`) wants that.
    func containsASCII(_ needle: String) -> Bool {
        let needleBytes = Array(needle.utf8)
        guard let first = needleBytes.first else { return contains(needle) }
        let found = utf8.withContiguousStorageIfAvailable { haystack -> Bool in
            guard haystack.count >= needleBytes.count, let base = haystack.baseAddress else { return false }
            var offset = 0
            let last = haystack.count - needleBytes.count
            while offset <= last {
                guard let hit = memchr(base + offset, Int32(first), last - offset + 1) else { return false }
                let index = base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
                if memcmp(base + index, needleBytes, needleBytes.count) == 0 {
                    return true
                }
                offset = index + 1
            }
            return false
        }
        return found ?? contains(needle)
    }
}
