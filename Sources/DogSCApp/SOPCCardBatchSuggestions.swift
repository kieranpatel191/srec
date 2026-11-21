import Foundation
import NaturalLanguage
import RecorderCore

/// Find transitions between things the author actually names and shows. The
/// candidates are ranked before considering occupied slots: inserting one card
/// cannot make the same transition reappear at a slightly different time.
enum SOPCCardBatchSuggester {
    private struct Frame {
        let sample: SOPCCardObservation
        let labels: [String]
        let visible: String
        let stability: Double
    }

    private struct Moment {
        let cue: SOPCCardNarration
        let frame: Int
        let topic: String
        let title: String
        let strength: Double
    }

    private struct Candidate {
        let card: SOPCCardSuggestion
        let timing: OverlayTiming
        let narrationTiming: OverlayTiming
        let frames: [Int]
        let topics: Set<String>
        let score: Double
    }

    private static let general = Set("""
    主题 真实 同一 两种 教程 录像 录制 录屏 视频 整段 全段 这段 全片 全程 全部 原声 原始 保留 工作 工作流 界面 画面 变化 关键 差异 差别 区别 不同 明显 操作 步骤 内容 讲解 作者 听众 观众 读者 几处 多处 一些 值得 合适 最佳 重要 找到 找出 挑出 挑选 选择 比较 对照 并排 展示 说明 对比 切换 流程 讲清 讲清楚 说清楚 放在 两个 两张 多个 部分 地方 环节 前后 之前 之后 用途 效果 对应 相关 要求 生成 一次 重点 关注 主要 希望 选几处 设置 分别 截图 看出 定位 讲到 突出 挑选 整个 直观 几张 转折 使用 最能 介绍 梳理 只看 优先 状态 总结 适合 sopc 卡片 配方 标注 模式 过程 系统 可能 内容 需要 能够 东西 例子 情况 一般 用户 可以 这个 一个 然后 样子 平台 自己 方向 的话 丰富 很多 方法 东西
    compare comparison changes different important steps tutorial whole video recording show keep original audio frames the and between pick key several useful workflow differences screen screens before after choose only on focus of to all moments select illustrate with where transitions visual card cards
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func suggest(prompt: String, recipe: SOPCComparisonRecipe, narration: [SOPCCardNarration],
                        observations: [SOPCCardObservation], duration: Double,
                        occupied: [OverlayTiming]) throws -> [SOPCCardSuggestion] {
        try Task.checkCancellation()
        guard duration.isFinite, duration >= 1 else { return [] }
        let cues = narration.filter {
            $0.start.isFinite && $0.end.isFinite && $0.start < duration && $0.end > $0.start && $0.end > 0
        }.sorted { $0.start < $1.start }
        let samples = observations.filter {
            $0.time.isFinite && $0.time >= 0 && $0.time < duration && !$0.signature.isEmpty
        }.sorted { $0.time < $1.time }
        guard !cues.isEmpty, samples.count >= 2 else { return [] }

        let instruction = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = instruction.isEmpty ? recipe.prompt : instruction
        let excludedWords = excludedTopics(in: raw)
        let requirement = topicRequest(raw)
            .replacingOccurrences(of: #"^(?:请|只需|请只|只|仅|重点|优先)*(?:看|比较|对照|关注)\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"之间的(?:变化|差异|区别)[。.!！ ]*$"#, with: "", options: .regularExpression)
        let requested = Set(terms(requirement))
        let frames = samples.indices.map { i in
            let sample = samples[i]
            let labels = sample.words.compactMap(cleanLabel)
            let jitter = [i - 1, i + 1].filter(samples.indices.contains)
                .compactMap { SOPCCardSuggester.visualChange(sample.signature, samples[$0].signature) }.min() ?? 0
            return Frame(sample: sample, labels: labels, visible: sample.words.map(normalized).joined(separator: " "),
                         stability: max(0, 1 - jitter / 0.10))
        }
        let vocabulary = cues.map { normalized($0.text) }.joined(separator: " ") + " " + frames.map(\.visible).joined(separator: " ")
        // Do not silently reinterpret an unfamiliar specific request as a
        // general request for whatever happened most visibly on screen.
        let subjects = requested.subtracting(excludedWords)
        if !subjects.isEmpty, !subjects.allSatisfy(vocabulary.contains) { return [] }

        var pool: [Candidate] = []
        if !subjects.isEmpty, let pair = SOPCCardSuggester.requestedPair(requirement),
           pair.allSatisfy({ !terms($0).isEmpty }) {
            // Honor an explicit left/right request, including a reverse order.
            // The single-card retriever has stronger two-sided grounding than
            // treating either label as an independent lecture transition.
            let explicit = pair.joined(separator: " 与 ")
            if let card = try? SOPCCardSuggester.suggest(prompt: explicit, recipe: recipe, narration: cues,
                observations: samples, duration: duration),
               !excludedWords.contains(where: normalized(card.leftTitle + card.rightTitle + card.evidence).contains),
               let l = samples.firstIndex(where: { $0.time == card.leftTime }),
               let r = samples.firstIndex(where: { $0.time == card.rightTime }) {
                pool.append(candidate(card, frames: [l, r], topics: Set(pair.flatMap(terms)), score: 6, duration: duration, cues: cues))
            }
        }
        try Task.checkCancellation()
        // Sometimes the narrator names both alternatives in one sentence.
        // Search only its actual neighbourhood so a cut elsewhere cannot
        // serve as the illustration for that sentence.
        for cue in cues where cue.end - cue.start < 20 {
            try Task.checkCancellation()
            guard let pair = SOPCCardSuggester.requestedPair(cue.text),
                  pair.allSatisfy({ (2...13).contains($0.count) && !terms($0).isEmpty }) else { continue }
            let names = normalized(pair.joined())
            guard subjects.allSatisfy(names.contains), !excludedWords.contains(where: names.contains) else { continue }
            let localFrames = samples.filter { $0.time >= cue.start - 5 && $0.time <= cue.end + 8 }
            let localCues = cues.filter { $0.end >= cue.start - 5 && $0.start <= cue.end + 8 }
            guard localFrames.count > 1, let card = try? SOPCCardSuggester.suggest(prompt: pair.joined(separator: " 与 "),
                    recipe: recipe, narration: localCues, observations: localFrames, duration: duration),
                  let l = samples.firstIndex(where: { $0.time == card.leftTime }),
                  let r = samples.firstIndex(where: { $0.time == card.rightTime }),
                  shows(pair[0], in: frames[l], comparedWith: frames[r]),
                  shows(pair[1], in: frames[r], comparedWith: frames[l]) else { continue }
            pool.append(candidate(card, frames: [l, r], topics: Set(pair.flatMap(terms)), score: 5, duration: duration, cues: cues))
        }
        let moments = try lectureMoments(cues: cues, frames: frames)
        for (index, right) in moments.enumerated() {
            try Task.checkCancellation()
            for left in moments[..<index].suffix(3) {
                let a = frames[left.frame], b = frames[right.frame]
                let span = right.cue.start - left.cue.end
                guard (-1...12).contains(span), left.topic != right.topic, left.title != right.title,
                      b.sample.time - a.sample.time >= 0.55,
                      let difference = SOPCCardSuggester.visualChange(a.sample.signature, b.sample.signature) else { continue }
                let words = normalized(left.cue.text + right.cue.text + left.title + right.title)
                guard subjects.allSatisfy(words.contains), !excludedWords.contains(where: words.contains) else { continue }
                let changedText = Set(a.labels.map(normalized)).symmetricDifference(b.labels.map(normalized))
                    .filter { !words.contains($0) }
                guard difference >= 0.036 || difference >= 0.002 && changedText.count >= 3 else { continue }

                let anchor = max(0, right.cue.start)
                guard anchor < duration - 0.25 else { continue }
                let quote = [left.cue, right.cue].map { quotation($0, in: cues) }
                let card = SOPCCardSuggestion(anchorTime: anchor, leftTime: a.sample.time, rightTime: b.sample.time,
                    leftTitle: left.title, rightTitle: right.title,
                    evidence: String(format: appLocalized("讲解从「%@」到「%@」"), quote[0], quote[1]))
                // Reward visible evidence, local narration and endpoints that
                // held still. Large changes alone can be a splash or a zoom.
                let score = left.strength + right.strength + min(1, difference / 0.19) + min(0.3, Double(changedText.count) / 30)
                    - max(0, span) / 18
                pool.append(candidate(card, frames: [left.frame, right.frame], topics: [left.topic, right.topic],
                                      score: score, duration: duration, cues: cues))
            }
        }

        var distinct: [Candidate] = []
        for choice in pool.sorted(by: { $0.score == $1.score ? $0.card.anchorTime < $1.card.anchorTime : $0.score > $1.score }) {
            try Task.checkCancellation()
            let repeated = distinct.contains { previous in
                let sharedFrame = choice.frames.contains { i in
                    previous.frames.contains { j in
                        abs(samples[i].time - samples[j].time) < 2 ||
                            (SOPCCardSuggester.visualChange(samples[i].signature, samples[j].signature) ?? 1) < 0.015
                    }
                }
                return choice.topics == previous.topics || sharedFrame ||
                    abs(choice.card.anchorTime - previous.card.anchorTime) < 6 ||
                    SOPCComparisonEngine.overlaps(choice.timing, previous.timing)
            }
            if !repeated { distinct.append(choice) }
        }
        try Task.checkCancellation()
        return distinct.filter { choice in
            !occupied.contains { old in
                guard old.duration > 0 else { return false }
                return SOPCComparisonEngine.overlaps(choice.timing, old)
                    || SOPCComparisonEngine.overlaps(choice.narrationTiming, old)
            }
        }.prefix(8).map(\.card).sorted { $0.anchorTime < $1.anchorTime }
    }

    private static func candidate(_ card: SOPCCardSuggestion, frames: [Int], topics: Set<String>, score: Double, duration: Double, cues: [SOPCCardNarration]) -> Candidate {
        let utterance = cues.first { $0.start <= card.anchorTime && $0.end > card.anchorTime }
        let timing = SOPCComparisonEngine.cardTiming(at: card.anchorTime, duration: duration)
        let speech = utterance.map {
            let start = max($0.start, card.anchorTime - 2)
            return OverlayTiming(startTime: start, duration: min($0.end, card.anchorTime + 4) - start)
        } ?? timing
        return .init(card: card, timing: timing, narrationTiming: speech,
              frames: frames, topics: topics, score: score)
    }

    // Narration may just enumerate several things on one screen. Before
    // turning an incidental "and" into a comparison, ground each name in
    // a label that distinguishes its actual side from the other side.
    private static func shows(_ subject: String, in frame: Frame, comparedWith other: Frame) -> Bool {
        let labels = Set(frame.labels.map(normalized)).subtracting(other.labels.map(normalized))
        let fragments = [normalized(subject)] + terms(subject)
        return labels.contains { label in fragments.contains(where: label.contains) }
    }

    private static func lectureMoments(cues: [SOPCCardNarration], frames: [Frame]) throws -> [Moment] {
        var result: [Moment] = []
        var frequencies: [String: Double] = [:]
        var labelCounts: [String:Int] = [:]
        for frame in frames {
            for label in Set(frame.labels.map(normalized)) { labelCounts[label, default: 0] += 1 }
        }
        for cue in cues {
            try Task.checkCancellation()
            let nearby = frames.indices.filter { frames[$0].sample.time >= cue.start - 1.0 && frames[$0].sample.time <= cue.end + 2.4 }
            guard !nearby.isEmpty else { continue }
            let topics = terms(cue.text)
            var best: Moment?
            for (order, term) in topics.enumerated() {
                let frequency = frequencies[term] ?? Double(frames.filter { $0.visible.contains(term) }.count) / Double(frames.count)
                frequencies[term] = frequency
                for i in nearby {
                    let frame = frames[i]
                    guard !frame.labels.isEmpty else { continue }
                    let matching = frame.labels.filter {
                        let label = normalized($0)
                        return label.contains(term) && !(label.count > max(6, term.count + 3) && normalized(cue.text).contains(label))
                    }
                    let spoken = normalized(cue.text)
                    let label = matching.max { a, b in
                        func quality(_ label: String) -> Double {
                            let word = normalized(label)
                            let rarity = 1 - Double(labelCounts[word] ?? 0) / Double(frames.count)
                            return (word == term ? 0.7 : 0.65) + rarity + (spoken.contains(word) ? 0.13 : 0)
                                - Double(max(0, word.count - term.count - 3)) * 0.18
                        }
                        return quality(a) < quality(b)
                    }
                    guard let label else { continue }
                    let time = frame.sample.time
                    let gap = max(cue.start - time, time - cue.end, 0)
                    let specificity = 1 - Double(labelCounts[normalized(label)] ?? 0) / Double(frames.count)
                    let score = 0.65 + (1 - frequency) * 0.35 + frame.stability * 0.24 + specificity * 0.65
                        + (order == 0 ? 0.18 : 0) + (spoken.contains(normalized(label)) ? 0.16 : 0)
                        - gap * 0.12 - Double(max(0, label.count - term.count - 4)) * 0.10
                    if best == nil || score > best!.strength {
                        best = .init(cue: cue, frame: i, topic: term, title: caption(term: term, label: label, speech: cue.text), strength: score)
                    }
                }
            }
            if let best { result.append(best) }
        }
        return result
    }

    private static func caption(term: String, label: String, speech: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: term)
        let suffix = "(?:的)?(?:平台|窗口|面板|工具|目录|模式|轨道|设置|视图|选项|界面|列表)"
        if let r = speech.range(of: escaped + suffix, options: [.regularExpression, .caseInsensitive]) {
            return String(speech[r]).replacingOccurrences(of: "的", with: "")
        }
        // A command button can identify the right screen without claiming
        // that the narrator used it. Likewise an on-screen subtitle is not
        // a section title. Keep the author's named subject in both cases.
        let sentence = label.range(of: #"然后|可以|就是|的话|一个|这样|这里|我们|[，。！？]"#, options: .regularExpression) != nil
        let tokens = NLTagger(tagSchemes: [.lexicalClass])
        tokens.string = label
        let first = tokens.tag(at: label.startIndex, unit: .word, scheme: .lexicalClass).0
        if sentence || label.count > 12 || (first == .verb && !normalized(speech).contains(normalized(label))) {
            return term
        }
        return label
    }

    private static func quotation(_ cue: SOPCCardNarration, in cues: [SOPCCardNarration]) -> String {
        let quote = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.hasSuffix("。"), !quote.hasSuffix("."), let i = cues.firstIndex(of: cue),
              i + 1 < cues.count, cues[i+1].start - cue.end < 0.35, quote.count < 40 else { return String(quote.prefix(55)) }
        return String((quote + cues[i+1].text).prefix(55))
    }

    private static func cleanLabel(_ text: String) -> String? {
        let stripped = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ordinal navigation labels commonly stay visible in inactive panels.
        // A number on its own cannot establish that the speaker showed a step.
        guard stripped.range(of: #"^[0-9]+[.)、\s]+"#, options: .regularExpression) == nil else { return nil }
        guard (2...17).contains(stripped.count), stripped.contains(where: \.isLetter),
              !stripped.contains(where: { "，。！？,;:：/\\|".contains($0) }),
              stripped.filter(\.isNumber).count < max(2, stripped.count / 3) else { return nil }
        return stripped
    }

    private static func normalized(_ text: String) -> String {
        SOPCCardSuggester.compact(text)
    }

    private static func terms(_ text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var terms: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let term = normalized(String(text[range]))
            if term.count >= 2, !general.contains(term), !terms.contains(term),
               tag == .noun || tag == .verb || tag == .otherWord {
                terms.append(term)
            }
            return true
        }
        return terms
    }

    private static func topicRequest(_ prompt: String) -> String {
        let withoutExclusions = prompt.replacingOccurrences(of: exclusion, with: " ", options: [.regularExpression, .caseInsensitive])
        let clauses = withoutExclusions.components(separatedBy: CharacterSet(charactersIn: "，,。；;\n"))
        let useful = clauses.map { clause in
            clause.replacingOccurrences(of: #"(?:方便|适合|面向|针对|帮助|帮|让|给)(?:初学者|新手|刚入门的人|小白|观众|学生|用户|读者)(?:也能|能|容易)?(?:看懂|理解|看)?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?:卡片)?(?:标题|文字|文案|措辞|语气|风格|排版|字体|画质|色调)(?:尽量|保持|不要|写得|写|要|短|简短|简洁|浅显|通俗|易懂|直观|统一|清晰|不超过).*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^(?:重点是|重点看|重点在|只关注|主要看|只需要看|尤其是|请关注|聚焦于|围绕)"#, with: "", options: .regularExpression)
        }
        return useful.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let exclusion = #"(?:跳过|排除|避开|忽略|不要推荐|不要选|不包括|不需要|exclude\s+|skip\s+)([^，,。；;]+)"#
    private static func excludedTopics(in prompt: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: exclusion, options: .caseInsensitive) else { return [] }
        return Set(regex.matches(in: prompt, range: NSRange(prompt.startIndex..., in: prompt)).flatMap { match in
            Range(match.range(at: 1), in: prompt).map { terms(String(prompt[$0])) } ?? []
        })
    }
}
