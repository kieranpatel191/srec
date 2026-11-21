import Foundation
import NaturalLanguage

struct SOPCCardNarration: Codable, Hashable, Sendable {
    let start: Double
    let end: Double
    let text: String
}

struct SOPCCardObservation: Codable, Sendable {
    let time: Double
    let words: [String]
    let signature: [UInt8]
}

struct SOPCCardSuggestion: Equatable, Sendable {
    let anchorTime: Double
    let leftTime: Double
    let rightTime: Double
    let leftTitle: String
    let rightTitle: String
    let evidence: String
}

/// Retrieval stays on the original recording. The result contains output times
/// only; the editor resolves them to source positions when inserting the card.
enum SOPCCardSuggester {
    private static func unmatched(_ subject: String) -> SOPCComparisonError {
        .init(String(format: appLocalized("没有找到与「%@」吻合的讲解或画面。试试录像里提到的名称，或手动选帧。"), String(subject.prefix(26))))
    }

    private struct Query {
        let text: String
        let compact: String
        let terms: Set<String>

        init(_ text: String) {
            self.text = text
            compact = SOPCCardSuggester.compact(text)
            terms = SOPCCardSuggester.terms(text)
        }
    }

    private struct Frame {
        let observation: SOPCCardObservation
        let left: Double
        let right: Double
        let nearbyLeft: Double
        let nearbyRight: Double
        let nearbyCue: Int
        let stability: Double
        let bodyLabels: Set<String>
    }

