import Foundation
import MaskShotCore
import MaskShotEvaluation

// 使い方は scripts/evaluate.sh を参照
setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
let directory = URL(fileURLWithPath: option("--fixtures") ?? "Tests/Fixtures", isDirectory: true)
if args.first == "generate" {
    try FixtureScreens.generate(into: directory)
    print("\(directory.path) に作り直しました")
    exit(0)
}
if args.first == "ocr" { // 開発用：OCR の行を表示する（ダミー画像の確認用）
    let scale = Double(option("--scale") ?? "2") ?? 2
    for path in args.dropFirst() {
        guard let image = ImageExporter.loadImage(at: URL(fileURLWithPath: path)) else { continue }
        for line in try TextRecognizer.recognize(image, pixelsPerPoint: scale) {
            print(String(format: "%5.0f %5.0f  ", line.box.minX, line.box.minY) + line.text)
        }
    }
    exit(0)
}
if args.first == "dataset" {
    args.removeFirst()
    try await DatasetRun.run(option: option, flag: { args.contains($0) })
    exit(0)
}
var models: [String] = []
while let m = option("--model") { models.append(m) }
let count = max(1, Int(option("--repeat") ?? "1") ?? 1)
let endpoint = option("--endpoint") ?? LLMConfig.defaultEndpoint
/// 画面の倍率（等倍の画面なら 1）
let scale = Double(option("--scale") ?? "2") ?? 2
let noLLM = args.contains("--no-llm")

let byLLM: Set<CandidateCategory> = [.person, .organization, .address]
let byRule = Set(CandidateCategory.allCases).subtracting(byLLM).subtracting([.custom])
func percent(_ r: (found: Int, total: Int)) -> String {
    r.total == 0 ? "-" : "\(r.found)/\(r.total) (\(Int((Double(r.found) / Double(r.total) * 100).rounded(.down)))%)"
}
func seconds(_ s: Double?) -> String { s.map { String(format: "%.1f秒", $0) } ?? "-" }

let fixtures = try Fixture.loadAll(from: directory)
for model in noLLM ? [nil] : (models.isEmpty ? [LLMConfig.defaultModel] : models).map(Optional.some) {
    let config = model.map { LLMConfig(endpoint: endpoint, model: $0, timeout: 120) }
    print("\n=== \(model ?? "LLM なし（規則と OCR だけ）") ===")
    for round in 1...count {
        if count > 1 { print("-- \(round) 回目") }
        var total = Score()
        var times: [Double] = []
        for (name, image, fixture) in fixtures {
            if let config { await LLMClient.shared.warmUp(config) }
            let e = try await Evaluator.evaluate(name, image: image, fixture: fixture, llm: config, pixelsPerPoint: scale)
            total.add(e.score)
            if let s = e.llmSeconds { times.append(s) }
            print("\(e.name)（\(e.title)・\(e.lines) 行） 規則 \(percent(e.score.rate(byRule)))  人名・社名・住所 \(percent(e.score.rate(byLLM)))"
                + "  余分 \(e.score.extras.count)  OCR \(seconds(e.ocrSeconds))  LLM 最初 \(seconds(e.firstSeconds))・全部 \(seconds(e.llmSeconds))"
                + (e.error.map { "  ⚠️ \($0)" } ?? ""))
            for m in e.score.misses { print("    漏れ [\(m.category.displayName)] \(m.text)\(m.isPartial ? "（一部だけ隠れた）" : "")") }
            if !e.score.extras.isEmpty { print("    余分 \(e.score.extras.joined(separator: "、"))") }
        }
        print("合計  規則 \(percent(total.rate(byRule)))  人名・社名・住所 \(percent(total.rate(byLLM)))  余分 \(total.extras.count)"
            + (times.isEmpty ? "" : "  LLM 平均 \(seconds(times.reduce(0, +) / Double(times.count)))・最長 \(seconds(times.max()))"))
        print("  内訳 " + CandidateCategory.allCases.filter { total.total[$0] != nil }
            .map { "\($0.displayName) \(total.found[$0] ?? 0)/\(total.total[$0]!)" }.joined(separator: "、"))
    }
}
