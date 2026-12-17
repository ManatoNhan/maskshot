import Foundation

/// 検出の流れ。アプリと評価スクリプトで同じ処理を使う。
public enum AutoMask {
    /// LLM を使わずに見つかるもの（正規表現・見出し・辞書・法人格）
    public static func detect(in lines: [OCRLine], enabled: Set<CandidateCategory> = Set(CandidateCategory.allCases),
                              dictionary: MaskDictionary) -> [Finding] {
        let regex = RegexDetector.detect(in: lines, enabled: enabled)
            .filter { !dictionary.isNeverMasked($0.text, category: $0.category) }
        let short = OrganizationNames.shortMentions(of: regex, in: lines)
            .filter { !dictionary.isNeverMasked($0.text, category: $0.category) }
        return Finding.removeContained(dictionary.detect(in: lines, enabled: enabled) + regex + short)
    }

    /// LLM が返した 1 件を、まだ候補になっていない場所の検出結果にする
    public static func findings(from item: LLMItem, in lines: [OCRLine], known: [Finding], dictionary: MaskDictionary) -> [Finding] {
        let found = LLMProtocol.locate(item, in: lines, known: known, dictionary: dictionary)
        return found + OrganizationNames.shortMentions(of: found, in: lines).filter { f in
            !dictionary.isNeverMasked(f.text, category: f.category) && !known.contains { f.isContained(in: $0) }
        }
    }
}
