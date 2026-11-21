import Foundation

/// Walk only the top-level ISO BMFF box headers. Never load the recording into
/// memory. A moof can describe samples that have not yet reached its mdat.
enum RecordingFragmentRecovery {
    /// nil means no truncated fragment was identified; zero means the writer
    /// stopped before completing even its first media fragment.
    static func completePrefix(of url: URL) throws -> UInt64? {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let end = try input.seekToEnd()
        var offset: UInt64 = 0
        var lastFragmentEnd: UInt64 = 0
        var pendingMedia = false
        var sawFragment = false
        while offset < end {
            try Task.checkCancellation()
            try input.seek(toOffset: offset)
            guard let header = try input.read(upToCount: 8), header.count == 8 else {
                return sawFragment ? lastFragmentEnd : nil
            }
            let type = String(decoding: header.suffix(4), as: UTF8.self)
            if type == "moof" {
                if pendingMedia { return lastFragmentEnd }
                pendingMedia = true
                sawFragment = true
            }
            var size = header.prefix(4).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            var headerSize: UInt64 = 8
            if size == 1 {
                guard let extended = try input.read(upToCount: 8), extended.count == 8 else {
                    return sawFragment ? lastFragmentEnd : nil
                }
                size = extended.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                headerSize = 16
            } else if size == 0 {
                size = end - offset
            }
            guard size >= headerSize, size <= end - offset else {
                return sawFragment ? lastFragmentEnd : nil
            }
            offset += size
            if type == "mdat", pendingMedia {
                pendingMedia = false
                lastFragmentEnd = offset
            }
        }
        return pendingMedia ? lastFragmentEnd : nil
    }
}
