import CoreImage
import Foundation
import Testing
@testable import SRECApp
import RecorderCore

@Suite("Director 0.16 Design System, Brand Manager & Kinetic Subtitle Tests")
struct DirectorDesignSystemTests {

    @Test("BrandIdentityStore includes Clean None & SOPC presets and supports full custom CRUD")
    @MainActor
    func brandIdentityStoreCRUD() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("srec-brand-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = BrandIdentityStore(storageDirectory: tempDir)
        #expect(store.allProfiles.count == 2)
        #expect(store.allProfiles[0].id == BrandIdentityProfile.cleanNoneID)
        #expect(!store.allProfiles[0].showsSignature)
        #expect(store.allProfiles[1].id == BrandIdentityProfile.sopcPresetID)
        #expect(store.allProfiles[1].name == "SOPC")
        #expect(store.allProfiles[1].logoDataURI?.hasPrefix("data:image/png;base64,") == true)

        let custom = try store.addCustomProfile(
            name: "老狗科技频道",
            subtitle: "@dogsc_studio",
            accentHex: "10b981",
            selectImmediately: true
        )
        #expect(store.selectedProfile.id == custom.id)
        #expect(custom.accentHex == "#10B981")

        try store.updateProfile(
            id: custom.id,
            name: "老狗 AI 实验室",
            subtitle: "@dogsc_ai",
            accentHex: "#F59E0B"
        )
        #expect(store.selectedProfile.name == "老狗 AI 实验室")
        #expect(store.selectedProfile.accentHex == "#F59E0B")

        let reloaded = BrandIdentityStore(storageDirectory: tempDir)
        #expect(reloaded.customProfiles.count == 1)
        #expect(reloaded.customProfiles[0].name == "老狗 AI 实验室")

        try reloaded.deleteProfile(id: custom.id)
        #expect(reloaded.customProfiles.isEmpty)
    }

    @Test("StudioMicroSFXLibrary synthesizes valid 48kHz stereo WAV waveforms for all 6 kinds")
    func microSFXSynthesis() throws {
        for kind in StudioMicroSFXKind.allCases {
            let url = try StudioMicroSFXLibrary.ensureAudioFile(for: kind)
            let data = try Data(contentsOf: url)
            #expect(data.count > 4_096)
            #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
            #expect(String(decoding: data[8..<12], as: UTF8.self) == "WAVE")
            let sound = StudioMicroSFXLibrary.visualSound(for: kind)
            #expect(sound != nil)
            #expect((sound?.volume ?? 0) > 0.05 && (sound?.volume ?? 1) < 0.5)
        }
    }

