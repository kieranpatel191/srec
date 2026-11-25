import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import SRECApp
import RecorderCore

@Suite("Director 0.17 Multimodal Vision, Retake Slayer & Smart Camera Choreography Tests")
struct DirectorMultimodalEngineTests {

    @Test("Vision OCR recognizes clicked UI button label and bounding box near pointer click")
    func visionButtonRecognitionNearClick() throws {
        let width = 1280, height = 720
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to allocate CGContext")
            return
        }
        ctx.setFillColor(CGColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Draw a crisp button at top-right (x: 920..1160, top-y: 120..184 => CG bottom-y: 536..600)
        let btnRect = CGRect(x: 920, y: 536, width: 240, height: 64)
        ctx.setFillColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1))
        ctx.fill(btnRect)

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 34, weight: .bold),
            .foregroundColor: NSColor.black,
        ]
        NSString(string: "Export MP4").draw(at: NSPoint(x: 948, y: 548), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        let cgImage = try #require(ctx.makeImage())
        // Click inside button in top-left normalized coordinates: x ~ 1040/1280 = 0.8125, y ~ (720-568)/720 = 0.211
        let clickPoint = NormalizedPoint(x: 0.812, y: 0.211)
        let recognized = SRECDirectorVisionAnalyzer.recognizeNearestControl(in: cgImage, near: clickPoint)
        #expect(recognized != nil)
        #expect(recognized?.label.lowercased().contains("export") == true)
    }

    @Test("RetakeAndFillerDetector catches prefix retakes, standalone fillers, and generates jump-cut camouflage")
    func retakeAndFillerDetection() {
        let cues: [SOPCCardNarration] = [
            .init(start: 0.5, end: 2.1, text: "我们今天先来看一下那个"),
            .init(start: 2.5, end: 5.4, text: "我们今天先来看一下自动编排的核心流程"),
            .init(start: 5.9, end: 6.4, text: "呃那个"),
            .init(start: 6.8, end: 9.8, text: "点击右上角即可一键应用到时间线"),
        ]
        let proposals = RetakeAndFillerDetector.analyze(
            narration: cues,
            pointerEvents: [],
            duration: 12.0
        )
        #expect(proposals.count == 2)
        #expect(proposals[0].kind == .retake)
        #expect(proposals[0].removedText == "我们今天先来看一下那个")
        #expect(proposals[0].keptText.contains("自动编排"))
        #expect(proposals[1].kind == .filler)

        let camZooms = RetakeAndFillerDetector.jumpCutCamouflageZooms(
            appliedCutsDescending: [(5.88, 6.42), (0.48, 2.45)],
            resultingDuration: 9.5,
            existingZooms: [],
            occupiedOverlays: []
        )
        #expect(!camZooms.isEmpty)
        #expect(abs((camZooms.first?.scale ?? 0) - 1.13) < 0.01)
    }

    @Test("SmartCameraChoreographer generates magnetic PiP avoidance glides and pure-narration breathing")
    func smartCameraPiPAvoidanceAndBreathing() {
        var project = RecorderProject()
        project.media = ProjectMediaManifest(
            screen: ProjectMediaReference(relativePath: "screen.mov"),
            camera: ProjectMediaReference(relativePath: "camera.mov")
        )
        project.camera.isHidden = false
        project.camera.position = NormalizedPoint(x: 0.86, y: 0.82)
        project.camera.size = 0.28

        // Pointer clicks right inside bottom-right camera quadrant at t=2.0..2.8, then long pure narration at t=5.0..9.6
        let pointers: [PointerEventRecord] = [
            .init(time: 2.0, location: NormalizedPoint(x: 0.85, y: 0.81), kind: .leftClick),
            .init(time: 2.4, location: NormalizedPoint(x: 0.84, y: 0.83), kind: .move),
            .init(time: 2.8, location: NormalizedPoint(x: 0.88, y: 0.80), kind: .leftClick),
        ]
        let narration: [SOPCCardNarration] = [
            .init(start: 5.0, end: 9.6, text: "接下来我们详细聊一聊为什么这套视觉系统在任何屏幕背景下都能保持通透清晰"),
        ]

        let cameraClips = SmartCameraChoreographer.planCameraMotions(
            project: project,
            duration: 12.0,
            narration: narration,
            pointerEvents: pointers,
            existingClips: []
        )
        #expect(cameraClips.count == 2)
        // First clip avoids bottom-right corner
        let avoidTarget = cameraClips[0].target.position
        let distFromBlockedCorner = hypot(avoidTarget.x - 0.86, avoidTarget.y - 0.82)
        #expect(distFromBlockedCorner > 0.45)
        // Second clip enlarges speaker during pure narration
        #expect(cameraClips[1].target.size > project.camera.size * 1.2)

        let screen3D = SmartCameraChoreographer.plan3DScreenHighlights(
            visualClicks: [
                .init(id: "vision-1", time: 2.0, clickLocation: NormalizedPoint(x: 0.82, y: 0.30), recognizedLabel: "导出 MP4", confidence: 0.92),
            ],
            duration: 12.0,
            existing3D: [],
            occupiedOverlays: []
        )
        #expect(screen3D.count == 1)
        #expect(screen3D[0].focusEffect != nil)
    }
}
