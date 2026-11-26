import Foundation

// MARK: - Teleprompter Presentation Modes & Structured Models

enum TeleprompterDisplayMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case verbatim
    case structured
    case mindMap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .verbatim: appLocalized("逐字稿")
        case .structured: appLocalized("结构化")
        case .mindMap: appLocalized("思维导图")
        }
    }

    var subtitle: String {
        switch self {
        case .verbatim: appLocalized("口语逐句跟读 · 重点与气口高亮")
        case .structured: appLocalized("分段提纲卡片 · 防念稿自然发挥")
        case .mindMap: appLocalized("核心脑图分支 · 一眼看清逻辑骨架")
        }
    }

    var symbol: String {
        switch self {
        case .verbatim: "text.alignleft"
        case .structured: "rectangle.grid.1x2.fill"
        case .mindMap: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct TeleprompterOutlineSection: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var badge: String
    var title: String
    var bullets: [String]
    var screenAction: String?
    var charRangeStart: Int

    init(
        id: UUID = UUID(),
        badge: String,
        title: String,
        bullets: [String],
        screenAction: String? = nil,
        charRangeStart: Int = 0
    ) {
        self.id = id
        self.badge = badge
        self.title = title
        self.bullets = bullets
        self.screenAction = screenAction
        self.charRangeStart = charRangeStart
    }

    var estimatedSeconds: Int {
        let totalChars = title.count + bullets.reduce(0) { $0 + $1.count }
        return max(5, Int((Double(totalChars) / 3.8).rounded()))
    }
}

struct TeleprompterMindMapNode: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var title: String
    var cue: String?
    var isCollapsed: Bool
    var children: [TeleprompterMindMapNode]

    init(
        id: UUID = UUID(),
        title: String,
        cue: String? = nil,
        isCollapsed: Bool = false,
        children: [TeleprompterMindMapNode] = []
    ) {
        self.id = id
        self.title = title
        self.cue = cue
        self.isCollapsed = isCollapsed
        self.children = children
    }
}

struct FlatMindMapPlayableNode: Identifiable, Equatable, Sendable {
    let id: UUID
    let depth: Int
    let branchIndex: Int
    let title: String
    let cue: String?
    let approxCharOffset: Int
}

// MARK: - Rich Script Tokenization (Stage Cues, Emphasis & Breath Marks)

enum TeleprompterRichToken: Equatable, Sendable {
    case text(String, rawRange: Range<Int>)
    case emphasis(String, rawRange: Range<Int>)
    case stageCue(String, rawRange: Range<Int>)
    case breathPause(rawRange: Range<Int>)
    case newline(rawRange: Range<Int>)
}

enum TeleprompterRichTokenizer {
    /// Parses a raw script into rich visual tokens:
    /// - `[👉 切到终端]` or `[演示：...]` -> `.stageCue` (visual reminder for screen recording, skipped by voice matching)
    /// - `**重点内容**` -> `.emphasis`
    /// - ` / ` or `｜` -> `.breathPause`
    static func tokenize(_ script: String) -> [TeleprompterRichToken] {
        let chars = Array(script)
        guard !chars.isEmpty else { return [] }
        var tokens: [TeleprompterRichToken] = []
        var i = 0
        var plainStart: Int?

        func flushPlain(upTo end: Int) {
            guard let start = plainStart, start < end else {
                plainStart = nil
                return
            }
            tokens.append(.text(String(chars[start..<end]), rawRange: start..<end))
            plainStart = nil
        }

        while i < chars.count {
            let ch = chars[i]

            if ch == "\n" {
                flushPlain(upTo: i)
                tokens.append(.newline(rawRange: i..<(i + 1)))
                i += 1
                continue
            }

            // Stage direction cue `[...]` (single line, length <= 48)
            if ch == "[" || ch == "【" {
                let closing: Character = (ch == "[") ? "]" : "】"
                var end = i + 1
                while end < chars.count, chars[end] != closing, chars[end] != "\n", (end - i) <= 48 {
                    end += 1
                }
                if end < chars.count, chars[end] == closing, end > i + 1 {
                    let inner = String(chars[(i + 1)..<end]).trimmingCharacters(in: .whitespaces)
                    // Treat `[👉 ...]`, `[演示...]`, `[画面...]`, `[操作...]`, `[切...]` or ASCII `[...]` as stage cues;
                    // keep section headers like `【开场钩子】` if they are at line start and don't look like stage actions as emphasis!
                    let isLineHeading = (ch == "【") && !inner.contains("👉") && !inner.hasPrefix("演示") && !inner.hasPrefix("画面") && !inner.hasPrefix("操作") && !inner.hasPrefix("动作") && !inner.hasPrefix("切")
                    flushPlain(upTo: i)
                    if isLineHeading {
                        tokens.append(.emphasis("【\(inner)】", rawRange: i..<(end + 1)))
                    } else {
                        tokens.append(.stageCue(inner, rawRange: i..<(end + 1)))
                    }
                    i = end + 1
                    continue
                }
            }

            // Emphasis `**...**`
            if ch == "*", i + 1 < chars.count, chars[i + 1] == "*" {
                var end = i + 2
                while end + 1 < chars.count, !(chars[end] == "*" && chars[end + 1] == "*"), chars[end] != "\n" {
                    end += 1
                }
                if end + 1 < chars.count, chars[end] == "*", chars[end + 1] == "*", end > i + 2 {
                    flushPlain(upTo: i)
                    let inner = String(chars[(i + 2)..<end])
                    tokens.append(.emphasis(inner, rawRange: i..<(end + 2)))
                    i = end + 2
                    continue
                }
            }

            // Breath pause `/` (surrounded by spaces or CJK punctuation/letters, not inside URLs/numbers like 9:16 or 1/2)
            if ch == "｜" || (ch == "/" && isBreathSlash(chars: chars, at: i)) {
                flushPlain(upTo: i)
                tokens.append(.breathPause(rawRange: i..<(i + 1)))
                i += 1
                continue
            }

            if plainStart == nil {
                plainStart = i
            }
            i += 1
        }
        flushPlain(upTo: chars.count)
        return tokens
    }

    private static func isBreathSlash(chars: [Character], at index: Int) -> Bool {
        let prev = index > 0 ? chars[index - 1] : " "
        let next = index + 1 < chars.count ? chars[index + 1] : " "
        if prev.isNumber && next.isNumber { return false }
        if prev == ":" || next == "/" || prev == "/" { return false }
        if prev.isASCII && prev.isLetter && next.isASCII && next.isLetter { return false }
        return true
    }

    /// Strips non-spoken `[stage cues]` while preserving a 1-to-1 index map back to the raw script.
    static func spokenIndexMap(for script: String) -> (spokenText: String, rawIndexForSpoken: [Int]) {
        let tokens = tokenize(script)
        var spokenChars: [Character] = []
        var rawMap: [Int] = []
        for token in tokens {
            switch token {
            case let .text(str, rawRange):
                for (offset, c) in str.enumerated() {
                    spokenChars.append(c)
                    rawMap.append(min(rawRange.lowerBound + offset, rawRange.upperBound - 1))
                }
            case let .emphasis(str, rawRange):
                for (offset, c) in str.enumerated() {
                    spokenChars.append(c)
                    rawMap.append(min(rawRange.lowerBound + offset, rawRange.upperBound - 1))
                }
            case .stageCue, .breathPause:
                continue
            case let .newline(rawRange):
                spokenChars.append(" ")
                rawMap.append(rawRange.lowerBound)
            }
        }
        return (String(spokenChars), rawMap)
    }
}

