import Foundation

/// 「常に隠す」「隠さない」の辞書。JSON で保存・書き出し・読み込みする。
public struct MaskDictionary: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var text: String
        /// 別の表記（ローマ字など）
        public var aliases: [String]
        public var isRegex: Bool
        public var category: CandidateCategory

        public init(id: UUID = UUID(), text: String, aliases: [String] = [], isRegex: Bool = false,
                    category: CandidateCategory = .custom) {
            self.id = id
            self.text = text
            self.aliases = aliases
            self.isRegex = isRegex
            self.category = category
        }

        // 手で書いた JSON も読めるよう、text 以外は省略できる
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            text = try c.decode(String.self, forKey: .text)
            aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
            isRegex = try c.decodeIfPresent(Bool.self, forKey: .isRegex) ?? false
            category = try c.decodeIfPresent(CandidateCategory.self, forKey: .category) ?? .custom
        }

        /// 正規表現として正しいか（文字列の登録なら常に true）
        public var isValid: Bool { !isRegex || (try? NSRegularExpression(pattern: text)) != nil }

        var terms: [String] { [text] + aliases }

        func ranges(in line: String) -> [Range<Int>] {
            if isRegex {
                guard !text.isEmpty,
                      let re = try? NSRegularExpression(pattern: text, options: .caseInsensitive) else { return [] }
                return re.matches(in: line, range: NSRange(line.startIndex..., in: line))
                    .compactMap { line.characterRange(from: $0.range) }.filter { !$0.isEmpty }
            }
            return terms.flatMap { TextMatcher.occurrences(of: $0, in: line) }
        }

        /// 文字列の全体がこの登録と一致するか
        func matchesWhole(_ s: String) -> Bool {
            if isRegex { return ranges(in: s).contains(0..<s.count) }
            let n = TextMatcher.normalized(s)
            return !n.isEmpty && terms.contains { TextMatcher.normalized($0) == n }
        }
    }

    public var alwaysMask: [Entry]
    public var neverMask: [Entry]

    public init(alwaysMask: [Entry] = [], neverMask: [Entry] = []) {
        self.alwaysMask = alwaysMask
        self.neverMask = neverMask
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alwaysMask = try c.decodeIfPresent([Entry].self, forKey: .alwaysMask) ?? []
        neverMask = try c.decodeIfPresent([Entry].self, forKey: .neverMask) ?? []
    }

    public func detect(in lines: [OCRLine], enabled: Set<CandidateCategory> = Set(CandidateCategory.allCases)) -> [Finding] {
        lines.flatMap { line -> [Finding] in
            let chars = Array(line.text)
            return Finding.removeContained(alwaysMask.filter { enabled.contains($0.category) }.flatMap { entry in
                entry.ranges(in: line.text).map {
                    Finding(lineID: line.id, range: $0, text: String(chars[$0]), category: entry.category, source: .dictionary)
                }
            })
        }
    }

    /// 「隠さない」に登録された文字列か（全体が一致したときだけ）
    public func isNeverMasked(_ text: String) -> Bool { neverMask.contains { $0.matchesWhole(text) } }

    /// 社名は「株式会社」の有無が違っても同じものとして扱う
    public func isNeverMasked(_ text: String, category: CandidateCategory) -> Bool {
        if isNeverMasked(text) { return true }
        guard category == .organization else { return false }
        let core = TextMatcher.normalized(OrganizationNames.core(of: text))
        return !core.isEmpty && neverMask.contains { entry in
            !entry.isRegex && entry.terms.contains { TextMatcher.normalized(OrganizationNames.core(of: $0)) == core }
        }
    }

    /// LLM に渡す参考情報
    public var hints: [String] {
        Array(alwaysMask.filter { !$0.isRegex }.flatMap(\.terms).filter { !$0.isEmpty }.prefix(50))
    }

    /// 「常に隠す」に登録する。「隠さない」に同じものがあれば外す
    public mutating func addAlways(_ text: String, category: CandidateCategory = .custom) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        neverMask.removeAll { !$0.isRegex && $0.matchesWhole(t) }
        if !alwaysMask.contains(where: { $0.matchesWhole(t) }) { alwaysMask.append(Entry(text: t, category: category)) }
    }

    /// 「隠さない」に登録する。「常に隠す」に同じものがあれば外す
    public mutating func addNever(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        alwaysMask.removeAll { !$0.isRegex && $0.matchesWhole(t) }
        if !neverMask.contains(where: { $0.matchesWhole(t) }) { neverMask.append(Entry(text: t)) }
    }

    /// 読み込んだ辞書を足す（同じ文字列の登録は増やさない）
    public mutating func merge(_ other: MaskDictionary) {
        func merged(_ a: [Entry], _ b: [Entry]) -> [Entry] {
            var result = a
            for var e in b where !result.contains(where: { $0.text == e.text && $0.isRegex == e.isRegex }) {
                if result.contains(where: { $0.id == e.id }) { e.id = UUID() }
                result.append(e)
            }
            return result
        }
        alwaysMask = merged(alwaysMask, other.alwaysMask)
        neverMask = merged(neverMask, other.neverMask)
    }

    /// 自分の辞書と、社内で共有する辞書を合わせる（共有の辞書はこのアプリからは書き換えない）。
    ///
    /// 自分で「隠さない」にしたものは、共有の「常に隠す」より優先する。逆に自分で「常に隠す」にしたものは、
    /// 共有の「隠さない」より優先する。
    public static func combined(personal: MaskDictionary, shared: MaskDictionary?) -> MaskDictionary {
        guard let shared else { return personal }
        var result = personal
        for entry in shared.alwaysMask where entry.isValid && !entry.text.isEmpty {
            let overridden = !entry.isRegex && personal.neverMask.contains { $0.matchesWhole(entry.text) }
            let duplicate = result.alwaysMask.contains { $0.text == entry.text && $0.isRegex == entry.isRegex }
            if !overridden && !duplicate { result.alwaysMask.append(entry) }
        }
        for entry in shared.neverMask where entry.isValid && !entry.text.isEmpty {
            let overridden = !entry.isRegex && personal.alwaysMask.contains { $0.matchesWhole(entry.text) }
            let duplicate = result.neverMask.contains { $0.text == entry.text && $0.isRegex == entry.isRegex }
            if !overridden && !duplicate { result.neverMask.append(entry) }
        }
        return result
    }

    // MARK: - ファイル

    public static func load(from url: URL) throws -> MaskDictionary {
        try JSONDecoder().decode(MaskDictionary.self, from: Data(contentsOf: url))
    }

    /// 取引先名などを含むので、本人だけが読める権限で保存する
    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