    private static let fillers = Set("""
    一个 一张 两张 两个 这个 那个 一些 在这里 进行 就是 这个 然后 大家 这里 可以 对照 对比 比较 区别 差异 看看 两种 两个 画面 教程 分别 一下 显示 左图 右图 左侧 右侧 操作 说明 讲解 前后 变化 之前 之后 步骤 过程 时候 结果 内容 视频 并排 找到 自动选择 生成 使用 保留 原声 不同 相同 添加 标题 卡片 希望 展示 怎么 怎样 我们 自己 它们 他们 东西 可以 同一段 实际 合适 相应 真实 选择 说明 位置 区分 左边 右边 最适合 适合 挑选 一段 这段 这里 好看 板式 两幅 讲清楚 保持 并列 片段 我的 真实画面 教程中 最好 前后变化 前后对照 差别
    compare versus show side sides left right between please difference differences the a and with this that how where between before after
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func suggest(prompt: String, recipe: SOPCComparisonRecipe, narration: [SOPCCardNarration],
                        observations: [SOPCCardObservation], duration: Double) throws -> SOPCCardSuggestion {
        guard duration.isFinite, duration >= 1 else {
            throw SOPCComparisonError(appLocalized("可分析的录像太短，请手动取帧。"))
        }
        let cues = narration.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start && $0.end > 0 && $0.start < duration }
            .flatMap(clauses).sorted { $0.start < $1.start }
        guard !cues.isEmpty else { throw SOPCComparisonError(appLocalized("没有找到带时间的讲解。可以生成字幕后重试，或手动选择画面。")) }
        let samples = observations.filter { $0.time.isFinite && $0.time >= 0 && $0.time < duration && !$0.signature.isEmpty }
            .sorted { $0.time < $1.time }
        guard samples.count >= 2 else { throw SOPCComparisonError(appLocalized("可读取的画面不足两张，请手动选帧。")) }

        let instruction = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let intent = instruction.isEmpty ? recipe.prompt : instruction
        let pair = requestedPair(intent)
        let topic = cleanSubject(intent)
        let generic = intent == SOPCComparisonRecipe.standard.prompt || isStyleInstruction(topic)
        let recipeSubjects = [recipe.leftTitle, recipe.rightTitle]
        let recording = cues.map { compact($0.text) }.joined(separator: " ")
        let recipePair = recipe.id != SOPCComparisonRecipe.standard.id && generic
            && recipeSubjects.allSatisfy { lexical(Query($0), text: recording) >= 0.65 }
            ? recipeSubjects : nil
        let inferredPair = generic && recipePair == nil ? cues.compactMap { cue -> [String]? in
            guard let pair = requestedPair(cue.text), pair.allSatisfy({ $0.count <= 12 }) else { return nil }
            return pair
        }.max { names, other in
            let related = names[0].suffix(2) == names[1].suffix(2)
            let otherRelated = other[0].suffix(2) == other[1].suffix(2)
            return !related && otherRelated
        } : nil
        let subjects = pair ?? recipePair ?? inferredPair
        let queryText = generic ? "" : topic
        let contextPair = intent.range(of: #"左(?:边|侧|图|面|栏)"#, options: .regularExpression)
            .flatMap { requestedPair(String(intent[..<$0.lowerBound])) }
        let left = Query([subjects?.first ?? queryText, contextPair?.first].compactMap { $0 }.joined(separator: " "))
        let right = Query([subjects?.last ?? queryText, contextPair?.last].compactMap { $0 }.joined(separator: " "))
        let speechText = cues.map { compact($0.text) }
        if pair != nil {
            let vocabulary = recording + " " + samples.flatMap(\.words).map(compact).joined(separator: " ")
            for (query, other) in [(left, right), (right, left)] {
                let distinct = query.terms.subtracting(other.terms)
                if !distinct.isEmpty && !distinct.contains(where: vocabulary.contains) {
                    throw unmatched(query.text)
                }
            }
        }
        let leftSpeech = relevance(left, cues: cues, text: speechText)
        let rightSpeech = left.compact == right.compact ? leftSpeech : relevance(right, cues: cues, text: speechText)
        let lines = samples.map { $0.words.prefix(160).map(compact).filter { !$0.isEmpty } }
        let leftScreen = screenScores(left, lines: lines)
        let rightScreen = left.compact == right.compact ? leftScreen : screenScores(right, lines: lines)

        // Require evidence for each named subject. A recipe describes style and
        // can be reused on another tutorial; its previous titles are soft hints.
        if !generic || pair != nil {
            for (speech, screen, query) in [(leftSpeech, leftScreen, left), (rightSpeech, rightScreen, right)] where !query.terms.isEmpty {
                guard (speech.max() ?? 0) >= 0.30 || (screen.max() ?? 0) >= 0.42 else {
                    throw unmatched(query.text)
                }
            }
        }

        let frames: [Frame] = samples.indices.map { i in
            let t = samples[i].time
            let near = cues.indices.min { distance(t, cues[$0]) < distance(t, cues[$1]) }!
            func support(_ scores: [Double]) -> Double {
                var best = 0.0
                for j in cues.indices where abs(cues[j].start - t) < 24 || distance(t, cues[j]) < 10 {
                    let gap = distance(t, cues[j])
                    let decay = max(0, 1 - gap / 7)
                    let progress = min(1, max(0, (t - cues[j].start) / max(1, cues[j].end - cues[j].start)))
                    best = max(best, scores[j] * decay * decay * (0.76 + 0.24 * progress))
                }
                return best
            }
            let adjacent = [i - 1, i + 1].filter(samples.indices.contains)
            let jitter = adjacent.compactMap { visualChange(samples[i].signature, samples[$0].signature) }.min() ?? 0
            let nearbyText = cues.filter { distance(t, $0) < 5 }.map { compact($0.text) }.joined(separator: " ")
            let labels = Set(lines[i].filter { line in
                (2...22).contains(line.count) && line.contains(where: \.isLetter) && !nearbyText.contains(line)
            })
            return Frame(observation: samples[i], left: leftScreen[i], right: rightScreen[i],
                         nearbyLeft: support(leftSpeech), nearbyRight: support(rightSpeech), nearbyCue: near,
                         stability: max(0, 1 - jitter / 0.13), bodyLabels: labels)
        }

        var winner: (left: Int, right: Int, score: Double)?
        // Bound the quadratic stage on long recordings while keeping candidates
        // from different parts of the tutorial, including a scene after a cut.
        func shortlist(_ leftSide: Bool) -> [Int] {
            guard frames.count > 70 else { return Array(frames.indices) }
            let sorted = frames.indices.sorted {
                let a = frames[$0], b = frames[$1]
                let x = leftSide ? a.left + a.nearbyLeft : a.right + a.nearbyRight
                let y = leftSide ? b.left + b.nearbyLeft : b.right + b.nearbyRight
                return x == y ? $0 < $1 : x > y
            }
            return Array(Set(sorted.prefix(48)).union(stride(from: 0, to: frames.count, by: max(1, frames.count / 24)))).sorted()
        }
        let leftCandidates = shortlist(true), rightCandidates = shortlist(false)
        for i in leftCandidates {
            let a = frames[i]
            for j in rightCandidates {
                let b = frames[j]
                let gap = abs(a.observation.time - b.observation.time)
                guard gap >= 0.55, subjects != nil || i < j,
                      let change = visualChange(a.observation.signature, b.observation.signature), change > 0 else { continue }
                guard distance(a.observation.time, cues[a.nearbyCue]) <= 12,
                      distance(b.observation.time, cues[b.nearbyCue]) <= 12 else { continue }
                let changedLabels = a.bodyLabels.symmetricDifference(b.bodyLabels)
                // A new command or list of files can occupy just a few percent
                // of an otherwise unchanged terminal. Require corroborating OCR
                // from the UI, excluding captions duplicated in the narration.
                let textChange = change >= 0.002 && changedLabels.count >= 3
                    && (a.bodyLabels.subtracting(b.bodyLabels).count >= 2 || b.bodyLabels.subtracting(a.bodyLabels).count >= 2)
                    && max(a.left, a.nearbyLeft) >= 0.30 && max(b.right, b.nearbyRight) >= 0.30
                guard change >= 0.035 || textChange else { continue }
                if !generic || pair != nil {
                    guard max(a.left, a.nearbyLeft) >= 0.27, max(b.right, b.nearbyRight) >= 0.27 else { continue }
                }
                let topicScore = a.left + b.right + 1.50 * (a.nearbyLeft + b.nearbyRight)
                let specificity = subjects == nil ? 0 : 0.45 * (a.left - a.right + b.right - b.left + a.nearbyLeft - a.nearbyRight + b.nearbyRight - b.nearbyLeft)
                let spoken = containsContrast(cues[a.nearbyCue].text) || containsContrast(cues[b.nearbyCue].text)
                let topicality = generic && spoken ? 0.38 : 0
                let proximity = 0.40 * max(0, 1 - gap / 35)
                let score = topicScore + specificity + min(change / 0.12, 1) * 0.66 + topicality + proximity + 0.29 * (a.stability + b.stability)
                if score > winner?.score ?? -.infinity { winner = (i, j, score) }
            }
        }
        guard let winner else { throw SOPCComparisonError(appLocalized("讲解附近的画面太相似，没有找到能说明差别的两张图。可以手动取帧。")) }
        let a = frames[winner.left], b = frames[winner.right]
        let midpoint = (a.observation.time + b.observation.time) / 2
        let earliest = min(a.observation.time, b.observation.time) - 8
        let latest = max(a.observation.time, b.observation.time) + 5
        let localCues = cues.indices.filter { cues[$0].end >= earliest && cues[$0].start <= latest }
        let namedCues = localCues.filter { max(leftSpeech[$0], rightSpeech[$0]) >= 0.27 }
        let anchors = namedCues.isEmpty ? localCues : namedCues
        guard let anchor = anchors.max(by: { first, second in
            func score(_ i: Int) -> Double {
                let local = max(0, 1 - abs(cues[i].start - midpoint) / 20)
                return leftSpeech[i] + rightSpeech[i] + min(leftSpeech[i], rightSpeech[i]) * 0.7
                    + 0.8 * local + (containsContrast(cues[i].text) ? 0.25 : 0)
            }
            return score(first) < score(second)
        }) else { throw SOPCComparisonError(appLocalized("选出的两张画面附近没有讲解，请手动选择。")) }
        var quote = cues[anchor].text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let next = cues.dropFirst(anchor + 1).first, next.start - cues[anchor].end < 0.4,
           let last = quote.last, !last.isPunctuation, quote.count < 45 {
            quote += (last.isASCII ? " " : "") + next.text
        }
        if quote.count > 52 { quote = String(quote.prefix(52)) + "…" }
        let leftTitle = title(subject: subjects?.first, fallback: SOPCComparisonRecipe.standard.leftTitle, frame: a.observation, other: b.observation,
                              nearby: cues[a.nearbyCue].text)
        var rightTitle = title(subject: subjects?.last, fallback: SOPCComparisonRecipe.standard.rightTitle, frame: b.observation, other: a.observation,
                               nearby: cues[b.nearbyCue].text)
        if rightTitle == leftTitle { rightTitle = appLocalized("对照画面") }
        return .init(anchorTime: min(max(0, cues[anchor].start), duration - 0.25), leftTime: a.observation.time,
                     rightTime: b.observation.time, leftTitle: leftTitle, rightTitle: rightTitle,
                     evidence: String(format: appLocalized("讲解提到「%@」"), quote))
    }

    private static func distance(_ time: Double, _ cue: SOPCCardNarration) -> Double {
        max(cue.start - time, time - cue.end, 0)
    }

    /// Long transcription segments sometimes span multiple actions. Interpolate
    /// only within that supplied segment; short timestamped cues stay intact.
    private static func clauses(_ cue: SOPCCardNarration) -> [SOPCCardNarration] {
        let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        guard cue.end - cue.start > 6 else { return [.init(start: cue.start, end: cue.end, text: text)] }
        let sentence = text.replacingOccurrences(of: "然后", with: "，然后")
        let parts = sentence.components(separatedBy: CharacterSet(charactersIn: "，。；！？,;!?\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let count = max(1, parts.reduce(0) { $0 + $1.count })
        var position = 0
        return parts.map {
            let start = position
            position += $0.count
            let span = (cue.end - cue.start) / Double(count)
            return .init(start: cue.start + Double(start) * span, end: cue.start + Double(position) * span, text: $0)
        }
    }

    private static func containsContrast(_ text: String) -> Bool {
        ["对比", "区别", "相比", "切换", "分别", "两种", "两套", "不同", "之前", "之后", "而是", "instead", "whereas", "compared"].contains { text.localizedCaseInsensitiveContains($0) }
    }

    private static func compact(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: .alphanumerics.inverted).joined()
    }

    private static func terms(_ text: String) -> Set<String> {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var tokens = Set<String>()
        var previous = ""
        for range in tokenizer.tokens(for: text.startIndex..<text.endIndex) {
            let word = compact(String(text[range]))
            if word.count >= 2 && !fillers.contains(word) { tokens.insert(word) }
            if word.count == 1, previous.count == 1, (previous + word).range(of: #"^\p{Han}{2}$"#, options: .regularExpression) != nil {
                let joined = previous + word
                if !fillers.contains(joined) { tokens.insert(joined) }
            }
            previous = word
        }
        return tokens
    }

    private static func isStyleInstruction(_ text: String) -> Bool {
        var remaining = text
        for phrase in ["最能看出", "最能体现", "最适合", "挑一段", "给观众", "讲解里", "教程中", "教程里", "同一段", "前后对照", "两张图", "两张真实画面", "并排说明", "画面变化", "在录屏中", "保留原声", "写标题"] {
            remaining = remaining.replacingOccurrences(of: phrase, with: " ")
        }
        return terms(remaining).isEmpty
    }

    private static func cleanSubject(_ text: String) -> String {
        let prefix = #"^(?:(?:两张图|一张对照卡|两张画面|一张卡|教程里|还有一个叫|还有一个|叫做|讲清楚|讲清|说清楚|说清|让观众看到|我想看看|请|请你|帮我|帮忙|给我|让我们|想要|希望|想|我想|把|将|用|找出|比较|选出|对照|展示|对比|比较一下|在|左边|右边|左侧|右侧|左图|右图|用来|显示|放上|放|是|看一看|看看|讲解|说明|一下|一下子)\s*)+"#
        let suffix = #"(?:的界面分别长什么样|的界面各是什么样|分别长什么样|分别是什么样|分别怎么用|分别如何使用|的操作|的过程|[的]?区别|[的]?差异|[的]?差别|[的]?变化|[的]?对比|这两个界面|这两种模式|两个画面|放在一起|并排展示|适合放在哪里|做个对照|对照一下|做对照|并排讲清楚|并排讲清|有哪些不同|有何不同|有什么不同|有什么不一样|并排说明变化|保留原声)[。？！？，,、；;\s]*$"#
        var s = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "「」『』“”\"，。？！？，,、；;：:")))
        s = s.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: suffix, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "「」『』“”\"，。？！？，,、；;：:")))
    }

    private static func requestedPair(_ prompt: String) -> [String]? {
        let patterns = [
            #"左(?:边|侧|图|面|栏)?(?:是|用|放|展示|显示|为|选|取)?[：:\s]*(.+?)[，,、；;\s]*右(?:边|侧|图|面|栏)?(?:是|用|放|展示|显示|为|选|取)?[：:\s]*(.+)$"#,
            #"先(?:看|展示|放|选|讲|介绍)?(.+?)[，,、；;\s]*(?:再|然后)(?:看|展示|放|选|讲|介绍)(.+)$"#,
            #"(?i)^\s*(?:compare\s+)?(.+?)\s+(?:vs\.?|versus|and|with)\s+(.+)$"#,
            #"(.+?)(?:以及|对比于|对比|相比|与|和|跟|→|↔)(.+)"#
        ]
        for (index, pattern) in patterns.enumerated() {
            let input = index == 0 ? prompt : cleanSubject(prompt)
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
                  let l = Range(m.range(at: 1), in: input), let r = Range(m.range(at: 2), in: input) else { continue }
            let sides = [cleanSubject(String(input[l])), cleanSubject(String(input[r]))]
            if sides.allSatisfy({ (2...32).contains($0.count) && !terms($0).isEmpty }) { return sides }
        }
        return nil
    }

    private static func lexical(_ query: Query, text: String) -> Double {
        guard !query.terms.isEmpty else { return 0 }
        if query.compact.count > 1 && text.contains(query.compact) { return 1 }
        let shared = query.terms.filter { text.contains($0) }
        return Double(shared.reduce(0) { $0 + min(4, $1.count) }) / Double(query.terms.reduce(0) { $0 + min(4, $1.count) })
    }

    private static func relevance(_ query: Query, cues: [SOPCCardNarration], text: [String]) -> [Double] {
        guard !query.terms.isEmpty else { return Array(repeating: 0, count: cues.count) }
        let language: NLLanguage = query.text.range(of: #"\p{Han}"#, options: .regularExpression) != nil ? .simplifiedChinese : .english
        let embedding = NLEmbedding.sentenceEmbedding(for: language)
        let lexicalScores = text.map { lexical(query, text: $0) }
        // The bundled sentence model can break keyword ties. Its similarity on
        // its own is deliberately held below the evidence gate unless very close.
        return cues.indices.map { i in
            let lexical = lexicalScores[i]
            guard lexical < 1, let embedding,
                  lexical > 0 || cues.count <= 100 else { return lexical }
            let distance = embedding.distance(between: query.text, and: String(cues[i].text.prefix(100)))
            guard distance.isFinite else { return lexical }
            if distance < 0.17 { return max(lexical, 0.52) }
            return min(1, lexical + min(0.16, max(0, (0.48 - distance) * 0.65)))
        }
    }

    private static func screenScores(_ query: Query, lines: [[String]]) -> [Double] {
        guard !query.terms.isEmpty else { return Array(repeating: 0, count: lines.count) }
        // Fixed navigation and project names recur on every screen. Prefer text
        // specific to the current view over a matched tab in the menu bar.
        let counts = Dictionary(uniqueKeysWithValues: query.terms.map { term in
            (term, lines.lazy.filter { $0.contains(where: { $0.contains(term) }) }.count)
        })
        return lines.map { frame in
            let whole = frame.joined(separator: " ")
            let coverage = query.terms.reduce(0.0) { total, term in
                guard whole.contains(term) else { return total }
                let rarity = 1 - Double(counts[term] ?? 0) / Double(lines.count)
                return total + 0.12 + 0.88 * rarity
            } / Double(query.terms.count)
            return coverage
        }
    }

    private static func visualChange(_ a: [UInt8], _ b: [UInt8]) -> Double? {
        guard !a.isEmpty, a.count == b.count else { return nil }
        let imageEnd = a.count >= 256 ? a.count * 87 / 100 : a.count
        var delta = 0
        for i in 0..<imageEnd { delta += abs(Int(a[i]) - Int(b[i])) }
        return Double(delta) / (255 * Double(imageEnd))
    }

    private static func title(subject: String?, fallback: String, frame: SOPCCardObservation, other: SOPCCardObservation, nearby: String) -> String {
        if let subject, !subject.isEmpty { return String(subject.prefix(28)) }
        let spoken = compact(nearby)
        let common = Set(other.words.map(compact))
        let options = frame.words.filter { (2...14).contains($0.count) && !common.contains(compact($0)) && $0.first?.isLetter == true }
        let ranked = options.map { ($0, lexical(Query($0), text: spoken)) }.filter { $0.1 > 0.45 }
        if let best = ranked.max(by: { $0.1 < $1.1 }) { return best.0 }
        // A short, distinctive interface label remains grounded in the frame
        // when the narrator uses a pronoun instead of naming the control.
        let readable = options.first {
            $0.count >= 3 && $0.count <= 10 && !$0.contains(where: \.isNumber)
                && !terms($0).isEmpty && !spoken.contains(compact($0))
        }
        return readable ?? fallback
    }
}
