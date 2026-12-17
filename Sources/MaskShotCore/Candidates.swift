import CoreGraphics
import Foundation

/// 自動マスクの検出カテゴリ
public enum CandidateCategory: String, CaseIterable, Codable, Sendable {
    case password
    case email
    case phone
    case postalCode
    case urlOrIP
    case apiKey
    case creditCard
    case person
    case organization
    case address
    case custom

    public var displayName: String {
        switch self {
        case .password: return "パスワード・認証コード"
        case .email: return "メールアドレス"
        case .phone: return "電話番号"
        case .postalCode: return "郵便番号"
        case .urlOrIP: return "URL・IPアドレス"
        case .apiKey: return "APIキー・トークン"
        case .creditCard: return "カード番号"
        case .person: return "人名"
        case .organization: return "社名・組織名"
        case .address: return "住所"
        case .custom: return "ユーザー定義"
        }
    }
}

public enum CandidateConfidence: String, Codable, Sendable {
    case high
    case low
}

public enum CandidateSource: String, Codable, Sendable {
    case regex
    case dictionary
    case llm
}

/// マスク候補。確定するまでは半透明で表示し、確定時に採用中のものだけを不透明で焼き込む。
public struct MaskCandidate: Equatable, Sendable {
    public var rect: CGRect
    public var category: CandidateCategory
    public var confidence: CandidateConfidence
    public var source: CandidateSource
    /// 検出した文字列（画面の一覧表示と辞書登録に使う。ログには出さない）
    public var text: String
    public var isAdopted: Bool
    /// 人が一度でも操作したか（未確認の low 候補を数えるのに使う）
    public var isReviewed: Bool
    /// 焼き込むときの色
    public var color: RGBAColor

    public init(rect: CGRect, category: CandidateCategory, confidence: CandidateConfidence = .high,
                source: CandidateSource, text: String, isAdopted: Bool = true, isReviewed: Bool = false,
                color: RGBAColor = .black) {
        self.rect = rect
        self.category = category
        self.confidence = confidence
        self.source = source
        self.text = text
        self.isAdopted = isAdopted
        self.isReviewed = isReviewed
        self.color = color
    }
}

/// 確定前に見せる件数のまとめ
public struct CandidateSummary: Equatable, Sendable {
    public var adopted: Int
    public var excluded: Int
    public var unreviewedLow: Int

    public var total: Int { adopted + excluded }

    public init(adopted: Int, excluded: Int, unreviewedLow: Int) {
        self.adopted = adopted
        self.excluded = excluded
        self.unreviewedLow = unreviewedLow
    }
}