// MARK: - Bidirectional Converter (Script <-> Structured Outline <-> Mind-Map)

enum TeleprompterStructureConverter {
    private static let defaultBadges = ["🎯 开场钩子", "💡 核心痛点", "🛠️ 实操演示", "🚀 进阶细节", "✨ 总结行动"]

    /// Parses any free-form or structured script into clean stage cards with character offsets.
    static func parseOutline(from script: String) -> [TeleprompterOutlineSection] {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [
                TeleprompterOutlineSection(
                    badge: "🎯 开场钩子",
                    title: "一句话点明今天要解决的问题",
                    bullets: ["先看最终效果", "告诉观众能省多少时间"]
                )
            ]
        }

        let rawLines = script.components(separatedBy: .newlines)
        struct RawBlock {
            var heading: String?
            var lines: [String] = []
            var startOffset: Int
        }

        var blocks: [RawBlock] = []
        var runningOffset = 0
        var currentBlock: RawBlock?

        for rawLine in rawLines {
            let lineLen = rawLine.count + 1
            let clean = rawLine.trimmingCharacters(in: .whitespaces)
            defer { runningOffset += lineLen }

            if clean.isEmpty {
                if let existing = currentBlock, !existing.lines.isEmpty || existing.heading != nil {
                    blocks.append(existing)
                    currentBlock = nil
                }
                continue
            }

            if let heading = extractHeadingIfPresent(clean) {
                if let existing = currentBlock, !existing.lines.isEmpty || existing.heading != nil {
                    blocks.append(existing)
                }
                currentBlock = RawBlock(heading: heading, lines: [], startOffset: runningOffset)
            } else {
                if currentBlock == nil {
                    currentBlock = RawBlock(heading: nil, lines: [], startOffset: runningOffset)
                }
                currentBlock?.lines.append(clean)
            }
        }
        if let existing = currentBlock, !existing.lines.isEmpty || existing.heading != nil {
            blocks.append(existing)
        }

        // If user pasted one single dense block without blank lines, split by sentences into 2-4 cards
        if blocks.count == 1, blocks[0].heading == nil, blocks[0].lines.count <= 2 {
            let fullLine = blocks[0].lines.joined(separator: " ")
            let sentences = splitIntoSentences(fullLine)
            if sentences.count >= 3 {
                let grouped = splitDenseSentences(sentences)
                var searchFrom = script.startIndex
                blocks = grouped.map { group in
                    let firstSentence = group.first ?? ""
                    let offset: Int
                    if !firstSentence.isEmpty,
                       let found = script.range(of: firstSentence, range: searchFrom..<script.endIndex) {
                        offset = script.distance(from: script.startIndex, to: found.lowerBound)
                        searchFrom = found.upperBound
                    } else {
                        offset = script.distance(from: script.startIndex, to: searchFrom)
                    }
                    return RawBlock(heading: nil, lines: group, startOffset: offset)
                }
            }
        }

        var sections: [TeleprompterOutlineSection] = []
        for (idx, block) in blocks.enumerated() {
            var actionCues: [String] = []
            var cleanBullets: [String] = []

            for line in block.lines {
                let (strippedLine, cues) = extractStageCues(from: line)
                actionCues.append(contentsOf: cues)
                let bulletCandidate = stripBulletPrefix(strippedLine)
                if !bulletCandidate.isEmpty {
                    let clauses = splitLongLineIntoBullets(bulletCandidate)
                    cleanBullets.append(contentsOf: clauses)
                }
            }

            let rawHeading = block.heading ?? ""
            let (cleanHeading, headingCues) = extractStageCues(from: rawHeading)
            actionCues.insert(contentsOf: headingCues, at: 0)

            let badge = inferBadge(from: cleanHeading, index: idx, total: blocks.count)
            let title: String
            if !cleanHeading.isEmpty {
                title = stripStageBadgePrefix(cleanHeading)
            } else if let first = cleanBullets.first {
                title = summarizePhrase(first, maxChars: 22)
                if cleanBullets.count > 1 {
                    cleanBullets.removeFirst()
                }
            } else {
                title = badge
            }

            if cleanBullets.isEmpty {
                cleanBullets = [title]
            }

            sections.append(
                TeleprompterOutlineSection(
                    badge: badge,
                    title: title,
                    bullets: Array(cleanBullets.prefix(5)),
                    screenAction: actionCues.first,
                    charRangeStart: block.startOffset
                )
            )
        }

