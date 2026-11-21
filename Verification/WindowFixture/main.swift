import AppKit
import AVFoundation

@MainActor
private final class SampleView: NSView {
    private let startedAt = ProcessInfo.processInfo.systemUptime
    private var clicks = 0

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.09, green: 0.16, blue: 0.26, alpha: 1).setFill()
        bounds.fill()
        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        let x = 30 + (bounds.width - 60) * (0.5 + 0.47 * sin(elapsed * 2))
        NSColor.systemTeal.setFill()
        NSBezierPath(ovalIn: CGRect(x: x - 14, y: 78, width: 28, height: 28)).fill()
        for (index, fraction) in [0.25, 0.75].enumerated() {
            let center = CGPoint(x: bounds.width * fraction, y: bounds.midY)
            NSColor.systemOrange.setStroke()
            let ring = NSBezierPath(ovalIn: CGRect(x: center.x - 39, y: center.y - 39, width: 78, height: 78))
            ring.lineWidth = 4
            ring.stroke()
            draw(index == 0 ? "A" : "B", at: CGPoint(x: center.x - 10, y: center.y - 17), size: 26)
        }
        draw(String(format: "SREC QA     %06.2f s     clicks %d", elapsed, clicks),
             at: CGPoint(x: 24, y: bounds.height - 56), size: 23)
    }

    private func draw(_ text: String, at point: CGPoint, size: CGFloat) {
        (text as NSString).draw(at: point, withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white
        ])
    }

    override func mouseDown(with event: NSEvent) {
        clicks += 1
        window?.title = "SREC QA · clicks \(clicks)"
        needsDisplay = true
    }
}

@MainActor
private final class Fixture: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var timer: Timer?
    private var engine: AVAudioEngine?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Refuse an ambiguous target even if another copy was opened by hand.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: "local.srec.sample")
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated }
        guard others.isEmpty else { fputs("A SREC QA window is already running.\n", stderr); exit(2) }
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 420),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "SREC QA · clicks 0"
        window.contentView = SampleView()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(timeInterval: 1 / 30, target: self, selector: #selector(refresh),
                                     userInfo: nil, repeats: true)
        if CommandLine.arguments.contains("--audio") {
            do { try startTestTone() }
            catch { fputs("Could not start fixture audio: \(error)\n", stderr); exit(3) }
        }
    }

    @objc private func refresh() { window.contentView?.needsDisplay = true }

    /// The output is generated in memory; there is no microphone input or media file.
    private func startTestTone() throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
        buffer.frameLength = buffer.frameCapacity
        let samples = buffer.floatChannelData![0]
        for index in 0..<Int(buffer.frameLength) {
            let t = Double(index) / format.sampleRate
            samples[index] = Float(0.055 * sin(2 * .pi * 440 * t) * pow(sin(.pi * t), 2))
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        try engine.start()
        player.play()
        self.engine = engine
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate(); engine?.stop() }
}

@main
private enum SampleMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Fixture()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