    @Test("All 6 Art Styles x 10 Motion Components generate valid deterministic .dmhtml and insert cleanly")
    @MainActor
    func allSixtyMotionComponentsGenerateAndInsert() async throws {
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent("srec-motion-pkg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }

        for style in SRECMotionArtStyle.allCases {
            for kind in SRECMotionComponentKind.allCases {
                let cleanPayload = MotionDesignSystem.defaultPayload(
                    kind: kind,
                    style: style,
                    brand: .cleanNone,
                    stepOrdinal: 2
                )
                let cleanHTML = MotionDesignSystem.buildHTML(for: cleanPayload)
                #expect(cleanHTML.contains("name=\"dogsc-duration\""))
                #expect(cleanHTML.contains("id=\"dogsc-params\""))
                #expect(cleanHTML.contains("window.dogsc"))
                #expect(cleanHTML.contains("seek(t)"))
                // Clean None omits brand signature chip
                if kind == .heroOpener || kind == .chapterPill || kind == .summaryCTA {
                    #expect(!cleanHTML.contains("id=\"brand-chip\""))
                }

                let sopcPayload = MotionDesignSystem.defaultPayload(
                    kind: kind,
                    style: style,
                    brand: .sopcPreset,
                    stepOrdinal: 1
                )
                let sopcHTML = MotionDesignSystem.buildHTML(for: sopcPayload)
                if kind == .heroOpener || kind == .chapterPill || kind == .summaryCTA {
                    #expect(sopcHTML.contains("SOPC"))
                    #expect(sopcHTML.contains("id=\"brand-chip\""))
                }
            }
        }

        let store = EditorStore(document: .init(project: RecorderProject()))
        let insertedID = try MotionDesignSystem.insert(
            payload: MotionDesignSystem.defaultPayload(
                kind: .spotlightCallout,
                style: .cupertinoGlass,
                brand: .sopcPreset
            ),
            in: store,
            package: package,
            at: 1.5,
            outputDuration: 12.0,
            enableMicroSFX: true
        )
        let clip = try #require(store.project.timeline.animationClips.first(where: { $0.id == insertedID }))
        #expect(MotionDesignSystem.componentKind(forSourcePath: clip.sourcePath) == .spotlightCallout)
        #expect(clip.soundtrack != nil)
        let dmhtmlURL = package.appendingPathComponent(clip.sourcePath)
        #expect(HTMLMotion.declaredDuration(path: dmhtmlURL.path) == 3.6)
        #expect(!HTMLMotion.declaredParams(path: dmhtmlURL.path).isEmpty)

        // Real WebKit pixel verification across entrance -> settled hold -> smooth optical exit
        let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
        func maxAlpha(at time: Double) async -> UInt8 {
            guard let ci = await HTMLMotion.image(
                path: dmhtmlURL.path,
                properties: [:],
                time: time,
                pixelSize: CGSize(width: 640, height: 360),
                edits: [:]
            ) else { return 0 }
            let w = 160, h = 90
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let scaled = ci.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / max(ci.extent.width, 1),
                                                              y: CGFloat(h) / max(ci.extent.height, 1)))
            ciCtx.render(scaled, toBitmap: &rgba, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            var peak: UInt8 = 0
            for idx in stride(from: 3, to: rgba.count, by: 4) where rgba[idx] > peak {
                peak = rgba[idx]
            }
            return peak
        }

        let settledPeakAlpha = await maxAlpha(at: 1.50)
        let nearEndExitPeakAlpha = await maxAlpha(at: 3.56)
        #expect(settledPeakAlpha > 180)
        #expect(nearEndExitPeakAlpha < settledPeakAlpha)
    }

    @Test("Kinetic Subtitle Engine v2 renders all 4 modes and smoothly avoids bottom pointer activity")
    func kineticSubtitleModesAndAvoidance() {
        let canvas = CGSize(width: 1920, height: 1080)
        let rect = CGRect(origin: .zero, size: canvas)
        for mode in SubtitleKineticMode.allCases {
            let style = SubtitleStyle(
                fontScale: 0.036,
                bottomMargin: 0.06,
                backgroundOpacity: 0.72,
                entrance: .rise,
                kineticMode: mode,
                accentColor: HexColor(rgb24: 0x38BDF8),
                autoAvoidBottomActivity: true
            )
            let scene = FrameSubtitleScene(
                cueID: UUID(),
                text: "一键提速 3.8x 并按下 ⌘K 呼出精修",
                secondaryText: "Boost workflow by 3.8x with ⌘K",
                style: style,
                elapsed: 0.65,
                remaining: 1.4,
                pointerInBottomZone: false
            )
            let rendered = SubtitleRasterizer.image(for: scene, canvasRect: rect)
            #expect(rendered != nil)
            #expect((rendered?.extent.width ?? 0) > 100)
        }

        let avoidStyle = SubtitleStyle(bottomMargin: 0.06, kineticMode: .minimalAir, autoAvoidBottomActivity: true)
        let normalScene = FrameSubtitleScene(
            cueID: UUID(), text: "底部按钮操作演示", style: avoidStyle,
            elapsed: 0.5, remaining: 1.5, pointerInBottomZone: false
        )
        let avoidedScene = FrameSubtitleScene(
            cueID: normalScene.cueID, text: "底部按钮操作演示", style: avoidStyle,
            elapsed: 0.5, remaining: 1.5, pointerInBottomZone: true
        )
        let normalBox = SubtitleRasterizer.boxRect(for: normalScene, canvasSize: canvas)
        let avoidedBox = SubtitleRasterizer.boxRect(for: avoidedScene, canvasSize: canvas)
        #expect(normalBox != nil && avoidedBox != nil)
        // Top-left canvas coordinates: avoided box lifts higher on screen -> smaller minY!
        #expect((avoidedBox?.minY ?? 1080) < (normalBox?.minY ?? 0) - 100)
    }
}
