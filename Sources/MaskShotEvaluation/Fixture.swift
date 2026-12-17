import CoreGraphics
import Foundation
import MaskShotCore

/// テスト画像 1 枚の正解。画像と同じ名前の JSON に保存する
public struct Fixture: Codable, Sendable {
    public struct Item: Codable, Sendable {
        public var text: String
        /// nil は「隠しても隠さなくてもよい」（部署名・製品名など、人によって判断が分かれるもの）
        public var category: CandidateCategory?
        /// 文字が実際に描かれている範囲（ピクセル・左上原点）
        public var x: Double, y: Double, width: Double, height: Double
        public var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }

    public var title: String
    /// 隠すべき文字列と、どちらでもよい文字列。書かれていない文字はすべて「隠さないもの」
    public var items: [Item]

    public static func loadAll(from directory: URL) throws -> [(name: String, image: URL, fixture: Fixture)] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                (url.deletingPathExtension().lastPathComponent, url.deletingPathExtension().appendingPathExtension("png"),
                 try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)))
            }
    }
}

/// 1 枚分の採点結果
public struct Score: Sendable {
    public struct Miss: Sendable {
        public var text: String
        public var category: CandidateCategory
        /// 候補はあるが、端がはみ出している
        public var isPartial: Bool
    }
    public var total: [CandidateCategory: Int] = [:]
    public var found: [CandidateCategory: Int] = [:]
    public var misses: [Miss] = []
    /// 隠さなくてよい所に出た候補
    public var extras: [String] = []

    public init() {}

    public mutating func add(_ other: Score) {
        total.merge(other.total, uniquingKeysWith: +)
        found.merge(other.found, uniquingKeysWith: +)
        misses += other.misses
        extras += other.extras
    }

    public func rate(_ categories: Set<CandidateCategory>) -> (found: Int, total: Int) {
        (categories.reduce(0) { $0 + (found[$1] ?? 0) }, categories.reduce(0) { $0 + (total[$1] ?? 0) })
    }

    /// カテゴリの当たり外れは問わず、正解の文字が候補の矩形で端まで覆われているかで判定する
    public static func evaluate(_ fixture: Fixture, masks: [MaskCandidate]) -> Score {
        var score = Score()
        for item in fixture.items {
            guard let category = item.category else { continue }
            score.total[category, default: 0] += 1
            let covering = masks.map(\.rect).filter {
                $0.minY <= item.rect.midY - item.height * 0.25 && $0.maxY >= item.rect.midY + item.height * 0.25
            }
            // 左端から右へ、覆われている所をつないでいく
            let tolerance = 1.5 // 文字のにじみの分
            var reached = item.rect.minX
            for r in covering.sorted(by: { $0.minX < $1.minX }) where r.minX <= reached + tolerance { reached = max(reached, r.maxX) }
            if reached >= item.rect.maxX - tolerance {
                score.found[category, default: 0] += 1
            } else {
                let touched = covering.contains { $0.maxX > item.rect.minX && $0.minX < item.rect.maxX }
                score.misses.append(Miss(text: item.text, category: category, isPartial: touched))
            }
        }
        for mask in masks where !fixture.items.contains(where: { item in
            let common = item.rect.intersection(mask.rect)
            return !common.isNull && common.width > min(item.width, mask.rect.width) * 0.5
        }) { score.extras.append(mask.text) }
        return score
    }
}
