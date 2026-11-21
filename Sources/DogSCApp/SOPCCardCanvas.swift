import AppKit
import ImageIO
import RecorderCore
import SwiftUI

enum SOPCCardInspectorMode: Hashable {
    case create(anchor: Double)
    case edit(UUID)
}

enum SOPCCardFrameSource: Equatable {
    case recorded(URL, sourceTime: Double)
    case playhead(Double)

    var time: Double {
        switch self {
        case let .recorded(_, time), let .playhead(time): return time
        }
    }
}

struct SOPCCardContentPreview {
    let owner: UUID
    let at: Double
    let left: SOPCCardFrameSource
    let right: SOPCCardFrameSource
    let leftTitle: String
    let rightTitle: String
}

/// The editor owns this state so closing an inspector does not interrupt an
/// accepted edit. Source and clip identity are checked again at commit time.
@MainActor
final class SOPCCardCanvas: ObservableObject {
    @Published var content: SOPCCardContentPreview?
    @Published private(set) var progress: String?
    private var job: Task<Void, Never>?

    struct EvidenceKey: Equatable {
        let request: EditorMediaRequest
        let language: String
        let subtitles: [SubtitleCue]
        let audio: AudioStyle
        let overrides: [UUID: PrimarySegmentAudioOverrides]

        init(media: EditorPreparedMedia, project: RecorderProject, language: String) {
            var recording = media.request
            // Transcript export is voice-only, and frames come from the source
            // programme. Silent card overlays still rebuild playback's mix.
            recording.audioClips = []
            recording.speech = []
            request = recording
            self.language = language
            subtitles = project.timeline.subtitleCues
            audio = project.audio
            overrides = project.timeline.primarySegmentAudioOverrides
        }
    }

    // Local evidence belongs to this editor. Inserting an overlay does not
    // change the narration or the primary programme used to sample frames.
    var analysisCache: (key: EvidenceKey, evidence: SOPCCardEvidence)?

    func begin(_ progress: String, operation: @escaping @MainActor () async -> Void) {
        guard job == nil else { return }
        self.progress = progress
        job = Task { @MainActor in
            await operation()
            self.progress = nil
            self.job = nil
        }
    }

    func cancel() { job?.cancel() }

    func clear(_ owner: UUID) {
        if content?.owner == owner { content = nil }
    }
}

struct SOPCCardFrame: View {
    @ObservedObject var media: EditorMediaSession
    let source: SOPCCardFrameSource
    @State private var image: CGImage?

    private struct Request: Equatable {
        let source: SOPCCardFrameSource
        let generation: UInt64?
    }

    var body: some View {
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }
        .task(id: Request(source: source, generation: media.prepared?.generation)) {
            let next: CGImage?
            switch source {
            case let .recorded(url, _):
                let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil)
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceCreateThumbnailWithTransform: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 800]
                next = imageSource.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
            case let .playhead(time):
                next = await media.thumbnail(atOutputTime: min(max(0, time), max(0, media.outputDuration - 0.001)))
            }
            guard !Task.isCancelled else { return }
            image = next
        }
    }
}

struct SOPCCardCanvasOverlay: View {
    @ObservedObject var canvas: SOPCCardCanvas
    @ObservedObject var media: EditorMediaSession
    @ObservedObject var playback: EditorPlaybackController

    var body: some View {
        if let content = canvas.content, !playback.isPlaying {
            SOPCCardPausedPreview(clock: playback.restingClock, content: content, media: media)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct SOPCCardPausedPreview: View {
    @ObservedObject var clock: EditorPlaybackRestingClock
    let content: SOPCCardContentPreview
    @ObservedObject var media: EditorMediaSession

    var body: some View {
        if abs(clock.time - content.at) > 0.04 {
            // A card already on the timeline might cover the frame the user
            // wants to sample. Always show the underlying source while seeking.
            SOPCCardFrame(media: media, source: .playhead(clock.time))
        } else {
            GeometryReader { box in
                let width = min(box.size.width, box.size.height * 16 / 9)
                let height = width * 9 / 16
                let unit = width / 1280
                ZStack {
                    Color.black
                    VStack(alignment: .leading, spacing: 18 * unit) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(appLocalized("操作对照")).font(.system(size: max(13, 42 * unit), weight: .semibold))
                            Spacer()
                            Text("SOPC").font(.system(size: max(9, 20 * unit), weight: .semibold))
                        }
                        Rectangle().frame(height: max(1, unit))
                        HStack(alignment: .top, spacing: 26 * unit) {
                            item(content.left, title: content.leftTitle, unit: unit)
                            item(content.right, title: content.rightTitle, unit: unit)
                        }
                    }
                    .padding(.horizontal, 50 * unit)
                    .frame(width: width, height: height)
                    .foregroundStyle(Color(white: 0.12))
                    .background(Color(red: 0.98, green: 0.975, blue: 0.953))
                    .overlay(alignment: .bottomLeading) {
                        Text(appLocalized("内容预览"))
                            .font(.system(size: max(9, 16 * unit))).foregroundStyle(Color(white: 0.35))
                            .padding(18 * unit)
                    }
                }
                .frame(width: box.size.width, height: box.size.height)
            }
        }
    }

    private func item(_ source: SOPCCardFrameSource, title: String, unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * unit) {
            SOPCCardFrame(media: media, source: source)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10 * unit))
            Text(title).font(.system(size: max(11, 27 * unit), weight: .medium))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
