import Foundation
import RecorderCore

enum TutorialRecipeApplication {
    private static func stepLabel(_ ordinal: Int) -> String {
        String(format: appLocalized("步骤 %02d"), ordinal)
    }

    private static func sceneText(_ item: TutorialRecipeItem) -> MotionSceneText {
        MotionSceneText(title: item.title, detail: item.detail, brand: "SOPC")
    }

    private static func sceneKind(_ kind: TutorialRecipeKind) -> MotionSceneKind? {
        switch kind {
        case .chapter: .chapter
        case .summary: .brandSummary
        case .step: nil
        }
    }

    private static func existingStepNumber(in project: RecorderProject) -> Int {
        project.timeline.animationClips.compactMap { clip in
            guard TutorialOverlayPreset.preset(for: clip.sourcePath) == .step,
                  case let .string(value) = clip.properties["步骤"],
                  let number = value.split(separator: " ").last.flatMap({ Int($0) }) else { return nil }
            return number
        }.max() ?? 0
    }

    /// Fixed-size motion scenes use their authored stage. Native steps use
    /// the same 1080 CSS-pixel short edge as HTMLMotion.viewport(for:).
    /// User text is inserted as HTML text, never evaluated as JavaScript.
    static func previewHTML(_ item: TutorialRecipeItem, stepNumber: Int,
                            runtime: SOPCComparisonRuntime = .bundled) throws -> String {
        var html: String
        let layout: String
        if let kind = sceneKind(item.kind) {
            html = try MotionSceneEngine.filledHTML(String(decoding: kind.template, as: UTF8.self), text: sceneText(item))
            layout = "const w = 1280, h = 720, scale = Math.min(innerWidth / w, innerHeight / h);"
            let mark = Data(PackageResources.SceneMark_png).base64EncodedString()
            html = html.replacingOccurrences(of: "src=\"assets/brand.png\"", with: "src=\"data:image/png;base64,\(mark)\"")
            let script = try Data(contentsOf: runtime.directory.appendingPathComponent("gsap.min.js")).base64EncodedString()
            html = html.replacingOccurrences(of: "src=\"assets/gsap.min.js\"", with: "src=\"data:text/javascript;base64,\(script)\"")
        } else {
            layout = """
            const scale = Math.min(innerWidth, innerHeight) / 1080;
            const w = Math.round(innerWidth / scale), h = Math.round(innerHeight / scale);
            """
            // Viewport units in the original step refer to its full-resolution
            // CSS stage, not the small inspector window displaying the draft.
            html = String(decoding: TutorialOverlayPreset.step.source, as: UTF8.self)
                .replacingOccurrences(of: "38vw", with: "38cqw")
            func escape(_ value: String) -> String {
                value.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
            }
            html = html.replacingOccurrences(of: ">步骤 01</b>", with: ">\(escape(stepLabel(stepNumber)))</b>")
                .replacingOccurrences(of: ">打开项目</span>", with: ">\(escape(item.title))</span>")
        }
        let fit = """
        <style>html{overflow:hidden}body{position:absolute;margin:0;container-type:size;transform-origin:0 0}</style>
        <script>
        const fitRecipe = () => {
          if (innerWidth < 1 || innerHeight < 1) return;
          \(layout)
          Object.assign(document.body.style, {width:w+'px', height:h+'px', transform:'scale('+scale+')'});
        };
        window.addEventListener('resize',fitRecipe); fitRecipe();
        window.__timelines?.main?.play(0);
        </script>
        """
        return html.replacingOccurrences(of: "</body></html>", with: fit + "</body></html>")
    }

