import Foundation
import RecorderCore

/// A derived index for this cut. It never adds subtitles or changes the timeline.
enum ProductionNarrationIndex {
    struct Record: Codable, Sendable {
        let version: Int
        let basis: String
        let language: String
        let offline: Bool
        let cues: [SOPCCardNarration]
        let includesCaptions: Bool
        let includesRecognition: Bool
    }

    static let changed = Notification.Name("SREC.productionNarrationChanged")

    static func file(in package: URL) -> URL {
        package.appendingPathComponent("narration-index.json")
    }

    static func read(in package: URL, basis: String, language: String, offline: Bool) -> Record? {
        let url = file(in: package)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 32_000_000,
              let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.version == 1, record.basis == basis, record.language == language,
              record.offline == offline, !record.cues.isEmpty, record.includesRecognition,
              record.cues.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start }) else { return nil }
        return record
    }

    static func write(_ record: Record, in package: URL) throws {
        let url = file(in: package)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           attrs[.type] as? FileAttributeType != .typeRegular { throw CocoaError(.fileWriteNoPermission) }
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
    }
}
