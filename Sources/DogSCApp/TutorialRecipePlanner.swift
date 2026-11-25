import Foundation
import NaturalLanguage
import RecorderCore

enum TutorialRecipe: String, Codable, CaseIterable, Identifiable, Sendable {
    case walkthrough, concise
    var id: Self { self }
    var title: String { appLocalized(self == .walkthrough ? "分步教学" : "要点速览") }
}

enum TutorialRecipeKind: String, Codable, CaseIterable, Hashable, Sendable {
    case chapter, step, summary
    var title: String {
        switch self {
        case .chapter: MotionSceneKind.chapter.title
        case .step: appLocalized("步骤标签")
        case .summary: MotionSceneKind.brandSummary.title
        }
    }
    var duration: Double {
        switch self {
        case .chapter: MotionSceneKind.chapter.duration
        case .step: 3.5
        case .summary: MotionSceneKind.brandSummary.duration
        }
    }
}

struct TutorialRecipeItem: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind: TutorialRecipeKind
    var start: Double
    var title: String
    var detail: String
    var evidence: String
    var isSelected = true
    var confidence: Double = 0.65
    var evidenceIDs: [String] = []
    var duration: Double { kind.duration }
}

/// All anchors are in edited programme time, the same clock as authored captions.
/// This is extractive: each heading and recap point must originate in a timed utterance.
enum TutorialRecipePlanner {
    private struct Passage {
        var cue: SOPCCardNarration
        var anchor: Double
        var heading: String
        var detail: String
        var words: Set<String>
        var action: Bool
        var emphasis: Int
    }

    private struct Direction {
        var focus: [String]
        var exclusions: [String]
        var onlyFocus: Bool
        var compact: Bool
        var detailed: Bool
        var maximum: [TutorialRecipeKind: Int]
        var kinds: Set<TutorialRecipeKind>

