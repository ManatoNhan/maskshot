import Foundation

/// 検出した部分文字列（正規表現・辞書・LLM で共通）
public struct Finding: Equatable, Sendable {
    public var lineID: Int
    /// Character の位置の範囲
    public var range: Range<Int>
    public var text: String
    public var category: CandidateCategory
    public var source: CandidateSource
    public var confidence: CandidateConfidence

    public init(lineID: Int, range: Range<Int>, text: String, category: CandidateCategory,
                source: CandidateSource = .regex, confidence: CandidateConfidence = .high) {
        self.lineID = lineID
        self.range = range
        self.text = text
        self.category = category
        self.source = source
        self.confidence = confidence
    }

    public func isContained(in other: Finding) -> Bool {
        lineID == other.lineID && other.range.lowerBound <= range.lowerBound && other.range.upperBound >= range.upperBound
    }

    /// 同じ行で、ほかの検出に完全に含まれるものは捨てる（長いほうを残す。同じ長さなら先にあるほう）
    public static func removeContained(_ findings: [Finding]) -> [Finding] {
        let sorted = findings.enumerated().sorted {
            ($0.element.range.count, -$0.offset) > ($1.element.range.count, -$1.offset)
        }.map(\.element)
        var kept: [Finding] = []
        for f in sorted where !kept.contains(where: { f.isContained(in: $0) }) { kept.append(f) }
        return kept.sorted { ($0.lineID, $0.range.lowerBound) < ($1.lineID, $1.range.lowerBound) }
    }
}
