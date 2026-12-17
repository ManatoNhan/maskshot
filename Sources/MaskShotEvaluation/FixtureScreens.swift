import AppKit

/// ダミーの画面。人名・社名・住所・番号はすべて架空のもの
public enum FixtureScreens {
    public static func generate(into directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try businessCard(directory)
        try invoice(directory)
        try customers(directory)
        try mail(directory)
        try terminal(directory)
        try chat(directory)
    }

    private static func businessCard(_ dir: URL) throws {
        let r = FixtureRenderer(width: 700, height: 420, scale: 2)
        r.text("{organization|株式会社ミナモト精工}", 60, 50, size: 22, font: "HiraMinProN-W6")
        r.text("{?|営業本部 第二営業部}　課長", 60, 110, size: 14, font: "HiraMinProN-W3")
        r.text("{person|西園寺 直樹}", 60, 140, size: 32, font: "HiraMinProN-W6")
        r.text("{person|Naoki Saionji}", 60, 190, size: 14)
        r.text("{postalCode|〒530-0001} {address|大阪府大阪市北区梅田9-8-7 ミナモトビル12階}", 60, 250)
        r.text("TEL {phone|06-5550-0142}　FAX {phone|06-5550-0143}", 60, 276)
        r.text("携帯 {phone|０９０－５５５０－０１４４}", 60, 302)
        r.text("E-mail {email|n.saionji@minamoto-seiko.example.com}", 60, 328)
        r.text("{urlOrIP|https://www.minamoto-seiko.example.com/}", 60, 354)
        try r.write("01-business-card", title: "名刺風", to: dir)
    }

    private static func invoice(_ dir: URL) throws {
        let r = FixtureRenderer(width: 900, height: 900, scale: 1)
        r.text("請求書", 400, 40, size: 28, bold: true)
        r.text("請求番号：INV-2026-0457", 640, 100)
        r.text("発行日：2026年11月30日", 640, 122)
        r.text("{organization|ヒバリ電機株式会社} 御中", 60, 120, size: 18, bold: true)
        r.text("{postalCode|〒220-0012}", 60, 154)
        r.text("{address|神奈川県横浜市西区みなとみらい9-9-9}", 60, 174)
        r.text("{address|ベイフロントタワー 21F}", 60, 194)
        r.text("経理部　{person|小早川 恵} 様", 60, 216)
        r.text("{organization|合同会社クラフトリーフ}", 580, 170, size: 16, bold: true)
        r.text("{address|東京都世田谷区三軒茶屋9-1-2}", 580, 196)
        r.text("TEL：{phone|03-5550-0188}", 580, 216)
        r.text("登録番号：T1234567890123", 580, 236)
        r.text("担当：{person|長谷部}", 580, 256)
        r.text("下記のとおりご請求申し上げます。", 60, 270)
        r.text("ご請求金額　¥1,287,000（税込）", 60, 300, size: 20, bold: true)
        r.line(350, from: 60, to: 840)
        for (i, t) in ["品目", "数量", "単価", "金額"].enumerated() { r.text(t, [60, 480, 600, 740][i], 360, bold: true) }
        let rows = [("Webサイト改修（{organization|ヒバリ電機}様向け）", "1", "800,000", "800,000"), ("保守サポート 11月分", "1", "120,000", "120,000"),
                    ("サーバー利用料", "2", "45,000", "90,000"), ("操作研修（講師：{person|三田村}）", "2", "80,000", "160,000")]
        for (i, row) in rows.enumerated() {
            let y = CGFloat(396 + i * 34)
            r.line(y - 6, from: 60, to: 840)
            r.text(row.0, 60, y); r.text(row.1, 490, y); r.text(row.2, 600, y); r.text(row.3, 740, y)
        }
        r.text("小計　1,170,000", 680, 550)
        r.text("消費税（10%）　117,000", 680, 574)
        r.text("合計　1,287,000", 680, 598, bold: true)
        r.text("お振込先", 60, 650, bold: true)
        r.text("{organization|あおぞら台信用金庫} {?|駅前支店}　普通 7654321", 60, 674)
        r.text("口座名義：{organization|ド）クラフトリーフ}", 60, 696)
        r.text("お支払期限：2026年12月31日", 60, 718)
        r.text("カードでお支払いの場合：{creditCard|4242 4242 4242 4242}（登録済み）", 60, 740)
        r.text("備考：ご不明な点は {email|billing@craftleaf.example.com} までご連絡ください。", 60, 780)
        try r.write("02-invoice", title: "請求書風", to: dir)
    }

