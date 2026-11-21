import AVFoundation
import Foundation
import os
import RecorderCore

protocol SystemAudioTapDevice: AnyObject, Sendable {
    func start() throws
    func stop() throws
}

@available(macOS 14.2, *)
extension CoreAudioSystemAudioTap: SystemAudioTapDevice {}

/// One HAL graph for one audition or recording. Creating an IOProc or starting
/// the device can wait indefinitely for a TCC decision. Its serial queue owns
/// the device through destruction, even when the initiating run has gone away.
final class SystemAudioTapSession: @unchecked Sendable {
    private enum Phase {
        case idle
        case starting(CheckedContinuation<Void, any Error>)
        case active
        case stopping([CheckedContinuation<Void, any Error>])
        case stopped
    }
    private let phase = OSAllocatedUnfairLock(initialState: Phase.idle)
    private let gate = CaptureCancellationFlag()
    private let queue = DispatchQueue(label: "local.srec.app.system-audio-session", qos: .userInitiated)
    // Accessed only on queue.
    private var device: (any SystemAudioTapDevice)?

    @available(macOS 14.2, *)
    func start(scope: SystemAudioScope, bundleIdentifier: String?,
               receive: @escaping @Sendable (CMSampleBuffer) -> Void) async throws {
        let gate = self.gate
        try await start {
            try CoreAudioSystemAudioTap(scope: scope, selectedApplicationBundleIdentifier: bundleIdentifier) { sample in
                if !gate.isCancelled { receive(sample) }
            }
        }
    }

    func start(makeDevice: @escaping @Sendable () throws -> any SystemAudioTapDevice) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Void, any Error>) in
                let accepted = phase.withLock { phase in
                    guard case .idle = phase else { return false }
                    phase = .starting(waiting)
                    return true
                }
                guard accepted else { waiting.resume(throwing: CancellationError()); return }
                queue.async { [self] in
                    do {
                        guard !gate.isCancelled else { return }
                        let created = try makeDevice()
                        guard !gate.isCancelled else { return }
                        try created.start()
                        device = created
                        if !finishStart(.success(())) {
                            try? created.stop()
                            device = nil
                        }
                    } catch {
                        _ = finishStart(.failure(error))
                    }
                }
            }
            try Task.checkCancellation()
        } onCancel: { self.cancelPendingStart() }
    }

    @discardableResult private func finishStart(_ result: Result<Void, any Error>) -> Bool {
        let waiting = phase.withLock { phase -> CheckedContinuation<Void, any Error>? in
            guard case let .starting(waiting) = phase else { return nil }
            switch result {
            case .success: phase = .active
            case .failure: phase = .stopped
            }
            return waiting
        }
        waiting?.resume(with: result)
        return waiting != nil
    }

    private func cancelPendingStart() {
        gate.cancel()
        let waiting = phase.withLock { phase -> CheckedContinuation<Void, any Error>? in
            switch phase {
            case .idle: phase = .stopped; return nil
            case let .starting(waiting): phase = .stopped; return waiting
            case .active, .stopping, .stopped: return nil
            }
        }
        waiting?.resume(throwing: CancellationError())
    }

    func stop() async throws {
        cancelPendingStart()
        try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Void, any Error>) in
            let shouldStop = phase.withLock { phase in
                switch phase {
                case .active:
                    phase = .stopping([waiting])
                    return true
                case var .stopping(waiters):
                    waiters.append(waiting)
                    phase = .stopping(waiters)
                    return false
                default:
                    waiting.resume()
                    return false
                }
            }
            guard shouldStop else { return }
            queue.async { [self] in
                let result: Result<Void, any Error> = Result { if let device { try device.stop() } }
                device = nil
                let waiters = phase.withLock { phase -> [CheckedContinuation<Void, any Error>] in
                    guard case let .stopping(waiters) = phase else { return [] }
                    phase = .stopped
                    return waiters
                }
                for waiter in waiters { waiter.resume(with: result) }
            }
        }
    }
}
