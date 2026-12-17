import os

/// ログ。OCR の文字列・LLM の入出力・画像のパスは書かない（仕様のセキュリティ要件）。
enum Log {
    static let app = Logger(subsystem: "local.maskshot", category: "app")
}
