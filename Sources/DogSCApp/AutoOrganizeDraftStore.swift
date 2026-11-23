import Foundation

/// A recoverable semantic-editing plan. The plan is deliberately stored next
/// to the project, so copying or moving a project keeps its unfinished review
/// with the source media. It is only a proposal and never gets applied on
/// open without an explicit user action.
enum AutoOrganizeDraftStore {
    struct Record: Codable {
        var version = 1
        var token = UUID()
        var createdAt = Date()
        var plan: AutoOrganizePlan
    }

    static func url(in package: URL) -> URL {
        package.appendingPathComponent("auto-organize-draft.json")
    }

    static func hasDraft(in package: URL) -> Bool {
        FileManager.default.fileExists(atPath: url(in: package).path)
    }

    static func read(in package: URL) throws -> Record? {
        let file = url(in: package)
        guard hasDraft(in: package) else { return nil }
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: file))
        guard record.version == 1,
              record.plan.duration.isFinite,
              record.plan.duration >= 0,
              Set(record.plan.items.map(\.id)).count == record.plan.items.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return record
    }

    @discardableResult
    static func save(_ plan: AutoOrganizePlan, in package: URL, replacing token: UUID?) throws -> UUID {
        var result: Result<UUID, Error> = .failure(CocoaError(.fileWriteUnknown))
        var coordinationError: NSError?
        let file = url(in: package)
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { target in
            result = Result {
                let previous = try read(in: package)
                guard previous?.token == token else {
                    throw SOPCComparisonError(appLocalized("另一个窗口已修改这份整理方案，请重新打开。"))
                }
                let record = Record(token: UUID(), createdAt: Date(), plan: plan)
                let data = try JSONEncoder().encode(record)
                try data.write(to: target, options: .atomic)
                return record.token
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    static func remove(in package: URL, replacing token: UUID?) throws {
        guard let previous = try read(in: package) else { return }
        guard previous.token == token else {
            throw SOPCComparisonError(appLocalized("另一个窗口已修改这份整理方案，请重新打开。"))
        }
        try FileManager.default.removeItem(at: url(in: package))
    }
}