    private static func customers(_ dir: URL) throws {
        let r = FixtureRenderer(width: 1280, height: 800, scale: 1, background: NSColor(red: 0.97, green: 0.98, blue: 0.99, alpha: 1))
        r.fill(CGRect(x: 0, y: 0, width: 180, height: 800), NSColor(red: 0.13, green: 0.18, blue: 0.28, alpha: 1))
        for (i, t) in ["ダッシュボード", "顧客一覧", "案件", "見積・請求", "レポート", "設定", "ログアウト"].enumerated() {
            r.text(t, 24, CGFloat(70 + i * 38), color: .white)
        }
        r.text("顧客一覧", 210, 30, size: 22, bold: true)
        r.text("氏名・会社名・電話番号で検索", 210, 72, color: .gray)
        r.text("新規登録", 1160, 72, color: NSColor(red: 0.1, green: 0.4, blue: 0.85, alpha: 1))
        let xs: [CGFloat] = [210, 340, 560, 850, 990, 1180]
        for (i, t) in ["氏名", "会社名", "住所", "電話番号", "メールアドレス", "ステータス"].enumerated() { r.text(t, xs[i], 112, size: 13, bold: true) }
        let rows = [
            ("高梨 美咲", "みどり物産株式会社", "大阪府堺市堺区南瓦町9-3", "072-555-0101", "takanashi@midori.example.com", "対応中"),
            ("渡会 健太", "(有)中村工務店", "岐阜県高山市花岡町9-18", "0577-55-0102", "k.watarai@example.com", "完了"),
            ("Emily Carter", "Northwind Logistics LLC", "東京都港区芝浦9-1-5 青空ビル4F", "03-5550-0103", "emily@northwind.example.com", "対応中"),
            ("朝比奈 涼", "オリオン製作所", "愛知県豊田市西町9-60", "0565-55-0104", "asahina@orion.example.jp", "未着手"),
            ("星野 ひかり", "さくらんぼ不動産", "山形県天童市老野森9-1-1", "023-555-0105", "hoshino@example.net", "完了"),
            ("イ・ジウ", "Kumo Labs", "福岡県福岡市中央区天神9-8-1", "092-555-0106", "jiwoo@kumolabs.example.com", "対応中"),
            ("二階堂 蓮", "東雲ガス", "北海道札幌市中央区北1条西9丁目", "011-555-0107", "nikaido@example.co.jp", "保留"),
            ("Tanaka, Misaki", "桜坂メディカル", "広島県広島市中区基町9-10", "082-555-0108", "m.tanaka@example.com", "未着手"),
            ("五十嵐 翔", "株式会社トライデントテック", "宮城県仙台市青葉区国分町9-7-1", "022-555-0109", "igarashi@example.com", "対応中"),
            ("suzuki kenji", "ブルーリーフ", "沖縄県那覇市泉崎9-1-1", "098-555-0110", "ksuzuki@blueleaf.example.com", "完了"),
            ("南雲 さやか", "学校法人ひなた学園", "長野県松本市丸の内9-7", "0263-55-0111", "nagumo@hinata.example.jp", "完了"),
            ("鮫島", "ノースフィールド", "新潟県新潟市中央区学校町通9番町", "025-555-0112", "samejima@example.org", "保留"),
        ]
        for (i, row) in rows.enumerated() {
            let y = CGFloat(146 + i * 46)
            r.line(y - 12, from: 200, to: 1270)
            r.text("{person|\(row.0)}", xs[0], y, size: 13)
            r.text("{organization|\(row.1)}", xs[1], y, size: 13)
            r.text("{address|\(row.2)}", xs[2], y, size: 13)
            r.text("{phone|\(row.3)}", xs[3], y, size: 13)
            r.text("{email|\(row.4)}", xs[4], y, size: 11)
            r.text(row.5, xs[5], y, size: 13)
        }
        r.text("1〜12件を表示 / 全 248 件", 210, 720, size: 12, color: .gray)
        r.text("前へ　1　2　3　次へ", 1080, 720, size: 12)
        try r.write("03-customers", title: "顧客一覧の管理画面風", to: dir)
    }

