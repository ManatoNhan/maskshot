import AppKit
import Combine
import MaskShotCore
import SwiftUI

/// 右側の候補一覧の表示内容
final class CandidatePanelModel: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let text: String
        let isAdopted: Bool
        let isLow: Bool
        let source: CandidateSource
    }

    struct Group: Identifiable, Equatable {
        var id: CandidateCategory { category }
        let category: CandidateCategory
        let items: [Item]
    }

    enum AnalysisStatus: Equatable {
        case running
        case done(lines: Int)
        case failed
        /// 自動マスクが設定で OFF（文字の位置だけ調べる）
        case disabled
    }

    enum LLMStatus: Equatable {
        /// 設定で OFF
        case off
        case running
        case done(found: Int)
        /// partial：途中まで届いた候補があるか
        case failed(reason: String, partial: Bool)
    }

    @Published var llmStatus: LLMStatus = .off
    @Published var captureNote: String?
    /// この Mac 以外に送る設定になっている
    @Published var isRemoteLLM = false
    @Published var groups: [Group] = []
    @Published var selectedID: UUID?
    @Published var ocrStatus: AnalysisStatus = .running
    @Published var summary = CandidateSummary(adopted: 0, excluded: 0, unreviewedLow: 0)

    var onToggle: ((UUID) -> Void)?
    var onSetCategory: ((CandidateCategory, Bool) -> Void)?
    var onSelect: ((UUID) -> Void)?
    var onRetryLLM: (() -> Void)?
    var onRegister: ((String, CandidateCategory, _ always: Bool) -> Void)?

    func update(from state: EditorState, selectedID: UUID?) {
        var byCategory: [CandidateCategory: [Item]] = [:]
        for layer in state.layers {
            guard let c = layer.candidate else { continue }
            byCategory[c.category, default: []].append(
                Item(id: layer.id, text: c.text, isAdopted: c.isAdopted, isLow: c.confidence == .low, source: c.source))
        }
        let newGroups = CandidateCategory.allCases.compactMap { cat in
            byCategory[cat].map { Group(category: cat, items: $0) }
        }
        if newGroups != groups { groups = newGroups }
        if self.selectedID != selectedID { self.selectedID = selectedID }
        let s = state.candidateSummary
        if summary != s { summary = s }
    }
}

struct CandidatePanelView: View {
    @ObservedObject var model: CandidatePanelModel
    @ObservedObject var settings: AppSettings = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("マスク候補").font(.headline)
                statusLine
                llmStatusLine
                if let note = model.captureNote {
                    Text("⚠️ " + note)
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.isRemoteLLM {
                    Text("⚠️ この Mac 以外の LLM に、画面の文字を送る設定です")
                        .font(.caption.bold()).foregroundStyle(.red)
                }
                Text("採用 \(model.summary.adopted)・除外 \(model.summary.excluded)"
                     + (model.summary.unreviewedLow > 0 ? "・未確認の low \(model.summary.unreviewedLow)" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("塗りに種類を書く（人名A・社名B など）", isOn: $settings.labelsMasks)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("同じ文字列には同じ記号を付けます。隠したあとでも、同じ人・別の会社などを読み分けられます。元の文字は書きません")
            }
            .padding(10)

            Divider()

            if model.groups.isEmpty {
                VStack {
                    Spacer()
                    Text(emptyMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(model.groups) { group in
                            Section {
                                ForEach(group.items) { item in
                                    row(item, category: group.category).id(item.id)
                                }
                            } header: {
                                header(group)
                            }
                        }
                    }
                    // .sidebar だと見出しにカーソルを当てたとき開閉の矢印が出て、ボタンがずれる
                    .listStyle(.inset)
                    .onChange(of: model.selectedID) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id) } }
                    }
                }
            }

            Divider()
            Text("候補をクリックで採用／除外、右クリックで辞書に登録。マスクツールで文字をなぞると文字単位のマスク（Shift で自由な矩形）")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(8)
        }
        .frame(minWidth: 240, idealWidth: 290, maxWidth: 340)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch model.ocrStatus {
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("文字を解析中…").font(.caption)
            }
        case .done(let lines):
            Text("文字の解析：完了（\(lines) 行）").font(.caption).foregroundStyle(.secondary)
        case .disabled:
            Text("自動マスク：OFF").font(.caption).foregroundStyle(.secondary)
        case .failed:
            Text("⚠️ 文字を解析できませんでした。手でマスクしてください。")
                .font(.caption).foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var llmStatusLine: some View {
        switch model.llmStatus {
        case .off:
            if model.ocrStatus != .disabled {
                Text("LLM 判定：OFF（人名・社名・住所は辞書だけで探します）").font(.caption).foregroundStyle(.secondary)
            }
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("LLM が人名・社名・住所を判定中…").font(.caption)
            }
        case .done(let found):
            Text("LLM 判定：完了（\(found) 件追加）").font(.caption).foregroundStyle(.secondary)
        case .failed(let reason, let partial):
            VStack(alignment: .leading, spacing: 4) {
                Text(partial ? "⚠️ LLM 判定は途中で止まりました" : "⚠️ LLM 判定は実施されていません").font(.callout.bold())
                Text("\(reason)。人名・社名・住所は手で確認してください。").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Button("もう一度判定") { model.onRetryLLM?() }.controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.orange.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private var emptyMessage: String {
        if model.llmStatus == .running, model.ocrStatus != .running { return "LLM の判定を待っています。" }
        switch model.ocrStatus {
        case .disabled: return "自動マスクは設定で OFF になっています。"
        case .running: return "解析が終わると、ここに候補が出ます。"
        case .done: return "候補は見つかりませんでした。\n必要な箇所は手でマスクしてください。"
        case .failed: return "候補はありません。"
        }
    }

    private func header(_ group: CandidatePanelModel.Group) -> some View {
        HStack {
            Text("\(group.category.displayName)（\(group.items.count)）")
            Spacer()
            Button("採用") { model.onSetCategory?(group.category, true) }
                .buttonStyle(.borderless).font(.caption)
            Button("除外") { model.onSetCategory?(group.category, false) }
                .buttonStyle(.borderless).font(.caption)
        }
        .padding(.trailing, 6)
    }

    private func row(_ item: CandidatePanelModel.Item, category: CandidateCategory) -> some View {
        HStack(spacing: 6) {
            Toggle("", isOn: Binding(get: { item.isAdopted }, set: { _ in model.onToggle?(item.id) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
            Text(item.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(item.isAdopted ? .primary : .secondary)
                .strikethrough(!item.isAdopted)
            Spacer(minLength: 0)
            if item.isLow {
                Text("low")
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .background(Color.orange.opacity(0.25), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.onSelect?(item.id) }
        .contextMenu {
            Button("「\(item.text)」を常に隠す") { model.onRegister?(item.text, category, true) }
            Button("「\(item.text)」を今後は隠さない") { model.onRegister?(item.text, category, false) }
        }
        .listRowBackground(model.selectedID == item.id ? Color.accentColor.opacity(0.2) : Color.clear)
    }
}