        return sections
    }

    /// Converts structured outline cards back into a natural, well-spaced teleprompter script.
    static func renderScript(from sections: [TeleprompterOutlineSection]) -> String {
        guard !sections.isEmpty else { return "" }
        var paragraphs: [String] = []
        for section in sections {
            var lines: [String] = []
            let headerText = section.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let badgeText = section.badge.trimmingCharacters(in: .whitespacesAndNewlines)
            if !badgeText.isEmpty {
                lines.append("【\(badgeText)】\(headerText.isEmpty ? "" : " " + headerText)")
            } else if !headerText.isEmpty {
                lines.append("【\(headerText)】")
            }
            if let action = section.screenAction?.trimmingCharacters(in: .whitespacesAndNewlines), !action.isEmpty {
                let cleanAction = action.hasPrefix("👉") ? action : "👉 \(action)"
                lines.append("[\(cleanAction)]")
            }
            for bullet in section.bullets {
                let trimmed = bullet.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed != headerText {
                    lines.append(trimmed)
                }
            }
            paragraphs.append(lines.joined(separator: "\n"))
        }
        return paragraphs.joined(separator: "\n\n")
    }

    /// Builds a clean 3-level Mind-Map tree (`中心主题 -> 一级主干 -> 二级关键词胶囊`) from a script.
    static func parseMindMap(from script: String, fallbackTitle: String? = nil) -> TeleprompterMindMapNode {
        let sections = parseOutline(from: script)
        let rootTitle: String = {
            if let explicit = fallbackTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return summarizePhrase(explicit, maxChars: 14)
            }
            if let firstLine = script.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                let cleaned = stripBulletPrefix(extractStageCues(from: firstLine).stripped)
                if cleaned.hasPrefix("# ") || cleaned.hasPrefix("主题：") {
                    return summarizePhrase(
                        cleaned.replacingOccurrences(of: "# ", with: "").replacingOccurrences(of: "主题：", with: ""),
                        maxChars: 14
                    )
                }
            }
            if let first = sections.first {
                return summarizePhrase(first.title, maxChars: 14)
            }
            return appLocalized("口播核心脉络")
        }()

        let branches: [TeleprompterMindMapNode] = sections.map { section in
            let branchLabel = summarizePhrase(
                section.title.isEmpty ? section.badge : section.title,
                maxChars: 14
            )
            let leafNodes: [TeleprompterMindMapNode] = section.bullets.prefix(4).compactMap { bullet in
                let short = summarizePhrase(bullet, maxChars: 16)
                guard !short.isEmpty, short != branchLabel else { return nil }
                return TeleprompterMindMapNode(title: short)
            }
            return TeleprompterMindMapNode(
                title: branchLabel,
                cue: section.screenAction,
                children: leafNodes
            )
        }

        return TeleprompterMindMapNode(
            title: rootTitle,
            children: branches.isEmpty ? [TeleprompterMindMapNode(title: appLocalized("核心观点"))] : branches
        )
    }

    /// Converts an edited Mind-Map tree back into structured sections and spoken script.
    static func renderOutline(from mindMap: TeleprompterMindMapNode) -> [TeleprompterOutlineSection] {
        guard !mindMap.children.isEmpty else {
            return [
                TeleprompterOutlineSection(
                    badge: "🎯 核心主题",
                    title: mindMap.title,
                    bullets: [mindMap.title],
                    screenAction: mindMap.cue
                )
            ]
        }

        var offset = 0
        return mindMap.children.enumerated().map { idx, branch in
            let badge = defaultBadges[min(idx, defaultBadges.count - 1)]
            var bullets: [String] = []
            for child in branch.children {
                var line = child.title
                if let sub = child.children.first?.title, !sub.isEmpty {
                    line += "：\(sub)"
                }
                bullets.append(line)
            }
            if bullets.isEmpty {
                bullets = [branch.title]
            }
            let section = TeleprompterOutlineSection(
                badge: badge,
                title: branch.title,
                bullets: bullets,
                screenAction: branch.cue,
                charRangeStart: offset
            )
            offset += branch.title.count + bullets.reduce(0) { $0 + $1.count } + 8
            return section
        }
    }

    static func renderScript(from mindMap: TeleprompterMindMapNode) -> String {
        renderScript(from: renderOutline(from: mindMap))
    }

    /// Flattens the Mind-Map in speaking order so voice-sync and `↑/↓` step cleanly through branches.
    static func flattenedPlayableNodes(
        root: TeleprompterMindMapNode,
        totalScriptChars: Int
    ) -> [FlatMindMapPlayableNode] {
        var list: [FlatMindMapPlayableNode] = []
        func walk(_ node: TeleprompterMindMapNode, depth: Int, branchIdx: Int) {
            if depth > 0 {
                list.append(
                    FlatMindMapPlayableNode(
                        id: node.id,
                        depth: depth,
                        branchIndex: branchIdx,
                        title: node.title,
                        cue: node.cue,
                        approxCharOffset: 0
                    )
                )
            }
            guard !node.isCollapsed else { return }
            for (idx, child) in node.children.enumerated() {
                walk(child, depth: depth + 1, branchIdx: depth == 0 ? idx : branchIdx)
            }
        }
        walk(root, depth: 0, branchIdx: 0)
        guard !list.isEmpty else {
            return [
                FlatMindMapPlayableNode(
                    id: root.id,
                    depth: 0,
                    branchIndex: 0,
                    title: root.title,
                    cue: root.cue,
                    approxCharOffset: 0
                )
            ]
        }
        let count = list.count
        let safeTotal = max(totalScriptChars, count)
        return list.enumerated().map { idx, item in
            let approx = Int((Double(idx) / Double(count)) * Double(safeTotal))
            return FlatMindMapPlayableNode(
                id: item.id,
                depth: item.depth,
                branchIndex: item.branchIndex,
                title: item.title,
                cue: item.cue,
                approxCharOffset: approx
            )
        }
    }

    static func activeSectionIndex(forCharIndex charIndex: Int, in sections: [TeleprompterOutlineSection]) -> Int {
        guard !sections.isEmpty else { return 0 }
        var active = 0
        for (idx, sec) in sections.enumerated() where charIndex >= sec.charRangeStart {
            active = idx
        }
        return active
    }

    static func activeMindMapNodeID(
        forCharIndex charIndex: Int,
        in root: TeleprompterMindMapNode,
        totalScriptChars: Int
    ) -> UUID {
        let flat = flattenedPlayableNodes(root: root, totalScriptChars: totalScriptChars)
        guard !flat.isEmpty else { return root.id }
        var chosen = flat[0].id
        for item in flat where charIndex >= item.approxCharOffset {
            chosen = item.id
        }
        return chosen
    }

    // MARK: Private Text Helpers

    private static func extractHeadingIfPresent(_ line: String) -> String? {
        if line.hasPrefix("#") {
            return line.drop(while: { $0 == "#" || $0 == " " }).description
        }
        if line.hasPrefix("【"), let closeIdx = line.firstIndex(of: "】") {
            let inside = String(line[line.index(after: line.startIndex)..<closeIdx])
            let after = String(line[line.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
            if !inside.contains("👉") && !inside.hasPrefix("演示") && !inside.hasPrefix("画面") {
                return after.isEmpty ? inside : "\(inside) · \(after)"
            }
        }
        let stepPrefixes = ["第一部分", "第二部分", "第三部分", "第四部分", "第一步", "第二步", "第三步", "第四步", "开场：", "痛点：", "总结："]
        if stepPrefixes.contains(where: { line.hasPrefix($0) }), line.count <= 34 {
            return line
        }
        return nil
    }

    private static func extractStageCues(from text: String) -> (stripped: String, cues: [String]) {
        let tokens = TeleprompterRichTokenizer.tokenize(text)
        var stripped = ""
        var cues: [String] = []
        for tok in tokens {
            switch tok {
            case let .text(s, _), let .emphasis(s, _):
                stripped += s
            case let .stageCue(c, _):
                cues.append(c)
            case .breathPause:
                stripped += " "
            case .newline:
                stripped += "\n"
            }
        }
        return (stripped.trimmingCharacters(in: .whitespacesAndNewlines), cues)
    }

    private static func stripBulletPrefix(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        let prefixes = ["- ", "• ", "* ", "· "]
        for p in prefixes where s.hasPrefix(p) {
            s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        if let range = s.range(of: #"^\d+[\.\、\)]\s*"#, options: .regularExpression) {
            s = String(s[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    private static func stripStageBadgePrefix(_ heading: String) -> String {
        if let dotRange = heading.range(of: " · ") {
            return String(heading[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return heading.replacingOccurrences(of: "【", with: "").replacingOccurrences(of: "】", with: "").trimmingCharacters(in: .whitespaces)
    }

    private static func inferBadge(from heading: String, index: Int, total: Int) -> String {
        if heading.contains("开场") || heading.contains("钩子") || heading.contains("引入") { return "🎯 开场钩子" }
        if heading.contains("痛点") || heading.contains("问题") || heading.contains("为什么") { return "💡 核心痛点" }
        if heading.contains("演示") || heading.contains("实操") || heading.contains("步骤") || heading.contains("第一") || heading.contains("第二") {
            return "🛠️ 实操要点 \(index + 1)"
        }
        if heading.contains("总结") || heading.contains("最后") || heading.contains("行动") || (total >= 3 && index == total - 1) {
            return "✨ 总结行动"
        }
        if index == 0 { return "🎯 开场引入" }
        return "📌 核心要点 \(index + 1)"
    }

    private static func splitIntoSentences(_ text: String) -> [String] {
        var result: [String] = []
        var buf = ""
        for ch in text {
            buf.append(ch)
            if "。！？!?；;\n".contains(ch) {
                let clean = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { result.append(clean) }
                buf = ""
            }
        }
        let rem = buf.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rem.isEmpty { result.append(rem) }
        return result
    }

    private static func splitLongLineIntoBullets(_ line: String) -> [String] {
        let sentences = splitIntoSentences(line)
        if sentences.count > 1 { return sentences }
        if line.count > 44 {
            let clauses = line.components(separatedBy: CharacterSet(charactersIn: "，,")).map {
                $0.trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
            if clauses.count >= 3 {
                var grouped: [String] = []
                var current = ""
                for clause in clauses {
                    if current.isEmpty {
                        current = clause
                    } else if current.count + clause.count <= 26 {
                        current += "，\(clause)"
                    } else {
                        grouped.append(current)
                        current = clause
                    }
                }
                if !current.isEmpty { grouped.append(current) }
                return grouped
            }
        }
        return [line]
    }

    private static func summarizePhrase(_ text: String, maxChars: Int) -> String {
        let cleaned = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "/", with: "")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "。！？，；：、")))
        guard cleaned.count > maxChars else { return cleaned }
        if let commaIdx = cleaned.firstIndex(where: { "，,：:；;".contains($0) }) {
            let prefix = String(cleaned[..<commaIdx]).trimmingCharacters(in: .whitespaces)
            if prefix.count >= 4 && prefix.count <= maxChars + 2 {
                return String(prefix.prefix(maxChars))
            }
        }
        return String(cleaned.prefix(maxChars)) + "…"
    }
}

// Helper for single-paragraph splitting in parseOutline
private extension TeleprompterStructureConverter {
    static func splitDenseSentences(_ sentences: [String]) -> [[String]] {
        let targetCards = min(4, max(2, (sentences.count + 1) / 2))
        let perCard = max(1, (sentences.count + targetCards - 1) / targetCards)
        var groups: [[String]] = []
        var idx = 0
        while idx < sentences.count {
            let end = min(sentences.count, idx + perCard)
            groups.append(Array(sentences[idx..<end]))
            idx = end
        }
        return groups
    }
}

// MARK: - Unified LLM Configuration & AI Script Studio Service

enum TeleprompterAIAction: Equatable, Sendable {
    case colloquial
    case structured
    case mindMap
    case condense
    case expandFromTopic(topic: String, durationSeconds: Int)

    var displayTitle: String {
        switch self {
        case .colloquial: appLocalized("一键口语化")
        case .structured: appLocalized("一键结构化")
        case .mindMap: appLocalized("一键转思维导图")
        case .condense: appLocalized("精简口播")
        case .expandFromTopic: appLocalized("AI 生成口播稿")
        }
    }
}

struct TeleprompterLLMConfig: Equatable, Sendable {
    let baseURL: String
    let model: String
    let apiKey: String?

    var isLocalOllama: Bool {
        let lower = baseURL.lowercased()
        return lower.contains("127.0.0.1:11434") || lower.contains("localhost:11434")
    }

    var isConfigured: Bool {
        guard !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if isLocalOllama { return true }
        return (apiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }

    var effectiveKey: String {
        if let k = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty {
            return k
        }
        return isLocalOllama ? "ollama" : ""
    }

    var effectiveModel: String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let lower = baseURL.lowercased()
        if lower.contains("deepseek.com") { return "deepseek-chat" }
        if lower.contains("dashscope.aliyuncs.com") { return "qwen-plus" }
        if lower.contains("moonshot.cn") { return "moonshot-v1-8k" }
        if lower.contains("bigmodel.cn") { return "glm-4-flash" }
        if lower.contains("siliconflow.cn") { return "deepseek-ai/DeepSeek-V3" }
        if lower.contains("openrouter.ai") { return "openai/gpt-4.1-mini" }
        if isLocalOllama { return "qwen2.5:7b" }
        return "gpt-4.1-mini"
    }

    var providerShortName: String {
        let lower = baseURL.lowercased()
        if lower.contains("deepseek.com") { return "DeepSeek" }
        if lower.contains("openai.com") { return "OpenAI" }
        if lower.contains("dashscope.aliyuncs.com") { return "通义千问" }
        if lower.contains("moonshot.cn") { return "Kimi" }
        if lower.contains("bigmodel.cn") { return "智谱 GLM" }
        if lower.contains("siliconflow.cn") { return "SiliconFlow" }
        if lower.contains("volces.com") { return "火山方舟" }
        if lower.contains("openrouter.ai") { return "OpenRouter" }
        if isLocalOllama { return "Ollama 本地" }
        return "OpenAI 兼容"
    }
}

struct TeleprompterConnectionProbe: Equatable, Sendable {
    let providerName: String
    let model: String
    let latencyMs: Int
    let replyPreview: String
}

struct TeleprompterAIOutput: Equatable, Sendable {
    let script: String
    let sections: [TeleprompterOutlineSection]
    let mindMap: TeleprompterMindMapNode
    let preferredMode: TeleprompterDisplayMode
    let usedLocalFallback: Bool
    let statusSummary: String
}

enum TeleprompterAIServiceError: LocalizedError {
    case invalidEndpoint(String)
    case missingAPIKey
    case httpError(status: Int, message: String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case let .invalidEndpoint(raw):
            return String(format: appLocalized("接口地址格式无效：%@"), raw)
        case .missingAPIKey:
            return appLocalized("尚未配置大模型 API Key，请先在「设置 → AI」中保存 Key。")
        case let .httpError(status, message):
            return "HTTP \(status): \(message)"
        case .emptyResponse:
            return appLocalized("大模型未返回有效内容，请检查模型名称是否正确。")
        }
    }
}

enum TeleprompterActiveBackend: Equatable, Sendable {
    case codex(executable: String, model: String, effort: String)
    case claude(executable: String, modelSlug: String, modelDisplayName: String, effort: String)
    case antigravity(executable: String, model: String, effort: String)
    case kimi(executable: String, model: String)
    case openAICompatible(TeleprompterLLMConfig)
    case localFallback

    var isReady: Bool {
        if case .localFallback = self { return false }
        return true
    }

    var badgeTitle: String {
        switch self {
        case let .codex(_, model, _):
            return model.isEmpty ? "Codex" : "Codex · \(model)"
        case let .claude(_, _, name, _):
            return "Claude · \(name)"
        case let .antigravity(_, model, _):
            return model.isEmpty ? "Antigravity" : "Antigravity · \(model)"
        case let .kimi(_, model):
            return model.isEmpty ? "Kimi" : "Kimi · \(model)"
        case let .openAICompatible(cfg):
            return "\(cfg.providerShortName) · \(cfg.effectiveModel)"
        case .localFallback:
            return appLocalized("未连接 AI")
        }
    }
}

enum TeleprompterAIService {
    /// Reads the exact same AI provider & model already configured in SREC (`Settings → AI` / `AgentChatModel.shared`),
    /// so the user NEVER needs to configure a second model for the teleprompter!
    @MainActor
    static func resolveActiveBackend(chat: AgentChatModel = .shared) -> TeleprompterActiveBackend {
        let candidate = chat.provider ?? chat.switchableProviders.first
        if let candidate {
            switch candidate {
            case .codex:
                if let exe = AgentCLI.path(for: "codex") {
                    return .codex(executable: exe, model: chat.codexModel, effort: chat.codexEffort)
                }
            case .claude:
                if let exe = AgentCLI.path(for: "claude") {
                    let selected = chat.selectedClaudeModel
                    return .claude(executable: exe, modelSlug: selected.slug, modelDisplayName: selected.name, effort: chat.claudeEffort)
                }
            case .gemini:
                if let exe = AgentCLI.path(for: "agy") {
                    let slug = chat.selectedCLIModel?.slug ?? ""
                    return .antigravity(executable: exe, model: slug, effort: chat.cliEffort)
                }
            case .kimi:
                if let exe = AgentCLI.path(for: "kimi") {
                    let slug = chat.selectedCLIModel?.slug ?? ""
                    return .kimi(executable: exe, model: slug)
                }
            case .api:
                let cfg = currentConfiguration()
                if cfg.isConfigured {
                    return .openAICompatible(cfg)
                }
            }
        }
        let apiCfg = currentConfiguration()
        if apiCfg.isConfigured {
            return .openAICompatible(apiCfg)
        }
        return .localFallback
    }

    /// Reads the OpenAI-compatible LLM configuration (`Keychain` + `UserDefaults`) when `.api` is used.
    static func currentConfiguration(defaults: UserDefaults = .standard) -> TeleprompterLLMConfig {
        let baseURL = defaults.string(forKey: "agent.api.baseURL") ?? "https://api.openai.com/v1"
        let model = defaults.string(forKey: "agent.api.model") ?? "gpt-4.1-mini"
        let key = Keychain.read()
        return TeleprompterLLMConfig(baseURL: baseURL, model: model, apiKey: key)
    }

    /// Normalizes any OpenAI-compatible base URL into its `/chat/completions` endpoint.
    static func resolveChatCompletionsURL(from rawBaseURL: String) -> URL? {
        var trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed)
        }
        // DeepSeek supports both /chat/completions and /v1/chat/completions; standard OpenAI-compatible endpoints end in /v1 or /v3 or /v4.
        return URL(string: trimmed + "/chat/completions")
    }

    /// Sends a lightweight connectivity ping from `Settings → AI` so the user can verify their Key & Model immediately.
    static func testConnection(
        baseURL: String,
        apiKey: String?,
        model: String
    ) async throws -> TeleprompterConnectionProbe {
        let config = TeleprompterLLMConfig(
            baseURL: baseURL,
            model: model,
            apiKey: (apiKey?.isEmpty == false) ? apiKey : Keychain.read()
        )
        guard config.isConfigured else {
            throw TeleprompterAIServiceError.missingAPIKey
        }
        guard let url = resolveChatCompletionsURL(from: config.baseURL) else {
            throw TeleprompterAIServiceError.invalidEndpoint(config.baseURL)
        }

        let start = ContinuousClock.now
        let reply = try await chatCompletion(
            url: url,
            apiKey: config.effectiveKey,
            model: config.effectiveModel,
            systemPrompt: "You are a connectivity check assistant. Reply briefly in <= 8 words.",
            userPrompt: "请回复：连接正常",
            temperature: 0.1,
            timeoutSeconds: 20
        )
        let elapsed = start.duration(to: ContinuousClock.now)
        let ms = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
        return TeleprompterConnectionProbe(
            providerName: config.providerShortName,
            model: config.effectiveModel,
            latencyMs: ms,
            replyPreview: reply.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Runs a 1-click AI script transformation using SREC's already-configured AI model
    /// (`Codex` / `Claude` / `Antigravity` / `Kimi` / `API Key` / `Ollama`), falling back to local rules only if none is connected.
    static func transform(
        script: String,
        action: TeleprompterAIAction,
        backend: TeleprompterActiveBackend? = nil
    ) async throws -> TeleprompterAIOutput {
        let resolvedBackend: TeleprompterActiveBackend
        if let backend {
            resolvedBackend = backend
        } else {
            resolvedBackend = await MainActor.run { resolveActiveBackend() }
        }

        let (sysPrompt, usrPrompt, temp) = buildPrompts(script: script, action: action)
        let rawReply: String
        let providerLabel: String

        switch resolvedBackend {
        case let .codex(executable, model, effort):
            rawReply = try await runCodexPrompt(executable: executable, model: model, effort: effort, systemPrompt: sysPrompt, userPrompt: usrPrompt)
            providerLabel = "Codex"
        case let .claude(executable, modelSlug, modelName, effort):
            rawReply = try await runClaudePrompt(executable: executable, modelSlug: modelSlug, effort: effort, systemPrompt: sysPrompt, userPrompt: usrPrompt)
            providerLabel = "Claude (\(modelName))"
        case let .antigravity(executable, model, effort):
            rawReply = try await runAntigravityPrompt(executable: executable, model: model, effort: effort, systemPrompt: sysPrompt, userPrompt: usrPrompt)
            providerLabel = "Antigravity"
        case let .kimi(executable, model):
            rawReply = try await runKimiPrompt(executable: executable, model: model, systemPrompt: sysPrompt, userPrompt: usrPrompt)
            providerLabel = "Kimi"
        case let .openAICompatible(activeConfig):
            guard activeConfig.isConfigured, let url = resolveChatCompletionsURL(from: activeConfig.baseURL) else {
                return performLocalFallback(script: script, action: action)
            }
            rawReply = try await chatCompletion(
                url: url,
                apiKey: activeConfig.effectiveKey,
                model: activeConfig.effectiveModel,
                systemPrompt: sysPrompt,
                userPrompt: usrPrompt,
                temperature: temp,
                timeoutSeconds: 55
            )
            providerLabel = activeConfig.providerShortName
        case .localFallback:
            if let ollamaReply = await tryLocalOllamaIfRunning(systemPrompt: sysPrompt, userPrompt: usrPrompt) {
                rawReply = ollamaReply
                providerLabel = "Ollama"
            } else {
                return performLocalFallback(script: script, action: action)
            }
        }

        let cleaned = stripReasoningAndFences(rawReply)

        switch action {
        case .colloquial, .condense:
            let newScript = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newScript.isEmpty else { throw TeleprompterAIServiceError.emptyResponse }
            let sections = TeleprompterStructureConverter.parseOutline(from: newScript)
            let mindMap = TeleprompterStructureConverter.parseMindMap(from: newScript)
            return TeleprompterAIOutput(
                script: newScript,
                sections: sections,
                mindMap: mindMap,
                preferredMode: .verbatim,
                usedLocalFallback: false,
                statusSummary: "\(providerLabel) · 已完成\(action.displayTitle)"
            )

        case .structured:
            let parsedSections = parseStructuredJSONOrMarkdown(cleaned)
            let finalScript = TeleprompterStructureConverter.renderScript(from: parsedSections)
            let reindexed = TeleprompterStructureConverter.parseOutline(from: finalScript)
            let mindMap = TeleprompterStructureConverter.parseMindMap(from: finalScript)
            return TeleprompterAIOutput(
                script: finalScript,
                sections: reindexed.isEmpty ? parsedSections : reindexed,
                mindMap: mindMap,
                preferredMode: .structured,
                usedLocalFallback: false,
                statusSummary: "\(providerLabel) · 已提炼 \(parsedSections.count) 张结构化提纲卡"
            )

        case .mindMap:
            let mindMap = parseMindMapJSONOrFallback(cleaned, originalScript: script)
            let sections = TeleprompterStructureConverter.parseOutline(from: script)
            return TeleprompterAIOutput(
                script: script,
                sections: sections,
                mindMap: mindMap,
                preferredMode: .mindMap,
                usedLocalFallback: false,
                statusSummary: "\(providerLabel) · 已生成 \(mindMap.children.count) 大主干思维导图"
            )

        case .expandFromTopic:
            if let bundle = parseFullBundleJSON(cleaned) {
                let reindexed = TeleprompterStructureConverter.parseOutline(from: bundle.script)
                return TeleprompterAIOutput(
                    script: bundle.script,
                    sections: reindexed.isEmpty ? bundle.sections : reindexed,
                    mindMap: bundle.mindMap,
                    preferredMode: .verbatim,
                    usedLocalFallback: false,
                    statusSummary: "\(providerLabel) · 已生成口播稿 + 结构化提纲 + 思维导图"
                )
            } else {
                let newScript = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                let sections = TeleprompterStructureConverter.parseOutline(from: newScript)
                let mindMap = TeleprompterStructureConverter.parseMindMap(from: newScript)
                return TeleprompterAIOutput(
                    script: newScript,
                    sections: sections,
                    mindMap: mindMap,
                    preferredMode: .verbatim,
                    usedLocalFallback: false,
                    statusSummary: "\(providerLabel) · 已生成口播初稿"
                )
            }
        }
    }

    // MARK: - Prompts Matched to SREC Screen-Recording + Camera Creators (Kaipai Style)

    static func buildPrompts(script: String, action: TeleprompterAIAction) -> (system: String, user: String, temperature: Double) {
        switch action {
        case .colloquial:
            let sys = """
            你是顶级短视频与桌面录屏教程导演（擅长「开拍」式自然口播改稿）。
            请把用户的生硬书面稿，改写成自然、真诚、有呼吸感、像坐在电脑前跟朋友面对面分享的【高留存口语逐字稿】。
            严格遵循以下细节：
            1. 彻底去掉“此外、综上所述、旨在、通过…实现、不仅如此”等书面腔与AI爹味，改用大白话短句（每小句 8~16 字）。
            2. 在需要自然换气或停顿的转折处加 ` / ` 符号，帮主讲人稳住节奏。
            3. 每段挑出 1~2 个最关键的数字、结论或动作词，用 `**重点词**` 包裹（提词器会自动标亮重音）。
            4. 如果涉及电脑屏幕操作演示，在对应句子前保留或补充 `[👉 切到XX界面演示]` 这类简短动作提示（方括号内不超过12字，主讲人看到就知道手上该点哪里，又不会误念出来）。
            5. 只直接输出改写后的提词正文，不要任何解释、前言或总结。
            """
            return (sys, "请将以下文稿改写为自然口语化的录屏口播提词稿：\n\n\(script)", 0.65)

        case .condense:
            let sys = """
            你是干练的产品演示导演。请将用户的口播稿精简压缩约 35%，砍掉铺垫废话、重复表达和自嗨词，保留：
            1. 前 3 秒抓人钩子；2. 最核心的实操结论；3. 结尾一句话收束。
            保留 `**重点词**`、` / ` 换气符以及必要的 `[👉 屏幕操作]` 提示。只直接输出精简后的口播正文。
            """
            return (sys, "请精简以下口播稿：\n\n\(script)", 0.5)

        case .structured:
            let sys = """
            你是专业口播与录屏演示架构师。请把用户的文稿提炼成「心中有骨架、现场自然发挥、告别念稿机器感」的结构化提纲卡片，并严格输出 JSON（不要代码块以外的任何废话）：
            {
              "sections": [
                {
                  "badge": "🎯 开场钩子",
                  "title": "一句话核心抓手（<=16字）",
                  "screenAction": "可选的电脑屏幕演示提示，如：展示成品对比画面（无则填空字符串）",
                  "bullets": ["口语提示点1（<=22字）", "口语提示点2（<=22字）"]
                }
              ]
            }
            分段建议 3~5 段（如：🎯 开场钩子 -> 💡 痛点共鸣 -> 🛠️ 核心演示 -> ✨ 总结行动）。
            """
            return (sys, "请将以下内容提炼为结构化提词卡片 JSON：\n\n\(script)", 0.4)

        case .mindMap:
            let sys = """
            你是思维导图提词专家。主讲人录视频时希望只看一眼脑图分支就能脱稿侃侃而谈。
            请把用户的文稿提炼为 3 层精炼思维导图，严格输出 JSON（节点文字务必极简短促，绝不放长句子！）：
            {
              "title": "中心主题（<=10字）",
              "children": [
                {
                  "title": "一级主干（<=10字）",
                  "cue": "可选屏幕操作提示，如 👉 演示一键成片（无则空字符串）",
                  "children": [
                    { "title": "关键词胶囊1（<=12字）" },
                    { "title": "关键词胶囊2（<=12字）" }
                  ]
                }
              ]
            }
            主干数量控制在 3~5 个，每个主干下 2~4 个高信息密度关键词胶囊。只输出合法 JSON。
            """
            return (sys, "请将以下文稿提炼为脱稿演说专用思维导图 JSON：\n\n\(script)", 0.35)

        case let .expandFromTopic(topic, durationSeconds):
            let targetChars = max(120, Int(Double(durationSeconds) * 3.8))
            let sys = """
            你是专为电脑录屏创作者、产品经理与知识博主打造的口播导演。
            用户给你一句话主题，请为他生成一套完整的录屏口播方案（目标时长约 \(durationSeconds) 秒，约 \(targetChars) 字），严格输出 JSON：
            {
              "script": "完整的自然口语化逐字稿（含 **重音词**、 / 换气符、[👉 屏幕演示提示]，分段清晰）",
              "mindMap": {
                "title": "中心主题（<=10字）",
                "children": [
                  {
                    "title": "一级分支（<=10字）",
                    "cue": "👉 屏幕操作提示（可选）",
                    "children": [{ "title": "关键词1" }, { "title": "关键词2" }]
                  }
                ]
              }
            }
            风格要求：开门见山、干货密集、口语自然、配合屏幕操作节奏感极强。只输出合法 JSON。
            """
            return (sys, "录屏口播主题：\(topic)", 0.7)
        }
    }

    // MARK: - Local Offline Smart Fallback (Instant <20ms when no API Key is set yet)

    static func performLocalFallback(script: String, action: TeleprompterAIAction) -> TeleprompterAIOutput {
        switch action {
        case .colloquial:
            let rewritten = localColloquialize(script)
            return TeleprompterAIOutput(
                script: rewritten,
                sections: TeleprompterStructureConverter.parseOutline(from: rewritten),
                mindMap: TeleprompterStructureConverter.parseMindMap(from: rewritten),
                preferredMode: .verbatim,
                usedLocalFallback: true,
                statusSummary: appLocalized("已按本地口语规则优化气口与重音（配大模型 Key 可解锁深度改写）")
            )

        case .condense:
            let condensed = localCondense(script)
            return TeleprompterAIOutput(
                script: condensed,
                sections: TeleprompterStructureConverter.parseOutline(from: condensed),
                mindMap: TeleprompterStructureConverter.parseMindMap(from: condensed),
                preferredMode: .verbatim,
                usedLocalFallback: true,
                statusSummary: appLocalized("已按本地规则精简长句（配大模型 Key 可解锁智能提炼）")
            )

        case .structured:
            // Handle single dense paragraphs cleanly too
            let sections = localBuildStructuredSections(from: script)
            let formattedScript = TeleprompterStructureConverter.renderScript(from: sections)
            let reindexed = TeleprompterStructureConverter.parseOutline(from: formattedScript)
            return TeleprompterAIOutput(
                script: formattedScript,
                sections: reindexed.isEmpty ? sections : reindexed,
                mindMap: TeleprompterStructureConverter.parseMindMap(from: formattedScript),
                preferredMode: .structured,
                usedLocalFallback: true,
                statusSummary: appLocalized("已拆分为结构化提纲卡片（配大模型 Key 可智能重写钩子与金句）")
            )

        case .mindMap:
            let sections = localBuildStructuredSections(from: script)
            let normalizedScript = sections.count > 1 ? TeleprompterStructureConverter.renderScript(from: sections) : script
            let mindMap = TeleprompterStructureConverter.parseMindMap(from: normalizedScript)
            return TeleprompterAIOutput(
                script: script,
                sections: TeleprompterStructureConverter.parseOutline(from: script),
                mindMap: mindMap,
                preferredMode: .mindMap,
                usedLocalFallback: true,
                statusSummary: appLocalized("已生成结构脑图（配大模型 Key 可提炼更精悍关键词）")
            )

        case let .expandFromTopic(topic, durationSeconds):
            let cleanTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = cleanTopic.isEmpty ? "核心工作流演示" : cleanTopic
            let template = """
            【🎯 开场钩子】3秒带你看懂 **\(title)**
            大家好 / 今天只花 \(max(1, durationSeconds / 60)) 分钟，直接带大家实测 **\(title)** 最核心的用法。

            【💡 核心痛点】为什么以前总是做不好？
            很多人平时操作这一步时 / 最容易卡在流程繁琐、来回切换窗口，效率特别低。

            【🛠️ 实操演示】跟着屏幕三步搞定
            [👉 切到主界面演示]
            第一步 / 我们先在面板里选好核心预设，省去手动调参；
            [👉 点击核心功能按钮]
            第二步 / 直接一键触发处理，注意看这里的 **实时反馈效果**；
            第三步 / 检查细节无误后，直接导出高清成片。

            【✨ 总结行动】一句话带走重点
            记住这套流程 / 下次录制就能直接复用，觉得有用记得先收藏起来！
            """
            let sections = TeleprompterStructureConverter.parseOutline(from: template)
            let mindMap = TeleprompterStructureConverter.parseMindMap(from: template, fallbackTitle: title)
            return TeleprompterAIOutput(
                script: template,
                sections: sections,
                mindMap: mindMap,
                preferredMode: .verbatim,
                usedLocalFallback: true,
                statusSummary: appLocalized("已生成录屏口播模板（去「设置 → AI」配 Key 可定制专属深度的AI口播稿）")
            )
        }
    }

    private static func localColloquialize(_ input: String) -> String {
        let replacements: [(String, String)] = [
            ("综上所述，", "一句话总结，"),
            ("综上所述", "总的来说"),
            ("此外，", "另外 / "),
            ("不仅如此，", "更关键的是 / "),
            ("旨在帮助用户", "就是帮大家"),
            ("旨在", "就是为了"),
            ("通过这种方式，", "这样一来 / "),
            ("在这个过程当中，", ""),
            ("在这个过程中，", ""),
            ("我们可以看到，", "大家看屏幕上 / "),
            ("我们可以看到", "大家看屏幕上 / "),
            ("接下来我们将", "接下来咱们直接"),
            ("首先，", "第一步 / "),
            ("其次，", "第二步 / "),
            ("最后，", "最后一步 / "),
            ("因此，", "所以 / "),
            ("然而，", "但问题是 / "),
            ("进行演示", "实际操作一遍")
        ]
        var result = input
        for (formal, casual) in replacements {
            result = result.replacingOccurrences(of: formal, with: casual)
        }
        // Highlight standalone percentages or numbers like 3步 / 10倍 if no ** emphasis exists yet
        if !result.contains("**"),
           let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?(?:%|倍|秒|分钟|步|个))"#) {
            let ns = result as NSString
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: "**$1**"
            )
        }
        return result
    }

    private static func localCondense(_ input: String) -> String {
        let fillerWords = ["其实呢，", "坦白讲，", "众所周知，", "毫无疑问，", "在这个过程当中，", "某种程度上来说，", "非常非常"]
        var out = input
        for w in fillerWords {
            out = out.replacingOccurrences(of: w, with: w == "非常非常" ? "特别" : "")
        }
        return out
    }

    private static func localBuildStructuredSections(from script: String) -> [TeleprompterOutlineSection] {
        let initial = TeleprompterStructureConverter.parseOutline(from: script)
        if initial.count >= 2 { return initial }
        // Split single paragraph into logical hook -> body -> conclusion
        let clean = script.trimmingCharacters(in: .whitespacesAndNewlines)
        let pieces = clean.components(separatedBy: CharacterSet(charactersIn: "。！？!?\n")).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        guard pieces.count >= 3 else { return initial }

        let groups = TeleprompterStructureConverter.splitDenseSentences(pieces)
        let badges = ["🎯 开场钩子", "💡 核心要点", "🛠️ 实操细节", "✨ 总结收束"]
        return groups.enumerated().map { idx, grp in
            let first = grp[0]
            let title = String(first.prefix(16)) + (first.count > 16 ? "…" : "")
            return TeleprompterOutlineSection(
                badge: badges[min(idx, badges.count - 1)],
                title: title,
                bullets: grp
            )
        }
    }

    // MARK: - CLI & HTTP Runners Sharing SREC's Configured AI Provider

    private static func runCodexPrompt(
        executable: String,
        model: String,
        effort: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("srec-teleprompter-codex-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let replyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("srec-teleprompter-reply-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: replyURL) }

        let combined = "\(systemPrompt)\n\n---\n\n\(userPrompt)"
        var args = [
            "exec", "--skip-git-repo-check", "--ignore-user-config", "--ephemeral",
            "--cd", workspace.path, "--sandbox", "read-only",
            "--output-last-message", replyURL.path
        ]
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanModel.isEmpty { args += ["-c", "model=\"\(cleanModel)\""] }
        let cleanEffort = effort.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanEffort.isEmpty { args += ["-c", "model_reasoning_effort=\"\(cleanEffort)\""] }
        args += ["--", combined]

        let result = await Task.detached(priority: .userInitiated) {
            AgentCLICommand.run(executable, args, timeout: 75, mergesStandardError: true)
        }.value

        if let reply = try? String(contentsOf: replyURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !reply.isEmpty {
            return reply
        }
        if result.status == 0, !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return result.output
        }
        throw TeleprompterAIServiceError.httpError(status: Int(result.status), message: String(result.output.suffix(240)))
    }

    private static func runClaudePrompt(
        executable: String,
        modelSlug: String,
        effort: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        var args = [
            "-p", "--output-format", "json",
            "--no-session-persistence",
            "--tools", "",
            "--append-system-prompt", systemPrompt,
            "--model", modelSlug
        ]
        let cleanEffort = effort.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanEffort.isEmpty { args += ["--effort", cleanEffort] }
        args += ["--", userPrompt]

        let result = await Task.detached(priority: .userInitiated) {
            AgentCLICommand.run(executable, args, timeout: 75, mergesStandardError: false)
        }.value

        guard result.status == 0 else {
            throw TeleprompterAIServiceError.httpError(status: Int(result.status), message: String(result.output.suffix(240)))
        }
        if let data = result.output.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = json["result"] as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        let raw = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw TeleprompterAIServiceError.emptyResponse }
        return raw
    }

    @MainActor
    private static func runAntigravityPrompt(
        executable: String,
        model: String,
        effort: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("srec-teleprompter-agy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        var args = ["--input-format", "stream-json", "--output-format", "stream-json", "--dangerously-skip-permissions"]
        if !model.isEmpty { args += ["--model", model] }
        if !effort.isEmpty { args += ["--effort", effort] }

        let session = try AntigravitySession(
            key: "teleprompter-\(UUID().uuidString)",
            executable: executable,
            arguments: args,
            workspace: workspace
        )
        defer { session.cancel() }

        let combined = "\(systemPrompt)\n\nDo NOT call any tools; reply with the requested text/JSON directly.\n\n\(userPrompt)"
        return try await withCheckedThrowingContinuation { continuation in
            var collected: [String: String] = [:]
            var orderedKeys: [String] = []
            var resumed = false
            do {
                try session.send(combined, update: { update in
                    for item in update.texts where !item.value.isEmpty {
                        if collected[item.key] == nil { orderedKeys.append(item.key) }
                        collected[item.key] = item.value
                    }
                }, completion: { error, detail in
                    guard !resumed else { return }
                    resumed = true
                    let joined = orderedKeys.compactMap { collected[$0] }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !joined.isEmpty {
                        continuation.resume(returning: joined)
                    } else {
                        continuation.resume(throwing: TeleprompterAIServiceError.httpError(status: -1, message: error ?? detail))
                    }
                })
            } catch {
                if !resumed {
                    resumed = true
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func runKimiPrompt(
        executable: String,
        model: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        let combined = "\(systemPrompt)\n\n\(userPrompt)"
        var args = ["-p", combined, "--output-format", "stream-json"]
        if !model.isEmpty { args += ["-m", model] }

        let result = await Task.detached(priority: .userInitiated) {
            AgentCLICommand.run(executable, args, timeout: 75, mergesStandardError: false)
        }.value

        guard result.status == 0 else {
            throw TeleprompterAIServiceError.httpError(status: Int(result.status), message: String(result.output.suffix(240)))
        }
        var lastAssistant = ""
        for line in result.output.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if obj["role"] as? String == "assistant" {
                if let str = obj["content"] as? String, !str.isEmpty {
                    lastAssistant = str
                } else if let parts = obj["content"] as? [[String: Any]] {
                    let joined = parts.compactMap { $0["text"] as? String }.joined()
                    if !joined.isEmpty { lastAssistant = joined }
                }
            } else if let res = obj["result"] as? String, !res.isEmpty {
                lastAssistant = res
            }
        }
        let finalOut = lastAssistant.isEmpty ? result.output.trimmingCharacters(in: .whitespacesAndNewlines) : lastAssistant
        guard !finalOut.isEmpty else { throw TeleprompterAIServiceError.emptyResponse }
        return finalOut
    }

    private static func tryLocalOllamaIfRunning(systemPrompt: String, userPrompt: String) async -> String? {
        guard let url = URL(string: "http://127.0.0.1:11434/api/chat") else { return nil }
        let model = ProcessInfo.processInfo.environment["SREC_SEMANTIC_MODEL"]
            ?? UserDefaults.standard.string(forKey: "srec.semantic.model")
            ?? "qwen3.5:9b"
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "stream": false
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = (obj["message"] as? [String: Any])?["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return content
    }

    private static func chatCompletion(
        url: URL,
        apiKey: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double,
        timeoutSeconds: TimeInterval
    ) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "temperature": temperature
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        if status >= 400 || status == 0 {
            let errMsg = (json["error"] as? [String: Any])?["message"] as? String
                ?? (json["message"] as? String)
                ?? String(data: data.prefix(240), encoding: .utf8)
                ?? "HTTP \(status)"
            throw TeleprompterAIServiceError.httpError(status: status, message: errMsg)
        }

        if let choices = json["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any],
           let content = msg["content"] as? String,
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }
        throw TeleprompterAIServiceError.emptyResponse
    }

    static func stripReasoningAndFences(_ raw: String) -> String {
        var text = raw
        // Strip `<think>...</think>` blocks emitted by reasoning models (DeepSeek-R1, QwQ, etc.)
        if let thinkRegex = try? NSRegularExpression(pattern: #"<think>[\s\S]*?</think>"#, options: [.caseInsensitive]) {
            let ns = text as NSString
            text = thinkRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if text.hasSuffix("```") {
                text = String(text.dropLast(3))
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractJSONObjectData(from text: String) -> Data? {
        if let direct = text.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: direct)) != nil {
            return direct
        }
        guard let openBrace = text.firstIndex(of: "{"),
              let closeBrace = text.lastIndex(of: "}"),
              openBrace < closeBrace else {
            return nil
        }
        let slice = String(text[openBrace...closeBrace])
        return slice.data(using: .utf8)
    }

    static func parseStructuredJSONOrMarkdown(_ cleaned: String) -> [TeleprompterOutlineSection] {
        if let data = extractJSONObjectData(from: cleaned),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let rawSections = root["sections"] as? [[String: Any]],
           !rawSections.isEmpty {
            return rawSections.enumerated().map { idx, dict in
                let badge = (dict["badge"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "📌 要点 \(idx + 1)"
                let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? badge
                let actionRaw = (dict["screenAction"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let bullets = (dict["bullets"] as? [String])?.map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty } ?? [title]
                return TeleprompterOutlineSection(
                    badge: badge,
                    title: title,
                    bullets: bullets.isEmpty ? [title] : bullets,
                    screenAction: (actionRaw?.isEmpty == false) ? actionRaw : nil
                )
            }
        }
        return TeleprompterStructureConverter.parseOutline(from: cleaned)
    }

    static func parseMindMapJSONOrFallback(_ cleaned: String, originalScript: String) -> TeleprompterMindMapNode {
        if let data = extractJSONObjectData(from: cleaned),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let node = decodeMindMapDict(dict) {
            return node
        }
        return TeleprompterStructureConverter.parseMindMap(from: cleaned.isEmpty ? originalScript : cleaned)
    }

    private static func parseFullBundleJSON(_ cleaned: String) -> (script: String, sections: [TeleprompterOutlineSection], mindMap: TeleprompterMindMapNode)? {
        guard let data = extractJSONObjectData(from: cleaned),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let script = dict["script"] as? String,
              !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let sections = TeleprompterStructureConverter.parseOutline(from: script)
        let mindMap: TeleprompterMindMapNode
        if let mmDict = dict["mindMap"] as? [String: Any], let parsedMM = decodeMindMapDict(mmDict) {
            mindMap = parsedMM
        } else {
            mindMap = TeleprompterStructureConverter.parseMindMap(from: script)
        }
        return (script, sections, mindMap)
    }

    private static func decodeMindMapDict(_ dict: [String: Any]) -> TeleprompterMindMapNode? {
        guard let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }
        let cueRaw = (dict["cue"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let childDicts = dict["children"] as? [[String: Any]] ?? []
        let children = childDicts.compactMap { decodeMindMapDict($0) }
        return TeleprompterMindMapNode(
            title: title,
            cue: (cueRaw?.isEmpty == false) ? cueRaw : nil,
            children: children
        )
    }
}
