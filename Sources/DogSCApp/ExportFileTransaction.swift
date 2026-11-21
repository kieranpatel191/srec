import Darwin
import Foundation

/// File-system boundary shared by export request validation and final output
/// publication. Keeping this independent from AVFoundation makes stale-temp
/// and path-alias behavior deterministic and directly testable.
enum ExportFileTransaction {
    static func collides(outputURL: URL, inputURLs: [URL]) -> Bool {
        let outputPath = canonicalPath(outputURL)
        var output = stat()
        let exists = stat(outputPath, &output) == 0
        return inputURLs.contains { input in
            if canonicalPath(input) == outputPath { return true }
            var file = stat()
            return exists && stat(input.path, &file) == 0 && file.st_dev == output.st_dev && file.st_ino == output.st_ino
        }
    }

    static func makeTemporaryURL(for finalURL: URL) -> URL {
        let folder = finalURL.deletingLastPathComponent()
        let base = finalURL.deletingPathExtension().lastPathComponent
        let fileExtension = finalURL.pathExtension.isEmpty ? "mp4" : finalURL.pathExtension
        return folder.appendingPathComponent(
            ".\(base).srec-export-\(UUID().uuidString.lowercased()).tmp.\(fileExtension)"
        )
    }

    static func promote(temporaryURL: URL, to finalURL: URL, allowsReplacement: Bool = true) throws {
        let fileManager = FileManager.default
        if !allowsReplacement {
            // Check and publish in one filesystem operation, including when two
            // separate exports finish at exactly the same destination.
            guard renamex_np(temporaryURL.path, finalURL.path, UInt32(RENAME_EXCL)) == 0 else {
                let code = errno
                if code == EEXIST { throw CocoaError(.fileWriteFileExists, userInfo: [NSURLErrorKey: finalURL]) }
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            return
        }
        if fileManager.fileExists(atPath: finalURL.path) {
            _ = try fileManager.replaceItemAt(finalURL, withItemAt: temporaryURL)
        } else {
            try fileManager.moveItem(at: temporaryURL, to: finalURL)
        }
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
