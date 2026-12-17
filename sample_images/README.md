# MaskShot 検証用画像セット（初見評価用）

MaskShot がまだ見ていない画面で、どれだけ隠せるかを測るための画像セット。25 枚、正解 660 件、隠してはいけない文字（negatives）475 件。人名・社名・住所・番号・キーはすべて架空のダミーデータ。

## いちばん大事なルール

**最初の 1 回の結果を「初見スコア」として記録してから、見落としを見ること。** 見落としを見て規則やプロンプトを直した後の数字は、もう初見ではない。直した後にもう一度測る場合は、初見スコアと並べて記録する。

## 中身

```
dataset/
  images/            PNG 25 枚
  ground_truth/      画像ごとの正解 JSON
  manifest.json      一覧
  dictionary_sample.json   辞書ありで測るときのサンプル
scripts/
  score.py           採点スクリプト
  render.py / templates.py   画像と正解の生成（作り直し・追加用）
```

## 画像の一覧

| ID | 画面 | 倍率 | ねらい |
| --- | --- | --- | --- |
| 01_mail_inbox | メーラー（一覧＋本文＋署名） | 2x | 基本形。署名の住所・電話・URL |
| 02_mail_thread_quoted | 引用つきの返信 | 1x | 姓だけ・敬称・英語署名・都道府県なし住所 |
| 03_chat_slack | ビジネスチャット | 2x | ひらがなの表示名、文中の電話・パスワード、案件コード名 |
| 04_crm_list_small | 顧客一覧（12px） | 1x | 小さい文字の表、（株）の略記、顧客ID |
| 05_crm_detail_dark | 取引先詳細（ダーク） | 2x | 長いカタカナ社名、カタカナの外国人名 |
| 06_invoice | 請求書（明朝体） | 2x | 御中・様、漢数字の住所、口座番号（カテゴリ外） |
| 07_business_card | 名刺 | 2x | 大きい名前、英大文字の社名、スキームなしURL |
| 08_spreadsheet | 表計算の社員名簿 | 1x | セルで途中まで切れた文字、数式バー |
| 09_terminal_env | ターミナル | 2x | 各種APIキー、接続文字列内のパスワード、折り返すJWT |
| 10_credentials_doc | 社内手順書 | 1x | 表の初期パスワード、すぐ下の行のWi-Fiパスワード、説明文中の「パスワード」 |
| 11_meeting_minutes | 議事録 | 2x | 1文字の姓（森）、敬称なし、ひらがなの名だけ、略称 |
| 12_calendar_invite | カレンダーの予定 | 2x | 会議URLのpwd、パスコード、名前なしメール |
| 13_web_form | 入力済みフォーム | 1x | 区切りなしの電話・郵便番号・カード番号、項目名は隠さない |
| 14_shipping_label | 宅配便の伝票 | 2x | 小さい文字の住所・電話 |
| 15_support_ticket_log | チケット＋サーバーログ | 1x | 11.5pxの等幅、IP、16進のセッションID、カード番号 |
| 16_english_crm | 英語UIのCRM | 2x | 英語表記の住所・国際表記の電話 |
| 17_audit_log_dense | 監査ログ | 1x | 10.5pxの密集（最も厳しい） |
| 18_low_contrast | 薄い文字 | 1x | 無効化された入力欄（#b8b8b8） |
| 19_zenkaku_phone_formats | 緊急連絡網 | 2x | 全角数字、空白区切り、括弧、+81(0) |
| 20_narrow_wrap | 幅の狭い吹き出し | 2x | 2〜3行に折り返すURL・住所・メール |
| 21_name_variants | 週報 | 1x | 同じ人の表記ゆれ（渡辺／渡邊／ワタナベ／K. Watanabe／ナベさん） |
| 22_negatives_heavy | 設定画面 | 2x | 正解は2件だけ。誤検出の確認用 |
| 23_notifications | 通知バナー | 2x | グラデーション背景・半透明 |
| 24_long_member_list | 会員一覧120行 | 1x | 縦長の1枚（スクロール撮影の結果を想定）。正解360件 |
| 25_contract_pdf_like | 契約書（PDF風） | 2x | 甲乙、漢数字の住所、部屋番号つき住所 |

## 正解の件数