    private static func mail(_ dir: URL) throws {
        let r = FixtureRenderer(width: 1314, height: 763, scale: 1, background: NSColor(red: 0.95, green: 0.96, blue: 0.99, alpha: 1))
        r.fill(CGRect(x: 650, y: 0, width: 664, height: 763), .white)
        let rows = [
            ("{person|九条}, {person|真壁} 5", "Re: 【{organization|ネオテック}・検討依頼】システムの…", "9:41"),
            ("自分 .. {person|渡瀬}, {person|山県} 20", "【{organization|JABC}再構築】ポータル棚卸しのご記…", "12月11日"),
            ("{person|Suzuki Kenta}", "<仮>{organization|JABC}定義およびポリシー等 Kick…", "12月10日"),
            ("{person|yamamoto rie}", "招待: 【{organization|ネオテック}】SQ情報登録システ…", "12月10日"),
            ("{?|Cloud Vendor Team}", "Your account has been verified", "12月10日"),
            ("{person|Mori Tatsuya} 4", "RE: 【{organization|JABC}】Payroll reportについて", "12月9日"),
            ("自分, {person|Kirishima} 9", "{organization|アオバ運輸}様 定例MTGの議事録", "12月8日"),
            ("{person|青柳} .. 自分 22", "{organization|株式会社カガミ商事}との打ち合わせ日程", "12月8日"),
            ("{?|SECURE DELIVER}", "[パスワード通知] 資料の送付について", "12月8日"),
        ]
        for (i, row) in rows.enumerated() {
            let y = CGFloat(16 + i * 80)
            r.text(row.0, 70, y); r.text(row.1, 270, y); r.text(row.2, 567, y, size: 12)
            r.line(y + 50, from: 0, to: 640)
        }
        r.text("[パスワード通知] 資料の送付について", 724, 20, size: 20)
        r.text("{?|SECURE DELIVER} <{email|no-reply@s-secure.example.com}>", 724, 70, size: 13)
        r.text("To 自分", 724, 90, size: 12)
        let body = ["{organization|ヒバリ電機株式会社} {person|桐生 遥} 様", "", "いつもお世話になっております。{organization|カガミ商事}の{person|青柳}です。",
                    "先日の件、{person|渡瀬}様と{person|真壁}部長にも共有しました。", "下記よりダウンロードをお願いいたします。",
                    "{urlOrIP|https://files.example.com/d/8f3a2c?user=kiryu}", "", "ログインID：kiryu-h", "パスワード：", "{password|mizuiro-neko}", "",
                    "なお、初期パスワードは変更してください。", "---", "{organization|株式会社カガミ商事}　営業企画室", "{person|青柳 壮介}（{person|Aoyagi Sosuke}）",
                    "{address|京都府京都市下京区烏丸通9-12}", "電話：{phone|075-555-0177}（直通）"]
        for (i, t) in body.enumerated() { r.text(t, 724, CGFloat(130 + i * 24), size: 13) }
        r.text("返信", 750, 570); r.text("転送", 860, 570); r.text("チャットで共有", 960, 570)
        try r.write("04-mail", title: "メール画面風", to: dir)
    }