    /// Stage the whole recipe away from the live document. Autosave and undo
    /// see one timeline replacement, after all its referenced files exist.
    @MainActor
    static func apply(_ items: [TutorialRecipeItem], in store: EditorStore, package: URL,
                      expectedRevision: UInt64, duration: Double, runtime: SOPCComparisonRuntime = .bundled,
                      progress: (Int, Int) -> Void = { _, _ in },
                      beforeCommit: ([UUID]) throws -> Void = { _ in }, validate: () throws -> Void = {}) async throws {
        let project = store.project
        func checkCurrent() throws {
            try Task.checkCancellation()
            try validate()
            guard store.revision == expectedRevision, store.project == project else {
                throw SOPCComparisonError(appLocalized("工程已更改，请重新生成教程方案。"))
            }
        }
        try checkCurrent()
        let selected = items.filter(\.isSelected).sorted { $0.start < $1.start }
        try TutorialRecipePlanner.validate(selected, duration: duration, occupied: TutorialRecipePlanner.occupied(in: project.timeline))

        let fm = FileManager.default
        let stage = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: package, create: true)
        defer { try? fm.removeItem(at: stage) }
        let draft = EditorStore(document: .init(project: project))
        var assets: [String] = []
        var step = existingStepNumber(in: project)
        for (index, item) in selected.enumerated() {
            progress(index + 1, selected.count)
            try checkCurrent()
            let path: String
            if let kind = sceneKind(item.kind) {
                let id = try await MotionSceneEngine.apply(.create(kind, time: item.start, duration: duration),
                    text: sceneText(item), store: draft, package: stage, runtime: runtime, validate: checkCurrent)
                guard let clip = draft.project.timeline.videoClips.first(where: { $0.id == id }),
                      abs(clip.timing.startTime - item.start) < 0.001,
                      abs(clip.timing.duration - item.duration) < 0.05 else {
                    throw SOPCComparisonError(appLocalized("动效渲染时长与方案不一致，请重试。"))
                }
                path = clip.sourcePath
            } else {
                step += 1
                let id = try TutorialOverlayPreset.step.insert(in: draft, package: stage, at: item.start, outputDuration: duration)
                var timeline = draft.project.timeline
                guard let i = timeline.animationClips.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileReadCorruptFile) }
                timeline.animationClips[i].properties["步骤"] = .string(stepLabel(step))
                timeline.animationClips[i].properties["标题"] = .string(item.title)
                path = timeline.animationClips[i].sourcePath
                try draft.replaceTimeline(with: timeline)
            }
            assets.append((path as NSString).deletingLastPathComponent)
        }

        try checkCurrent()
        let root = package.standardizedFileURL.resolvingSymlinksInPath()
        var published: [URL] = []
        var createdParents: [URL] = []
        var committed = false
        defer {
            if !committed {
                for asset in published.reversed() { try? fm.removeItem(at: asset) }
                for dir in createdParents.reversed() where (try? fm.contentsOfDirectory(atPath: dir.path).isEmpty) == true {
                    try? fm.removeItem(at: dir)
                }
            }
        }
        for relative in assets {
            let target = root.appendingPathComponent(relative, isDirectory: true)
            var dir = root
            for part in relative.split(separator: "/").dropLast() {
                dir.appendPathComponent(String(part), isDirectory: true)
                guard dir.resolvingSymlinksInPath().standardizedFileURL.path == dir.path else {
                    throw SOPCComparisonError(appLocalized("动效素材目录位于工程之外。"))
                }
                if !fm.fileExists(atPath: dir.path) {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                    createdParents.append(dir)
                }
            }
            try fm.moveItem(at: stage.appendingPathComponent(relative), to: target)
            published.append(target)
        }
        try checkCurrent()
        let previousIDs = Set(project.timeline.animationClips.map(\.id) + project.timeline.videoClips.map(\.id))
        let addedIDs = (draft.project.timeline.animationClips.map(\.id) + draft.project.timeline.videoClips.map(\.id)).filter { !previousIDs.contains($0) }
        try beforeCommit(addedIDs)
        try store.replaceTimeline(with: draft.project.timeline, actionName: appLocalized("应用教程配方"), discreteUndo: true)
        committed = true
    }
}