        init(_ prompt: String) {
            let instruction = prompt.lowercased()
            let clauses = instruction.components(separatedBy: CharacterSet(charactersIn: "，,；;。.!！\n"))
            focus = []
            exclusions = []
            onlyFocus = false
            compact = instruction.range(of: #"精简|简短一点|少放|少加|少几个|少一点|少而精|稀疏|只留重点|sparse|fewer|brief"#, options: .regularExpression) != nil
            detailed = instruction.range(of: #"详细|细致|多几个|多一点|逐步|每一步|step.by.step|detailed"#, options: .regularExpression) != nil
            let limits = Self.counts(in: instruction)
            maximum = limits
            kinds = Set(TutorialRecipeKind.allCases).filter { limits[$0] != 0 }
            for clause in clauses {
                let omit = clause.range(of: #"跳过|排除|忽略|避开|不要(?:放|加|讲|提|推荐)?|不用|不要保留|不需要|skip\s+|exclude\s+|no\s+"#, options: .regularExpression)
                let prioritize = clause.range(of: #"只(?:要|讲|保留|看|关注)|仅(?:讲|保留|看|关注)|重点(?:是|在于|讲|放在|突出|关注)?|优先(?:讲|放|考虑)?|突出|侧重|聚焦(?:于)?|围绕|(?:focus(?:\s+on)?|prioritize|emphasize|only)\s+"#, options: .regularExpression)
                if let omit {
                    let excluded = String(clause[omit.upperBound...])
                    let omittedKinds = Self.namedKinds(in: excluded)
                    kinds.subtract(omittedKinds)
                    if omittedKinds.isEmpty { exclusions += TutorialRecipePlanner.queryTerms(excluded) }
                }
                if let prioritize, prioritize.lowerBound < (omit?.lowerBound ?? clause.endIndex) {
                    let end = omit?.lowerBound ?? clause.endIndex
                    let subject = String(clause[prioritize.upperBound..<end])
                    let only = clause[prioritize].hasPrefix("只") || clause[prioritize].hasPrefix("仅") || clause[prioritize].hasPrefix("only")
                    let explicitKinds = Self.namedKinds(in: subject)
                    if only && !explicitKinds.isEmpty { kinds.formIntersection(explicitKinds) }
                    let subjects = TutorialRecipePlanner.queryTerms(subject)
                    if only && explicitKinds.isEmpty && !subjects.isEmpty { onlyFocus = true }
                    focus += subjects
                }
            }
            // A plain topic is a valid one-line brief too.
            if focus.isEmpty && exclusions.isEmpty { focus = TutorialRecipePlanner.queryTerms(instruction) }
        }

        private static func counts(in instruction: String) -> [TutorialRecipeKind: Int] {
            let pattern = #"(?<!第)([0-9]+|[零一二两三四五六七八九十]+)\s*(?:个|段|条|处)?\s*(章节|章|步骤标签|步骤|步|片尾总结|总结|chapters?|steps?|recap)"#
            guard let expression = try? NSRegularExpression(pattern: pattern) else { return [:] }
            let digits: [Character: Int] = ["零":0,"一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9]
            var limits: [TutorialRecipeKind: Int] = [:]
            for match in expression.matches(in: instruction, range: NSRange(instruction.startIndex..., in: instruction)) {
                guard let a = Range(match.range(at: 1), in: instruction), let b = Range(match.range(at: 2), in: instruction) else { continue }
                let number = instruction[a]
                let count: Int
                if let integer = Int(number) {
                    count = integer
                } else if let ten = number.firstIndex(of: "十") {
                    let tens = number[..<ten].last.flatMap { digits[$0] } ?? 1
                    let units = number[number.index(after: ten)...].first.flatMap { digits[$0] } ?? 0
                    count = tens * 10 + units
                } else if let first = number.first, let single = digits[first] { count = single } else { continue }
                let kindName = instruction[b]
                let kind: TutorialRecipeKind
                if kindName.contains("章") || kindName.hasPrefix("chapter") { kind = .chapter }
                else if kindName.contains("步") || kindName.hasPrefix("step") { kind = .step }
                else { kind = .summary }
                limits[kind] = min(limits[kind] ?? count, count)
            }
            return limits
        }

        static func namedKinds(in text: String) -> Set<TutorialRecipeKind> {
            var kinds: Set<TutorialRecipeKind> = []
            if text.contains("章节") || text.contains("过场") || text.contains("chapter") { kinds.insert(.chapter) }
            if text.contains("步骤") || text.contains("标签") || text.contains("step") { kinds.insert(.step) }
            if text.contains("片尾") || text.contains("总结") || text.contains("recap") || text.contains("summary") { kinds.insert(.summary) }
            return kinds
        }
    }

    static func occupied(in timeline: ProjectTimeline) -> [OverlayTiming] {
        timeline.videoClips.filter {
            MotionSceneEngine.kind(of: $0) != nil || SOPCComparisonEngine.isCard($0) || TeamTemplateLibrary.isClip($0)
        }.map(\.timing) + timeline.animationClips.filter {
            TutorialOverlayPreset.preset(for: $0.sourcePath) != nil
                || MotionDesignSystem.isDirectorComponent($0.sourcePath)
        }.map(\.timing)
    }

    static func validate(_ items: [TutorialRecipeItem], duration: Double, occupied: [OverlayTiming]) throws {
        let selected = items.filter(\.isSelected)
        guard !selected.isEmpty else { throw SOPCComparisonError(appLocalized("请至少选择一个包装片段。")) }
        var used = occupied
        for item in selected {
            guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SOPCComparisonError(appLocalized("请补全所选片段的标题。"))
            }
            guard item.start.isFinite, duration.isFinite, item.start >= 0, item.start + item.duration <= duration + 0.000_001 else {
                throw SOPCComparisonError(appLocalized("片段超出了视频范围，请调整开始时间。"))
            }
            let timing = OverlayTiming(startTime: item.start, duration: item.duration)
            guard !overlaps(timing, used) else {
                throw SOPCComparisonError(appLocalized("包装片段的位置重叠了，请调整时间或取消勾选。"))
            }
            used.append(timing)
        }
    }

    static func plan(recipe: TutorialRecipe, prompt: String, narration: [SOPCCardNarration],
                     duration: Double, occupied: [OverlayTiming]) throws -> [TutorialRecipeItem] {
        try Task.checkCancellation()
        guard duration.isFinite, duration >= TutorialRecipeKind.chapter.duration else { return [] }
        let direction = Direction(prompt)
        let speech = narration.filter {
            $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.start < duration && $0.end > $0.start
        }.sorted { $0.start < $1.start }
        let passages = try makePassages(speech, direction: direction)
        guard !passages.isEmpty else { return [] }
        let brief = direction.compact || (recipe == .concise && !direction.detailed)
        let chapterLimit = min(5, direction.maximum[.chapter] ?? (brief ? 1 : 1 + Int(min(duration, 600) / 52)))
        let stepLimit = min(10, direction.maximum[.step] ?? (brief ? min(3, 1 + Int(min(duration, 600) / 100)) : 2 + Int(min(duration, 600) / 36)))
        let gap = brief ? 10.0 : 5.0
        let ending = duration - TutorialRecipeKind.summary.duration
        let includesSummary = direction.kinds.contains(.summary) && duration >= 8
        var picked: [(kind: TutorialRecipeKind, passage: Passage)] = []

        func choose(_ kind: TutorialRecipeKind, count: Int) throws {
            for _ in 0..<count {
                try Task.checkCancellation()
                var winner: Passage?
                var best = -Double.infinity
                for (index, passage) in passages.enumerated() {
                    if index.isMultiple(of: 64) { try Task.checkCancellation() }
                    guard kind != .step || passage.action else { continue }
                    let start = passage.anchor
                    guard start + kind.duration <= (includesSummary ? ending : duration) + 0.000_001 else { continue }
                    let closest = picked.map { abs($0.passage.anchor - start) }.min() ?? Double.infinity
                    let separation = kind == .chapter && !picked.isEmpty ? max(12, min(35, duration / 4)) : gap
                    guard closest >= separation, !picked.contains(where: { $0.passage.heading == passage.heading }) else { continue }
                    let related = picked.map { overlap(passage.words, $0.passage.words) }.max() ?? 0
                    guard related < 0.8 else { continue }
                    var score = Double(min(3, passage.words.count)) * 0.35 + Double(passage.emphasis) * 4.0
                    score += min(1, closest / max(10, duration / 3)) - related * 1.6
                    if kind == .chapter && picked.isEmpty {
                        // Orient viewers close to the opening; an explicit focus can override that prior.
                        score += 3.8 * max(0, 1 - start / max(8, duration * 0.3))
                    }
                    if score > best { best = score; winner = passage }
                }
                guard let winner else { break }
                picked.append((kind, winner))
            }
        }

        if direction.kinds.contains(.chapter) { try choose(.chapter, count: chapterLimit) }
        if direction.kinds.contains(.step) { try choose(.step, count: stepLimit) }
        var result = picked.sorted { $0.passage.anchor < $1.passage.anchor }.map { kind, passage in
            TutorialRecipeItem(kind: kind, start: passage.anchor, title: passage.heading,
                               detail: kind == .chapter ? passage.detail : "", evidence: passage.cue.text)
        }
        if includesSummary {
            // Summaries remain useful when the author requests only a recap.
            let ordered = passages.sorted { a, b in
                if a.emphasis != b.emphasis { return a.emphasis > b.emphasis }
                if a.action != b.action { return a.action }
                return a.cue.start < b.cue.start
            }
            let preferred = picked.filter { $0.kind == .step }.map(\.passage) + picked.map(\.passage) + ordered
            var points: [Passage] = []
            for candidate in preferred.sorted(by: { $0.emphasis > $1.emphasis }) {
                guard !points.contains(where: { $0.heading == candidate.heading || overlap($0.words, candidate.words) >= 0.6 }) else { continue }
                points.append(candidate)
                if points.count == 3 { break }
            }
            points.sort { $0.cue.start < $1.cue.start }
            let detail = points.map(\.heading).joined(separator: " · ")
            result.append(.init(kind: .summary, start: ending, title: appLocalized("本期要点"), detail: detail,
                                evidence: points.map(\.cue.text).joined(separator: " / ")))
        }
        // Form the editorial outline before checking existing clips. Running the same recipe again
        // then suppresses the original suggestions instead of sliding them to less relevant sentences.
        return result.filter { !overlaps(.init(startTime: $0.start, duration: $0.duration), occupied) }
    }

    private static func overlaps(_ timing: OverlayTiming, _ occupied: [OverlayTiming]) -> Bool {
        occupied.contains { timing.startTime < $0.endTime - 0.000_001 && $0.startTime < timing.endTime - 0.000_001 }
    }

    private static func overlap(_ a: Set<String>, _ b: Set<String>) -> Double {
        Double(a.intersection(b).count) / Double(max(1, a.union(b).count))
    }

    private static let nonTopics = Set("""
    一个 一些 不是 可以 自己 这个 那个 然后 这样 样子 可能 东西 比较 非常 一下 这里 的话 部分 进行 一种 现在 有点 还是 用户 里面 里边 不同 其他 许多 我们 这些 就是 它们 那些 还有 需要 这个 主要 对应 重点 关于 怎么 时候 大家 比如 一定 请问 你们
    要求 整体 教程 讲解 视频 给我 录屏 录制 包装 章节 过场 标签 步骤 标题 总结 片尾 清楚 清晰 简洁 简短 详细 简单 新手 初学者 几个 一点 希望 尽量 频繁 设计 适合 优先 突出 讲清 重要 演示 重点 内容
    the and with for this that you your our now then from here please only show include use should like focus chapter chapters step steps summary tutorial concise brief
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func queryTerms(_ text: String) -> [String] {
        let separated = text.components(separatedBy: CharacterSet(charactersIn: "、，,和与及/"))
        return Array(Set(separated.flatMap { phrase in
            let words = tokens(in: phrase)
            let literal = SOPCCardSuggester.compact(phrase)
            let compactPhrase = words.count <= 3 && (2...10).contains(literal.count) && !nonTopics.contains(literal)
            return words + (compactPhrase ? [literal] : [])
        })).sorted()
    }

    private static func tokens(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap { range in
            let term = SOPCCardSuggester.compact(String(text[range]))
            return term.count >= 2 && !nonTopics.contains(term) ? term : nil
        }
    }

    private static func makePassages(_ cues: [SOPCCardNarration], direction: Direction) throws -> [Passage] {
        var merged: [(cue: SOPCCardNarration, fragments: [SOPCCardNarration])] = []
        for (index, cue) in cues.enumerated() {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isAside(text) else { continue }
            if let previous = merged.last?.cue, abs(cue.start - previous.end) < 0.14, cue.end - previous.start < 12,
               !".!?。！？".contains(previous.text.last ?? "."), previous.text.count < 58,
               !(previous.text.hasSuffix("就") && text.hasPrefix("是")) {
                let separator = previous.text.last?.isASCII == true && text.first?.isASCII == true ? " " : ""
                merged[merged.count - 1].fragments.append(cue)
                merged[merged.count - 1].cue = .init(start: previous.start, end: cue.end, text: previous.text + separator + text)
            } else { merged.append((.init(start: cue.start, end: cue.end, text: text), [cue])) }
        }
        var passages: [Passage] = []
        for (cue, fragments) in merged {
            try Task.checkCancellation()
            let normalized = SOPCCardSuggester.compact(cue.text)
            guard !direction.exclusions.contains(where: normalized.contains) else { continue }
            let emphasis = direction.focus.filter(normalized.contains).count
            guard !direction.onlyFocus || emphasis > 0 else { continue }
            guard let heading = heading(for: cue.text, focus: direction.focus) else { continue }
            let words = Set(tokens(in: heading.text))
            guard !words.isEmpty else { continue }
            // Native recognition may split one sentence across several timestamped
            // subtitle fragments. Locate the winning clause in the original fragment
            // so joining text does not move its label to the start of an earlier sentence.
            let index = cue.text.distance(from: cue.text.startIndex, to: cue.text.range(of: heading.clause)?.lowerBound ?? cue.text.startIndex)
            var offset = 0
            var anchor = cue.start
            for part in fragments {
                let length = part.text.trimmingCharacters(in: .whitespacesAndNewlines).count
                if index < offset + length, length > 0 {
                    let fraction = Double(max(0, index - offset)) / Double(length)
                    anchor = part.start + fraction * (part.end - part.start)
                    break
                }
                offset += length
            }
            passages.append(.init(cue: cue, anchor: anchor, heading: heading.text, detail: heading.detail, words: words,
                                  action: heading.action, emphasis: emphasis))
        }
        return passages
    }

    // A timestamped acknowledgement or short question is a separate utterance.
    // Joining it to the previous sentence invents an object for an unfinished instruction.
    private static func isAside(_ text: String) -> Bool {
        let utterance = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return utterance.range(of: #"^(?:然后|也可以|可以|是的|好的|好|嗯|对|okay|ok|then)[，,。！!. ]*$"#,
                               options: [.regularExpression, .caseInsensitive]) != nil
            || utterance.range(of: #"^[^，。,;；.!！？?]+(?:[？?]|[吗么][。.!！]?)$"#,
                               options: .regularExpression) != nil
    }

    private static let operation = #"导入|导出|创建|打开|选中|选择|调整|设置|记录|录制|接入|添加|梳理|点击|勾选|保存|替换|渲染|分割|对齐|拖动|拖入|自定义|修改|生成|切换|提取|复制|裁剪|安装|预览|配置|绘制|输入|确认|提交|上传|连接|启用|检查|播放|给出|\b(?:add|select|open|import|export|create|drag|choose|adjust|set|save|edit|click|configure|install|render|enable)\b"#

    private static func heading(for text: String, focus: [String]) -> (text: String, action: Bool, detail: String, clause: String)? {
        let clauses = text.components(separatedBy: CharacterSet(charactersIn: "，,。；;！!？?\n"))
        var options: [(String, Bool, Double, String)] = []
        for clause in clauses {
            var clean = clause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let han = clean.range(of: #"\p{Han}"#, options: .regularExpression) != nil
            if han {
                // An abundance claim following a spoken topic marker adds no
                // instruction, and is particularly noisy without ASR punctuation.
                if let topic = clean.range(of: #"的话.{0,8}(?:非常|比较|很)丰富|的话.{0,6}有很多"#, options: .regularExpression),
                   !clean[topic.upperBound...].contains(where: { "。，".contains($0) }),
                   clean.range(of: operation, options: .regularExpression) == nil {
                    clean = String(clean[..<topic.lowerBound])
                }
                clean = clean.replacingOccurrences(of: #"^(?:(?:首先|先来|接着|再来|随后|最后|然后|接下来|我们|大家|我正在做|这边|这里|现在|就是|可以|还有一个叫|有很多|也可以|但|会|有一个|一个|去|呢|呃)\s*)+"#, with: "", options: .regularExpression)
                clean = clean.replacingOccurrences(of: #"的话(?:会|也)?(?:可以|是)?(?:有)?|自己的一个|自己的|的一个|也可以|别的一些|非常丰富的|自动的去|呃|一些"#, with: "", options: .regularExpression)
                clean = clean.replacingOccurrences(of: #"(?:然后这里|这个|就是|的话|的|就|一些|然后|后|呢)+$"#, with: "", options: .regularExpression)
                clean = clean.replacingOccurrences(of: #"(.{2,5})\1"#, with: "$1", options: .regularExpression)
            } else {
                clean = clean.replacingOccurrences(of: #"^(?:(?:first(?:ly)?|then|next|finally|now|we(?:'re| are)? going to|we can|let['’]s)\b[, ]*)+"#, with: "", options: [.regularExpression,.caseInsensitive])
            }
            clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
            if han {
                clean = clean.replacingOccurrences(of: #"^(?:这里|这边)?(?:还有一个叫|有许多|有很多|叫做|个不同的)"#, with: "", options: .regularExpression)
                let tokenizer = NLTokenizer(unit: .word)
                tokenizer.string = clean
                let words = tokenizer.tokens(for: clean.startIndex..<clean.endIndex).map { String(clean[$0]) }
                clean = words.indices.filter { index in
                    !(words[index] == "的" && index > 0 && index + 1 < words.count
                      && words[index - 1].count >= 2 && words[index + 1].count >= 2)
                }.map { words[$0] }.joined()
            }
            let action = clean.range(of: operation, options: [.regularExpression,.caseInsensitive])
            if let action {
                // Crop a long instruction at the verb, never to a subject such as
                // a product name. If the recognizer lost the object, omit the label.
                let prefix = clean[..<action.lowerBound]
                if clean.count > (han ? 16 : 55) || prefix.range(of: #"可以|就是|然后|也会|会自动"#, options: .regularExpression) != nil {
                    clean = String(clean[action.lowerBound...])
                }
                guard let visibleVerb = clean.range(of: operation, options: [.regularExpression,.caseInsensitive]) else { continue }
                let object = String(clean[visibleVerb.upperBound...])
                    .components(separatedBy: "就会").first ?? ""
                let objectWords = tokens(in: object).filter {
                    !["会更加","更加","越来越","还是","多了","一些","一样","这样","怎么","什么"].contains($0)
                }
                // A valid Chinese object can tokenize entirely into single characters
                // (for example a technical compound). Reject a bare verb or placeholders,
                // while accepting such compounds even without multi-character NLP tokens.
                let concreteHan = object.range(of: #"\p{Han}"#, options: .regularExpression) != nil
                    && object.range(of: #"^(?:的|它|这|那|东西|这些|那些|一些|一下|一个|一点|更多|更加|多了|个|些|了|吧|\s)*$"#,
                                    options: .regularExpression) == nil
                guard !objectWords.isEmpty || concreteHan else { continue }
                if han, let aside = clean.range(of: "就会"), aside.lowerBound > visibleVerb.upperBound {
                    clean = String(clean[..<aside.lowerBound])
                }
            } else if han && clean.count > 16 {
                let tagger = NLTagger(tagSchemes: [.lexicalClass])
                tagger.string = clean
                var phrases: [String] = [], current = ""
                tagger.enumerateTags(in: clean.startIndex..<clean.endIndex, unit: .word, scheme: .lexicalClass,
                                     options: [.omitWhitespace,.omitPunctuation]) { tag, range in
                    let word = String(clean[range])
                    if (tag == .noun || tag == .verb || tag == .adjective || tag == .otherWord),
                       !nonTopics.contains(word), !["会","有","是","叫","给","去","个","还"].contains(word) {
                        current += word
                    } else if !current.isEmpty { phrases.append(current); current = "" }
                    return true
                }
                if !current.isEmpty { phrases.append(current) }
                guard let phrase = phrases.filter({ (2...16).contains($0.count) }).max(by: { $0.count < $1.count }) else { continue }
                clean = phrase
            } else if !han && clean.count > 55 {
                clean = clean.split(separator: " ").prefix(7).joined(separator: " ")
            }
            guard (han ? 2...20 : 3...58).contains(clean.count), !tokens(in: clean).isEmpty else { continue }
            let lowered = SOPCCardSuggester.compact(clean)
            let score = Double(min(3,tokens(in: clean).count)) + Double(focus.filter(lowered.contains).count) * 4 + (action == nil ? 0 : 1)
            options.append((clean, action != nil, score, clause.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        guard let winner = options.max(by: { $0.2 < $1.2 }) else { return nil }
        let companion = options.first { $0.0 != winner.0 && $0.0.count >= 3 }
        if winner.0.count < 4, let companion, companion.0.count <= 12 {
            return (winner.0 + " · " + companion.0, winner.1 || companion.1, "", winner.3)
        }
        return (winner.0, winner.1, companion?.0 ?? "", winner.3)
    }
}