    private static func terminal(_ dir: URL) throws {
        let r = FixtureRenderer(width: 900, height: 560, scale: 2, background: NSColor(white: 0.11, alpha: 1))
        r.foreground = NSColor(white: 0.9, alpha: 1)
        let lines = [
            "~/work/api $ cat .env", "NODE_ENV=production", "OPENAI_API_KEY={apiKey|sk-proj-Ab3dEf6hIj9kLm2nOp5qRs8t}",
            "GITHUB_TOKEN={apiKey|ghp_a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6}", "AWS_ACCESS_KEY_ID={apiKey|AKIAIOSFODNN7EXAMPLE}",
            "SLACK_BOT_TOKEN={apiKey|xoxb-123456789012-AbCdEfGhIjKl}", "DB_PASSWORD={password|tsubame77}", "DB_HOST={urlOrIP|192.168.24.17}", "LOG_LEVEL=debug",
            "~/work/api $ git log -2 --format='%an <%ae> %s'", "{person|Hayato Kisaragi} <{email|hayato@example.com}> Fix login timeout",
            "{person|miyabi shiraishi} <{email|miyabi@example.com}> Update README", "~/work/api $ curl -s {urlOrIP|https://api.example.com/v1/health}",
            "{\"status\":\"ok\",\"version\":\"2.14.0\"}", "~/work/api $ ssh deploy@{urlOrIP|10.20.30.40}", "Last login: Mon Dec 14 09:12:44 2026",
            "deploy@web-01:~$ npm run build", "Compiled successfully in 4.2s",
        ]
        for (i, t) in lines.enumerated() { r.text(t, 24, CGFloat(24 + i * 28), size: 14, font: "Menlo-Regular") }
        try r.write("05-terminal", title: "ターミナル", to: dir)
    }

    private static func chat(_ dir: URL) throws {
        let r = FixtureRenderer(width: 1000, height: 700, scale: 2, background: .white)
        r.fill(CGRect(x: 0, y: 0, width: 220, height: 700), NSColor(red: 0.25, green: 0.1, blue: 0.27, alpha: 1))
        let side = ["チャンネル", "# 全体連絡", "# 雑談", "# {organization|アオバ運輸}-案件", "# {organization|ひなた保育園}-改修", "ダイレクトメッセージ", "{person|柊 まひろ}", "{person|Daniel Reyes}", "{person|土御門}"]
        for (i, t) in side.enumerated() { r.text(t, 20, CGFloat(40 + i * 34), color: .white) }
        let messages = [
            ("{person|柊 まひろ}", "10:02", ["おはようございます。{organization|アオバ運輸}の{person|霧島}さんから電話がありました。", "折り返しは {phone|080-5550-0133} にお願いします。"]),
            ("{person|Daniel Reyes}", "10:15", ["Thanks! I'll call {person|Kirishima}-san this afternoon.", "Also, {organization|Pinecrest Partners} wants to join the meeting."]),
            ("{person|土御門}", "10:31", ["会場は{address|名古屋市中村区名駅9-9-1}の会議室Aです。", "検証環境の認証コードは {password|482913} です。", "Slack と Excel の連携は来週確認します。"]),
            ("{person|柊 まひろ}", "11:08", ["{person|山吹}くんが{organization|LOTUSWORKS}の契約更新を担当します。", "見積書は共有フォルダに入れておきました。"]),
        ]
        var y: CGFloat = 40
        for m in messages {
            r.text(m.0, 250, y, size: 15, bold: true)
            r.text(m.1, 420, y + 2, size: 12, color: .gray)
            for (i, t) in m.2.enumerated() { r.text(t, 250, y + 26 + CGFloat(i) * 26, size: 15) }
            y += 60 + CGFloat(m.2.count) * 26
        }
        r.text("メッセージを送信", 250, 650, color: .gray)
        try r.write("06-chat", title: "チャット画面風", to: dir)
    }
}
