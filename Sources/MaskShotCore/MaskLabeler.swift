import CoreGraphics
import Foundation

extension CandidateCategory {
    /// 塗りつぶしに書く短い名前
    public var shortName: String {
        switch self {
        case .password: return "パスワード"
        case .email: return "メール"
        case .phone: return "電話"
        case .postalCode: return "郵便番号"
        case .urlOrIP: return "URL"
        case .apiKey: return "キー"
        case .creditCard: return "カード"
        case .person: return "人名"
        case .organization: return "社名"
        case .address: return "住所"
        case .custom: return "非公開"
        }
    }
}

/// 採用中の候補に「人名A」「社名B」のような名前を付ける。
///
/// 同じ文字列には同じ記号を付けるので、隠したあとでも「同じ人」「別の会社」と読み分けられる。
/// 記号は画像の上から順に A, B, C… と振る。元の文字列は名前に含めない。
public enum MaskLabeler {
    public static func labels(for layers: [EditorLayer]) -> [UUID: String] {
        let adopted = layers.compactMap { layer -> (UUID, MaskCandidate)? in
            guard let c = layer.candidate, c.isAdopted else { return nil }
            return (layer.id, c)
        }.sorted { a, b in
            // 同じ行（高さの半分以内のずれ）なら左から
            let ay = a.1.rect.midY, by = b.1.rect.midY
            if abs(ay - by) > min(a.1.rect.height, b.1.rect.height) / 2 { return ay < by }
            return a.1.rect.minX < b.1.rect.minX
        }
        var symbols: [CandidateCategory: [String: Int]] = [:]
        var result: [UUID: String] = [:]
        for (id, c) in adopted {
            let key = identity(of: c)
            var known = symbols[c.category, default: [:]]
            let index = known[key] ?? known.count
            known[key] = index
            symbols[c.category] = known
            result[id] = c.category.shortName + letters(index)
        }
        return result
    }

    /// 同じものとみなすための文字列。社名は「株式会社」などの有無を無視する
    static func identity(of c: MaskCandidate) -> String {
        let text = c.category == .organization ? OrganizationNames.core(of: c.text) : c.text
        let normalized = TextMatcher.normalized(text)
        return normalized.isEmpty ? TextMatcher.normalized(c.text) : normalized
    }

    /// 0 → A、25 → Z、26 → AA
    static func letters(_ index: Int) -> String {
        var n = index
        var s = ""
        repeat {
            s = String(UnicodeScalar(UInt8(65 + n % 26))) + s
            n = n / 26 - 1
        } while n >= 0
        return s
    }
}
