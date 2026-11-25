import Foundation
import RecorderCore

/// Procedurally synthesized, copyright-clean 48 kHz 16-bit stereo studio micro-SFX
/// designed to give motion components tactile acoustic presence without ever
/// masking human speech.
enum StudioMicroSFXKind: String, CaseIterable, Codable, Sendable {
    case softWhoosh
    case glassTap
    case silkPop
    case tactileKeyClick
    case counterShimmer
    case warmResolve

    var durationSeconds: Double {
        switch self {
        case .softWhoosh: 0.42
        case .glassTap: 0.24
        case .silkPop: 0.20
        case .tactileKeyClick: 0.13
        case .counterShimmer: 0.56
        case .warmResolve: 0.68
        }
    }

    var defaultVolume: Double {
        switch self {
        case .softWhoosh: 0.22
        case .glassTap: 0.20
        case .silkPop: 0.19
        case .tactileKeyClick: 0.26
        case .counterShimmer: 0.18
        case .warmResolve: 0.23
        }
    }
}

enum StudioMicroSFXLibrary {
    private static let sampleRate = 48_000
    private static let formatVersion = "v1"

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SREC/MotionSFX-\(formatVersion)", isDirectory: true)
    }

    /// Ensures the synthesized WAV file exists on disk and returns a ready-to-bind
    /// `VisualClipSound` for `AnimationClip.soundtrack`.
    static func visualSound(for kind: StudioMicroSFXKind, volumeScale: Double = 1.0) -> VisualClipSound? {
        guard let url = try? ensureAudioFile(for: kind) else { return nil }
        let volume = min(max(kind.defaultVolume * volumeScale, 0.04), 0.65)
        return VisualClipSound(path: url.path, volume: volume, fadeIn: 0.006, fadeOut: 0.04)
    }

    static func ensureAudioFile(for kind: StudioMicroSFXKind) throws -> URL {
        let dir = cacheDirectory
        let file = dir.appendingPathComponent("\(kind.rawValue).wav")
        if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 512 {
            return file
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = synthesizeWAV(for: kind)
        try data.write(to: file, options: .atomic)
        return file
    }

    private static func synthesizeWAV(for kind: StudioMicroSFXKind) -> Data {
        let frameCount = max(Int((kind.durationSeconds * Double(sampleRate)).rounded()), 128)
        var pcm = [Int16](repeating: 0, count: frameCount * 2)
        var rngState: UInt64 = 0x9E37_79B9_7F4A_7C15 ^ UInt64(kind.rawValue.hashValue.magnitude)
        var lowpassL = 0.0
        var lowpassR = 0.0

        func nextNoise() -> Double {
            rngState ^= rngState >> 12
            rngState ^= rngState << 25
            rngState ^= rngState >> 27
            let raw = rngState &* 0x2545_F491_4F6C_DD1D
            return Double(Int64(bitPattern: raw)) / Double(Int64.max)
        }

        for i in 0..<frameCount {
            let t = Double(i) / Double(sampleRate)
            let norm = Double(i) / Double(frameCount)
            var left = 0.0
            var right = 0.0

            switch kind {
            case .softWhoosh:
                // Warm aerodynamic filtered sweep with subtle stereo pan
                let env = sin(Double.pi * pow(norm, 0.72)) * exp(-norm * 1.65)
                let cutoff = 0.035 + 0.14 * sin(Double.pi * norm)
                lowpassL += cutoff * (nextNoise() - lowpassL)
                lowpassR += cutoff * (nextNoise() - lowpassR)
                let sub = sin(2.0 * .pi * (140 + 190 * norm) * t) * 0.22
                let pan = 0.35 + 0.30 * norm
                left = (lowpassL * 0.85 + sub) * env * (1.0 - pan * 0.35)
                right = (lowpassR * 0.85 + sub) * env * (0.65 + pan * 0.35)

            case .glassTap:
                // Warm Apple-like glass marimba overtone tap
                let attack = min(t / 0.003, 1.0)
                let decay1 = exp(-t * 24.0)
                let decay2 = exp(-t * 42.0)
                let f0 = 880.0
                let tone = sin(2.0 * .pi * f0 * t) * 0.58 * decay1
                    + sin(2.0 * .pi * (f0 * 2.0) * t + 0.3) * 0.24 * decay2
                    + sin(2.0 * .pi * (f0 * 2.99) * t) * 0.08 * exp(-t * 65.0)
                left = tone * attack * 0.65
                right = tone * attack * 0.68

            case .silkPop:
                // Critically-damped pitch-rising soft droplet pop
                let attack = min(t / 0.0025, 1.0)
                let decay = exp(-t * 28.0)
                let phase = 2.0 * .pi * (310.0 * t + 420.0 * t * t / max(kind.durationSeconds, 0.05))
                let sig = sin(phase) * attack * decay * 0.62
                left = sig
                right = sig * 0.96

            case .tactileKeyClick:
                // Lubricated PBT mechanical keycap thock (transient + low body resonance)
                let clickEnv = exp(-t * 140.0)
                let bodyEnv = min(t / 0.002, 1.0) * exp(-t * 46.0)
                lowpassL += 0.32 * (nextNoise() - lowpassL)
                let thock = sin(2.0 * .pi * 215.0 * t) * 0.55 * bodyEnv
                    + sin(2.0 * .pi * 1120.0 * t) * 0.22 * clickEnv
                    + lowpassL * 0.38 * clickEnv
                left = thock * 0.72
                right = thock * 0.70

            case .counterShimmer:
                // Precision horological micro-ticks resolving into a gentle harmonic
                let tickRate = 24.0 * (1.0 - 0.45 * norm)
                let tickPhase = (t * tickRate).truncatingRemainder(dividingBy: 1.0)
                let tick = exp(-tickPhase * 22.0) * sin(2.0 * .pi * 1480.0 * t) * (1.0 - norm * 0.75) * 0.26
                let resolveStart = 0.22
                let resolveEnv = t > resolveStart ? min((t - resolveStart) / 0.02, 1.0) * exp(-(t - resolveStart) * 8.5) : 0.0
                let chord = (sin(2.0 * .pi * 659.25 * t) + 0.6 * sin(2.0 * .pi * 987.77 * t)) * resolveEnv * 0.28
                left = tick + chord * 0.95
                right = tick * 0.92 + chord

            case .warmResolve:
                // Warm acoustic fifth + ninth resolve shimmer for end cards
                let attack = min(t / 0.018, 1.0)
                let decay = exp(-t * 5.2)
                let c5 = sin(2.0 * .pi * 523.25 * t) * 0.38
                let g5 = sin(2.0 * .pi * 783.99 * t + 0.2) * 0.28
                let d6 = sin(2.0 * .pi * 1174.66 * t + 0.5) * 0.16 * exp(-t * 8.0)
                left = (c5 + g5 * 0.85 + d6) * attack * decay * 0.68
                right = (c5 * 0.92 + g5 + d6 * 0.9) * attack * decay * 0.68
            }

            let clampedL = min(max(left, -0.95), 0.95)
            let clampedR = min(max(right, -0.95), 0.95)
            pcm[i * 2] = Int16((clampedL * Double(Int16.max)).rounded())
            pcm[i * 2 + 1] = Int16((clampedR * Double(Int16.max)).rounded())
        }

        return encodeWAV16Stereo(samples: pcm, sampleRate: UInt32(sampleRate))
    }

    private static func encodeWAV16Stereo(samples: [Int16], sampleRate: UInt32) -> Data {
        let channels: UInt16 = 2
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataBytes = UInt32(samples.count * MemoryLayout<Int16>.size)
        let riffChunkSize = 36 + dataBytes

        var header = Data(capacity: 44 + Int(dataBytes))
        func appendASCII(_ s: String) { header.append(contentsOf: s.utf8) }
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { header.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(riffChunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataBytes)

        samples.withUnsafeBufferPointer { buffer in
            header.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buffer.baseAddress)?.assumingMemoryBound(to: UInt8.self),
                count: Int(dataBytes)
            ))
        }
        return header
    }
}
