import Foundation
import XCTest

enum AudioToneFixture {
    private static let sampleRate = 8_000

    // At 8 kHz, 250 ms spans whole periods of the fixture tones and reference bin.
    static func samples(in url: URL, startingAt start: Double = 0.25) throws -> [Float] {
        let data = try runFFmpeg(["-ss", String(start), "-i", url.path, "-t", "0.25", "-map", "0:a:0",
                                  "-ar", String(sampleRate), "-ac", "1", "-f", "f32le", "pipe:1"])
        XCTAssertEqual(data.count, sampleRate / 4 * MemoryLayout<Float>.size)
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    static func amplitude(at frequency: Int, in samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let step = 2 * Double.pi * Double(frequency) / Double(sampleRate)
        var real = 0.0
        var imaginary = 0.0
        for (index, sample) in samples.enumerated() {
            real += Double(sample) * cos(Double(index) * step)
            imaginary += Double(sample) * sin(Double(index) * step)
        }
        return 2 * hypot(real, imaginary) / Double(samples.count)
    }

    @discardableResult
    static func runFFmpeg(_ arguments: [String]) throws -> Data {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        guard let ffmpeg = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("ffmpeg is required to generate or analyze the test media")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-hide_banner", "-nostdin", "-v", "error"] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return data
    }
}