| カテゴリ | キー | 件数 |
| --- | --- | --- |
| 人名 | person | 232 |
| 電話番号 | phone | 146 |
| 住所 | address | 142 |
| メールアドレス | email | 45 |
| 社名・組織名 | organization | 37 |
| ユーザー定義（辞書・カテゴリ外） | custom | 15 |
| URL・IPアドレス | url_ip | 13 |
| APIキー・トークン | api_key | 12 |
| 郵便番号 | postal | 10 |
| パスワード・認証コード | password | 6 |
| カード番号 | card | 2 |

24（会員一覧）だけで 360 件あり、全体の数字を引っ張る。**24 を除いた数字も必ず見る**（`--exclude 24_long_member_list`）。

## 正解 JSON の形式

```json
{
  "image": "images/01_mail_inbox.png",
  "scale": 2, "width": 2200, "height": 942,
  "items": [
    {"id": "01_mail_inbox#1", "text": "中村 彩", "category": "person", "category_ja": "人名",
     "tags": [], "requires_dictionary": false, "boxes": [[33, 116, 84, 38]]}
  ],
  "negatives": [
    {"id": "01_mail_inbox#n1", "text": "受信トレイ", "reason": "UIラベル", "boxes": [[40, 25, 140, 45]]}
  ]
}
```

- `boxes` は PNG のピクセル座標（左上が原点、`[x, y, 幅, 高さ]`）。折り返した文字は行ごとに複数ある
- `tags` は難しさの種類（姓のみ、全角数字、折り返し など）。見落としの傾向を見るのに使う
- `requires_dictionary: true` は辞書がないと拾えない想定のもの（案件コード名・顧客ID）
- `custom` のうち辞書不要のもの（口座番号・ログインID・会議ID の 3 件）は、今のカテゴリでは拾えない想定。拾うべきかを決める材料として入れている
- 正解にも negatives にも入っていない文字は採点しない（隠しても隠さなくてもよい）

## 測り方

1. MaskShot の解析結果（確定前の採用候補の矩形）を、画像ごとに `predictions/<画像ID>.json` として書き出す。形式は次のどちらか

   ```json
   {"masks": [[x, y, w, h], ...]}
   {"masks": [{"box": [x, y, w, h], "category": "person"}, ...]}
   ```

   今の `scripts/evaluate.sh` にこの出力を足すのがいちばん早い。Claude Code には「`dataset/images` の各画像を解析して、採用候補の矩形を画像のピクセル座標で `predictions/<名前>.json` に書き出すオプションを evaluate.sh に追加して。形式は README のとおり」と頼めばよい

2. 採点する

   ```
   python3 scripts/score.py predictions/                                  # 全部
   python3 scripts/score.py predictions/ --exclude 24_long_member_list    # 24 を除く
   python3 scripts/score.py predictions/ --no-dictionary                  # 辞書が必要なものを除く
   ```

   「検出」の条件は、今の evaluate.sh と同じく「正解の文字が端まで覆われている」（矩形の 98% 以上。`--coverage` で変えられる）。negatives は面積の半分以上を覆ったら誤検出

3. おすすめの測り方：**辞書なし → 辞書あり（dictionary_sample.json を読み込む）** の 2 回。モデルごとの比較（27b／8b／4b）も同じ手順でできる

## 注意

- 画像は Linux 上の Chrome で HTML を描いたもの。フォントは Noto Sans CJK・Noto Serif CJK・IPA P ゴシックで、**Mac の実画面（ヒラギノ）の描画とは違う**。ここで良い数字が出ても、実際の画面での確認は別に必要
- 架空のデータだが、電話番号や住所が実在のものと偶然一致する可能性はある。メールとURLは example.com / example.jp / example.co.jp などの例示用ドメインだけを使っている
- APIキー・トークンはランダムに作った文字列で、どのサービスでも使えない。カード番号は国際ブランドが公開しているテスト用番号（4111 1111 1111 1111 など）だけを使っている。22 には Luhn に通らない16桁の注文番号と、カードの下4桁（隠さなくてよい）を negatives として入れている
- 画像を追加・変更するときは `scripts/templates.py` を編集して `python3 scripts/render.py` を実行する（`pip install playwright` と Chrome が必要）
