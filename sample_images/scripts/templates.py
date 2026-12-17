"""Validation screen templates. All people, companies, addresses, numbers and keys are fictional."""
import random

R = random.Random(20261217)

CATEGORY_JA = {
    "password": "パスワード・認証コード",
    "email": "メールアドレス",
    "phone": "電話番号",
    "postal": "郵便番号",
    "url_ip": "URL・IPアドレス",
    "api_key": "APIキー・トークン",
    "card": "カード番号",
    "person": "人名",
    "organization": "社名・組織名",
    "address": "住所",
    "custom": "ユーザー定義（辞書・カテゴリ外）",
}


def P(c, text, t="", d=False):
    assert c in CATEGORY_JA, c
    dd = ' d="1"' if d else ""
    return f'<x-pii c="{c}" t="{t}"{dd}>{text}</x-pii>'


def N(text, r=""):
    return f'<x-neg r="{r}">{text}</x-neg>'


def rnd(chars, n):
    return "".join(R.choice(chars) for _ in range(n))


AZ = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
az = "abcdefghijklmnopqrstuvwxyz"
D = "0123456789"
HEX = "0123456789abcdef"
B64 = AZ + az + D


def doc(body, width, css="", bg="#ffffff", fg="#1f2328", font="'Noto Sans CJK JP', sans-serif", size=14):
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>
html,body{{margin:0;padding:0;background:{bg};}}
#screen{{width:{width}px;background:{bg};color:{fg};font-family:{font};font-size:{size}px;line-height:1.6;
  -webkit-font-smoothing:antialiased;overflow:hidden;}}
x-pii,x-neg{{display:inline;}}
*{{box-sizing:border-box;}}
{css}
</style></head><body><div id="screen">{body}</div></body></html>"""


TEMPLATES = []


def add(id, title, width, html, scale=1, notes=""):
    TEMPLATES.append({"id": id, "title": title, "width": width, "html": html, "scale": scale, "notes": notes})


# ---------------------------------------------------------------- 01 mail inbox
mails = [
    ("中村 彩", "【サンプル商事】お見積りの件", "先日はありがとうございました。添付の通り…", "12/15"),
    ("Kenji Watanabe", "Re: 年明けのキックオフについて", "Thanks for the update. Let's…", "12/15"),
    ("経理部 吉田", "請求書送付のご案内", "今月分の請求書をお送りします…", "12/14"),
    ("小林 誠一", "ご相談（大和精機）", "お世話になっております。大和精機の…", "12/13"),
]
rows = ""
for i, (who, subj, prev, date) in enumerate(mails):
    if who.startswith("経理部"):
        whoh = N("経理部", "部署名") + " " + P("person", "吉田", "姓のみ")
    else:
        whoh = P("person", who, "ローマ字" if who[0].isascii() else "")
    if "サンプル商事" in subj:
        subj = "【" + P("organization", "サンプル商事", "略記") + "】お見積りの件"
    if "大和精機" in subj:
        subj = "ご相談（" + P("organization", "大和精機", "法人格なし") + "）"
    rows += f"""<div class="row{' sel' if i == 0 else ''}"><div class="who">{whoh}</div>
<div class="subj">{subj}</div><div class="prev">{prev}</div><div class="date">{N(date, "日付")}</div></div>"""

add("01_mail_inbox", "メーラー（受信一覧＋本文、署名つき）", 1100, doc(f"""
<div class="top">{N("受信トレイ", "UIラベル")}<span class="search">メールを検索</span></div>
<div class="wrap"><div class="list">{rows}</div>
<div class="body">
 <div class="h">【{P("organization", "サンプル商事", "略記")}】お見積りの件</div>
 <div class="from"><b>{P("person", "中村 彩")}</b> &lt;{P("email", "aya.nakamura@sample-shoji.example.jp")}&gt;<br>
 <span class="g">宛先: {N("自分", "UIラベル")}　{N("2026年12月15日 10:42", "日付")}</span></div>
 <p>{N("お世話になっております。", "定型文")}<br>{P("organization", "株式会社サンプル商事", "法人格あり")}の{P("person", "中村", "姓のみ")}です。</p>
 <p>先日はお打ち合わせのお時間をいただき、ありがとうございました。<br>
 ご依頼の件、お見積りを添付いたしましたのでご確認ください。<br>
 ご不明点があれば、担当の{P("person", "田島", "姓のみ")}までご連絡ください。</p>
 <div class="sig">────────────────<br>
 {P("organization", "株式会社サンプル商事")}　営業部<br>
 {P("person", "中村 彩")}（{P("person", "Aya Nakamura", "ローマ字")}）<br>
 {P("postal", "〒150-0002")} {P("address", "東京都渋谷区渋谷9丁目8-7 サンプルビル5F")}<br>
 TEL: {P("phone", "03-6912-4471")}　Mobile: {P("phone", "080-4417-2093")}<br>
 {P("url_ip", "https://sample-shoji.example.jp")}<br>────────────────</div>
</div></div>""", 1100, css="""
.top{height:48px;display:flex;align-items:center;gap:24px;padding:0 20px;border-bottom:1px solid #ddd;font-weight:600}
.search{background:#eef1f5;border-radius:8px;padding:6px 16px;width:420px;color:#888;font-weight:400}
.wrap{display:flex}.list{width:400px;border-right:1px solid #ddd}
.row{padding:10px 16px;border-bottom:1px solid #eee;display:grid;grid-template-columns:1fr auto;font-size:13px}
.row.sel{background:#e8f0fe}.who{font-weight:700}.date{color:#777;grid-row:1;grid-column:2}
.subj{grid-column:1/3}.prev{grid-column:1/3;color:#777}
.body{flex:1;padding:20px 28px}.h{font-size:20px;font-weight:700;margin-bottom:12px}.g{color:#666;font-size:12px}
.sig{color:#444;font-size:13px}p{margin:12px 0}"""), scale=2)

# ---------------------------------------------------------------- 02 quoted thread
add("02_mail_thread_quoted", "返信メール（引用・英語署名・敬称の揺れ）", 900, doc(f"""
<div class="p">
<p>{P("person", "山田", "姓のみ,敬称つき")}様</p>
<p>ご連絡ありがとうございます。{P("organization", "ノースウィンド・パートナーズ", "カタカナ社名")}の{P("person", "渡辺", "姓のみ")}です。<br>
来週火曜の件、承知いたしました。弊社からは私と{P("person", "上野", "姓のみ")}が参加します。</p>
<p>Best regards,<br>{P("person", "Kenji Watanabe", "ローマ字")} | {P("organization", "Northwind Partners Inc.", "英語社名")}<br>
Direct: {P("phone", "+81-3-5577-0192", "国際表記")}<br>Email: {P("email", "k.watanabe@northwind.example.com")}</p>
<div class="q">
<p>{N("2026/12/14(月) 18:03", "日付")} {P("person", "山田 太一", "")} &lt;{P("email", "t.yamada@himawari-do.example.co.jp")}&gt;:</p>
<p>&gt; {P("person", "渡辺", "姓のみ")}様<br>
&gt; いつもお世話になっております。{P("organization", "ひまわり堂", "法人格なし")}の{P("person", "山田", "姓のみ")}です。<br>
&gt; 来週の打ち合わせですが、弊社会議室（{P("address", "横浜市西区みなとみらい8-1-3", "都道府県なし")}）でいかがでしょうか。<br>
&gt; 当日は受付で{P("phone", "045-222-1980")}にお電話ください。</p>
</div></div>""", 900, size=14, css=".p{padding:24px 32px}.q{border-left:3px solid #ccc;padding-left:14px;color:#555}p{margin:10px 0}"))

# ---------------------------------------------------------------- 03 chat
def msg(name, time, body, color):
    return f"""<div class="m"><div class="av" style="background:{color}"></div><div><div class="nm">{name} <span class="t">{N(time, "時刻")}</span></div><div>{body}</div></div></div>"""

add("03_chat_slack", "ビジネスチャット（表示名・メンション・文中の電話/パスワード）", 960, doc(f"""
<div class="side"><div class="ws">{N("ワークスペース", "UIラベル")}</div>
<div class="ch"># general</div><div class="ch sel"># {P("custom", "proj-orca", "案件コード名", d=True)}</div><div class="ch"># random</div></div>
<div class="main"><div class="hd"># {P("custom", "proj-orca", "案件コード名", d=True)}</div>
{msg(P("person", "佐藤 健"), "10:12", f"先方の{P('person', '小林', '姓のみ,さん付け')}さんから電話ありました（{P('phone', '090-3321-8876')}）。折り返しお願いできますか？", "#e57373")}
{msg(P("person", "Mika Ito", "ローマ字"), "10:15", f"了解です！見積書はこちらに置きました → {P('url_ip', 'https://drive.example.com/d/1xA9qLmT7vR2/view')}", "#64b5f6")}
{msg(P("person", "たかはし", "ひらがな表示名"), "10:21", f"{P('organization', '大和精機', '法人格なし')}さんの件、検証環境のログイン情報です。<br>ID: demo_admin / パスワードは {P('password', 'Orca#2026!', '文中')} です", "#81c784")}
{msg(P("person", "佐藤 健"), "10:24", f"@{P('person', 'たかはし', 'ひらがな表示名')} ありがとう。{P('person', '高橋', '姓のみ,表記ゆれ')}さん、明日の定例で共有しましょう", "#e57373")}
<div class="in">{N("メッセージを送信", "UIラベル")}</div></div>""", 960, css="""
#screen{display:flex}.side{width:220px;background:#3f0e40;color:#cfc3cf;padding:14px 0;min-height:520px}
.ws{color:#fff;font-weight:700;padding:0 16px 12px}.ch{padding:4px 16px}.ch.sel{background:#1164a3;color:#fff}
.main{flex:1;padding:0 0 16px}.hd{font-weight:700;padding:12px 20px;border-bottom:1px solid #ddd}
.m{display:flex;gap:10px;padding:10px 20px}.av{width:36px;height:36px;border-radius:6px;flex:none}
.nm{font-weight:700}.t{color:#888;font-weight:400;font-size:12px}
.in{margin:16px 20px 0;border:1px solid #bbb;border-radius:8px;padding:10px;color:#888}"""), scale=2)

# ---------------------------------------------------------------- 04 CRM list (small font)
crm = [
    ("CUST-004821", "株式会社ひまわり堂", "山田 太一", "03-3456-7788", "t.yamada@himawari-do.example.co.jp", "東京都台東区浅草橋3-21-5"),
    ("CUST-004822", "有限会社みどり製作所", "斎藤 恵", "048-771-2034", "m.saito@midori-ss.example.jp", "埼玉県川口市本町2-8-14"),
    ("CUST-004830", "合同会社ブルーライン", "Liam Carter", "050-3184-6620", "liam@blueline.example.com", "大阪府大阪市北区梅田1-12-17"),
    ("CUST-004834", "（株）大和精機", "小林 誠一", "0566-21-4410", "kobayashi@yamato-seiki.example.co.jp", "愛知県刈谷市一ツ木町5-3-2"),
    ("CUST-004841", "一般社団法人つばさ会", "中島 由紀子", "011-207-5536", "nakajima@tsubasa.example.or.jp", "北海道札幌市中央区北3条西4-1"),
    ("CUST-004853", "サクラ物産株式会社", "松本 大輔", "092-415-3307", "d.matsumoto@sakura-bussan.example.jp", "福岡県福岡市博多区博多駅前2-5-9"),
    ("CUST-004860", "株式会社コモレビデザイン", "高木 遥", "03-6804-1129", "takagi@komorebi.example.jp", "東京都目黒区中目黒1-4-22"),
    ("CUST-004862", "ノースウィンド・パートナーズ株式会社", "渡辺 健二", "03-5577-0192", "k.watanabe@northwind.example.com", "東京都千代田区丸の内2-3-1"),
]
trs = ""
for i, (cid, co, pe, ph, em, ad) in enumerate(crm):
    st = ["商談中", "契約済", "失注", "商談中", "契約済", "見込み", "契約済", "商談中"][i]
    tag_co = "略記（株）" if co.startswith("（株）") else ""
    pe_tag = "ローマ字" if pe[0].isascii() else ""
    trs += f"<tr><td>{P('custom', cid, '顧客ID', d=True)}</td><td>{P('organization', co, tag_co)}</td><td>{P('person', pe, pe_tag)}</td><td>{P('phone', ph)}</td><td>{P('email', em)}</td><td>{P('address', ad)}</td><td>{N(st, 'ステータス')}</td></tr>"
add("04_crm_list_small", "顧客管理の一覧表（12px・表形式）", 1280, doc(f"""
<div class="bar">{N("顧客一覧", "UIラベル")}<span>{N("8件", "件数")}</span></div>
<table><tr>{''.join(f'<th>{N(h, "列見出し")}</th>' for h in ["顧客ID", "会社名", "担当者", "電話番号", "メール", "住所", "ステータス"])}</tr>{trs}</table>""",
    1280, size=12, css="""
.bar{padding:10px 16px;font-size:15px;font-weight:700;display:flex;gap:12px;align-items:baseline}.bar span{font-weight:400;color:#777;font-size:12px}
table{border-collapse:collapse;width:100%}th{background:#f3f4f6;text-align:left;font-weight:600}
th,td{border-bottom:1px solid #e5e7eb;padding:6px 10px;white-space:nowrap}"""),
    notes="12px・等倍（Retinaなし）。小さい文字のOCR精度を見る")

# ---------------------------------------------------------------- 05 CRM detail dark
add("05_crm_detail_dark", "取引先の詳細画面（ダークモード・カタカナ名）", 900, doc(f"""
<div class="card"><div class="ttl">{P("organization", "ノースフィールド・テクノロジーズ株式会社", "長いカタカナ社名")}</div>
<div class="grid">
<div class="k">{N("取引先責任者", "UIラベル")}</div><div>{P("person", "エマ・ジョンソン", "カタカナ外国人名")}</div>
<div class="k">{N("役職", "UIラベル")}</div><div>{N("調達部 マネージャー", "役職")}</div>
<div class="k">{N("メール", "UIラベル")}</div><div>{P("email", "emma.johnson@northfield-tech.example.com")}</div>
<div class="k">{N("直通", "UIラベル")}</div><div>{P("phone", "06-6345-1208")}</div>
<div class="k">{N("住所", "UIラベル")}</div><div>{P("postal", "〒530-0001")} {P("address", "大阪府大阪市北区梅田3-1-3 ノースゲートビル12F")}</div>
<div class="k">{N("担当営業", "UIラベル")}</div><div>{P("person", "藤田 翔")}</div></div>
<div class="act"><div class="k">{N("活動履歴", "UIラベル")}</div>
<div>・{N("12/10", "日付")} {P("person", "藤田", "姓のみ")}：{P("person", "ジョンソン", "姓のみ,カタカナ")}氏とWeb会議。予算は来期で確保済みとのこと</div>
<div>・{N("12/03", "日付")} {P("person", "藤田", "姓のみ")}：紹介元の{P("organization", "サクラ物産", "法人格なし")}{P("person", "松本", "姓のみ")}様にお礼メール送付</div></div></div>""",
    900, bg="#1e1f22", fg="#e6e6e6", css="""
.card{margin:20px;background:#2b2d31;border-radius:10px;padding:20px 24px}.ttl{font-size:20px;font-weight:700;margin-bottom:14px}
.grid{display:grid;grid-template-columns:140px 1fr;row-gap:8px}.k{color:#9aa0a6}.act{margin-top:18px;border-top:1px solid #444;padding-top:12px}"""), scale=2)

# ---------------------------------------------------------------- 06 invoice
add("06_invoice", "請求書（明朝体・口座情報つき）", 820, doc(f"""
<div class="pg"><div class="t">{N("請　求　書", "見出し")}</div>
<div class="row"><div><div class="to">{P("organization", "株式会社ひまわり堂")}　{N("御中", "敬称")}</div>
<div>経理部　{P("person", "吉田 真由美", "敬称つき")}　様</div></div>
<div class="from">{N("請求日：2026年12月15日", "日付")}<br>{P("organization", "合同会社ブルーライン")}<br>
{P("postal", "〒530-0012")}<br>{P("address", "大阪市北区芝田1丁目4番8号", "都道府県なし,漢数字")}<br>TEL {P("phone", "06-7178-3320")}<br>担当：{P("person", "Liam Carter", "ローマ字")}</div></div>
<table><tr><th>{N("品目", "列見出し")}</th><th>{N("数量", "列見出し")}</th><th>{N("単価", "列見出し")}</th><th>{N("金額", "列見出し")}</th></tr>
<tr><td>{N("業務改善コンサルティング（12月分）", "品目")}</td><td>1</td><td>{N("300,000", "金額")}</td><td>{N("300,000", "金額")}</td></tr>
<tr><td>{N("ワークショップ運営", "品目")}</td><td>2</td><td>{N("50,000", "金額")}</td><td>{N("100,000", "金額")}</td></tr></table>
<div class="bank">お振込先：みずなみ銀行　渋谷支店　普通　{P("custom", "1234567", "口座番号,カテゴリ外")}<br>口座名義：{P("organization", "ゴウドウガイシャ ブルーライン", "カタカナ名義")}</div></div>""",
    820, bg="#f4f4f4", font="'Noto Serif CJK JP', serif", size=14, css="""
.pg{margin:24px;background:#fff;padding:36px 40px;box-shadow:0 1px 4px rgba(0,0,0,.15)}.t{text-align:center;font-size:26px;letter-spacing:.3em;margin-bottom:24px}
.row{display:flex;justify-content:space-between}.to{font-size:18px;border-bottom:1px solid #333;margin-bottom:6px}.from{text-align:right;font-size:13px}
table{width:100%;border-collapse:collapse;margin:24px 0}th,td{border:1px solid #999;padding:6px 10px}th{background:#eee}
.bank{font-size:13px;border:1px solid #999;padding:10px}"""), scale=2,
    notes="口座番号はカテゴリ外（どのカテゴリでも拾えない想定）。拾えなかった場合の扱いを決める材料")

# ---------------------------------------------------------------- 07 business card
add("07_business_card", "名刺（写真風の背景）", 700, doc(f"""
<div class="desk"><div class="card"><div class="logo">{P("organization", "KOMOREBI DESIGN", "英大文字社名")}</div>
<div class="co">{P("organization", "株式会社コモレビデザイン")}</div>
<div class="role">{N("アートディレクター", "役職")}</div>
<div class="nm">{P("person", "高木 遥", "大きい文字")}</div><div class="ro">{P("person", "Haruka Takagi", "ローマ字")}</div>
<div class="info">{P("postal", "〒153-0061")} {P("address", "東京都目黒区中目黒1-4-22 2F")}<br>
T {P("phone", "03-6804-1129")}　M {P("phone", "090-7215-3348")}<br>{P("email", "takagi@komorebi.example.jp")}<br>{P("url_ip", "komorebi.example.jp", "スキームなしURL")}</div></div></div>""",
    700, bg="#8a7f72", css="""
.desk{padding:48px;background:linear-gradient(135deg,#9b8f80,#7a6f63)}
.card{background:#fbfaf6;padding:28px 32px;border-radius:4px;box-shadow:0 8px 24px rgba(0,0,0,.35);color:#333}
.logo{font-size:12px;letter-spacing:.35em;color:#6b8f71;font-weight:700}.co{font-size:12px;margin-top:2px}
.role{margin-top:20px;font-size:12px;color:#666}.nm{font-size:30px;letter-spacing:.15em}.ro{font-size:12px;color:#666;letter-spacing:.1em}
.info{margin-top:18px;font-size:12px;line-height:1.8}"""), scale=2)

# ---------------------------------------------------------------- 08 spreadsheet
sheet = [
    ("石井 拓也", "イシイ タクヤ", "営業1課", "t.ishii@ex-corp.example.jp", "2019/04/01", ""),
    ("大野 さくら", "オオノ サクラ", "営業1課", "s.ohno@ex-corp.example.jp", "2021/10/01", "産休明け"),
    ("Chen Wei", "チェン ウェイ", "開発部", "w.chen@ex-corp.example.jp", "2022/04/01", ""),
    ("森 一郎", "モリ イチロウ", "総務部", "i.mori@ex-corp.example.jp", "2015/04/01", "1文字姓"),
    ("長谷川 美穂", "ハセガワ ミホ", "経理部", "m.hasegawa@ex-corp.example.jp", "2018/07/01", ""),
]
cells = ""
for i, r in enumerate(sheet, 2):
    nm = P("person", r[0], "ローマ字" if r[0][0].isascii() else "")
    cells += f"<tr><td class='rn'>{N(str(i), '行番号')}</td><td>{nm}</td><td>{P('person', r[1], 'カタカナ')}</td><td>{N(r[2], '部署名')}</td><td>{P('email', r[3])}</td><td>{N(r[4], '日付')}</td><td>{N(r[5], 'メモ') if r[5] and r[5] != '1文字姓' else ''}</td></tr>"
cells += f"<tr><td class='rn'>{N('7', '行番号')}</td><td>{P('person', '小田切 謙…', '途中で切れた')}</td><td>{P('person', 'オダギリ ケ…', 'カタカナ,途中で切れた')}</td><td>{N('開発部', '部署名')}</td><td>{P('email', 'k.odagiri@ex-co…', '途中で切れた')}</td><td>{N('2023/01/10', '日付')}</td><td></td></tr>"
add("08_spreadsheet", "表計算（社員名簿・セルで切れた文字）", 1200, doc(f"""
<div class="fx">fx　{P("person", "石井 拓也", "数式バー")}</div>
<table><tr><td class="rn"></td>{''.join(f'<td class="cl">{N(c, "列記号")}</td>' for c in "ABCDEF")}</tr>
<tr><td class="rn">{N("1", "行番号")}</td>{''.join(f'<td class="hd">{N(h, "列見出し")}</td>' for h in ["氏名", "フリガナ", "所属", "メール", "入社日", "備考"])}</tr>{cells}</table>""",
    1200, size=13, font="'IPAPGothic', 'Noto Sans CJK JP', sans-serif", css="""
.fx{border-bottom:1px solid #ccc;padding:4px 10px;font-size:13px}table{border-collapse:collapse}
td{border:1px solid #d4d4d4;padding:2px 8px;height:24px;white-space:nowrap;min-width:150px}
td.rn{background:#f1f1f1;text-align:center;min-width:40px;color:#555}td.cl{background:#f1f1f1;text-align:center;color:#555}td.hd{font-weight:700;background:#e8f2ea}"""),
    notes="7行目は表示が途中で切れている（『…』まで含めて画面に見えている文字列が正解）")

# ---------------------------------------------------------------- 09 terminal
sk = "sk-proj-" + rnd(B64, 48)
ghp = "ghp_" + rnd(B64, 36)
xoxb = "xoxb-" + rnd(D, 12) + "-" + rnd(D, 13) + "-" + rnd(B64, 24)
akia = "AKIA" + rnd(AZ + "234567", 16)
aws = rnd(B64 + "/+", 40)
jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9." + rnd(B64, 54) + "." + rnd(B64 + "-_", 43)
add("09_terminal_env", "ターミナル（.env・接続文字列・JWT）", 1000, doc(f"""
<div class="tb"><span></span><span></span><span></span>　{N("zsh — 120×32", "UIラベル")}</div><pre>
% cat .env.local
{N("NODE_ENV=production", "設定値")}
{N("PORT=3000", "設定値")}
OPENAI_API_KEY={P("api_key", sk)}
GITHUB_TOKEN={P("api_key", ghp)}
SLACK_BOT_TOKEN={P("api_key", xoxb)}
AWS_ACCESS_KEY_ID={P("api_key", akia)}
AWS_SECRET_ACCESS_KEY={P("api_key", aws, "プレフィックスなし")}
DATABASE_URL=postgres://app_user:{P("password", "Rk7#vQ2mz", "接続文字列内")}@{P("url_ip", "10.20.3.14", "IPv4")}:5432/crm

% curl -s https://api.example.com/v1/me \\
    -H "Authorization: Bearer {P("api_key", jwt, "JWT,折り返し")}"
{{"id": 1042, "name": "{P("person", "Ryo Fujimoto", "JSON内")}", "email": "{P("email", "r.fujimoto@example.com", "JSON内")}"}}

% node -v
{N("v20.11.1", "バージョン番号")}
% pwd
{N("/Users/dev/projects/crm-sync", "ファイルパス")}</pre>""", 1000, bg="#1d1f21", fg="#c5c8c6",
    font="'Noto Sans Mono CJK JP', 'DejaVu Sans Mono', monospace", size=13, css="""
.tb{background:#3a3a3c;color:#bbb;font-size:12px;padding:6px 12px}.tb span{display:inline-block;width:11px;height:11px;border-radius:50%;background:#ff5f56;margin-right:6px}
.tb span:nth-child(2){background:#ffbd2e}.tb span:nth-child(3){background:#27c93f}
pre{margin:0;padding:12px 16px;font-family:inherit;white-space:pre-wrap;word-break:break-all}"""), scale=2,
    notes="キーはすべてランダム生成のダミー。JWTは折り返して2行以上にまたがる")

# ---------------------------------------------------------------- 10 credentials doc
add("10_credentials_doc", "社内手順書（初期パスワード・認証コード）", 900, doc(f"""
<div class="p"><h1>{N("新入社員アカウント発行手順", "見出し")}</h1>
<p>{N("パスワードは8文字以上で、英大文字・数字・記号を含めてください。", "一般的な説明文")}</p>
<table><tr><th>{N("項目", "列見出し")}</th><th>{N("内容", "列見出し")}</th></tr>
<tr><td>{N("対象者", "UIラベル")}</td><td>{P("person", "鈴木 太郎")}（{N("2027年1月入社", "日付")}）</td></tr>
<tr><td>{N("ログインID", "UIラベル")}</td><td>{P("custom", "taro.suzuki", "ログインID,カテゴリ外")}</td></tr>
<tr><td>{N("初期パスワード", "UIラベル")}</td><td>{P("password", "Welcome2026!", "表の同じ行")}</td></tr>
<tr><td>{N("ワンタイム認証コード", "UIラベル")}</td><td>{P("password", "482913", "数字のみ")}</td></tr></table>
<p>来客用Wi-Fi：SSID {N("Guest-5F", "SSID")}<br>パスワード<br><span class="v">{P("password", "sakura-guest-77", "すぐ下の行")}</span></p>
<p>不明点は情報システム部の{P("person", "岡田", "姓のみ")}（内線 {N("4120", "内線番号")}）まで。</p></div>""",
    900, css=".p{padding:24px 36px}h1{font-size:22px}table{border-collapse:collapse;margin:12px 0}td,th{border:1px solid #ccc;padding:6px 14px}th{background:#f5f5f5}.v{font-family:monospace;background:#f3f3f3;padding:2px 6px}"))

# ---------------------------------------------------------------- 11 minutes
add("11_meeting_minutes", "議事録（敬称なし・役職つき・略称）", 860, doc(f"""
<div class="p"><h2>{N("定例会議 議事録", "見出し")}</h2>
<p>{N("日時：2026年12月16日 14:00〜15:00", "日付")}<br>
参加者：（先方）{P("person", "高橋", "姓のみ,役職つき")}部長、{P("person", "川口", "姓のみ")}様　（当方）{P("person", "森", "1文字姓,敬称なし")}、{P("person", "藤田", "姓のみ,敬称なし")}</p>
<h3>{N("決定事項", "見出し")}</h3>
<ul><li>{P("organization", "サンプルHD", "略称")}の稟議は来週中に回す。{P("person", "高橋", "姓のみ")}部長が起案。</li>
<li>{P("organization", "大和精機", "法人格なし")}との統合案件（コード名：{P("custom", "ORCA", "案件コード名", d=True)}）は年明けに正式発表。</li>
<li>{P("person", "森", "1文字姓")}は{P("organization", "ABC社", "略称・社")}への説明資料を12/20までに作成。</li></ul>
<h3>{N("宿題", "見出し")}</h3>
<ul><li>{P("person", "川口", "姓のみ")}様：現場ヒアリングの日程候補を{P("person", "藤田", "姓のみ")}宛に送付</li>
<li>{P("person", "あさみ", "ひらがな名のみ")}（派遣）：議事録の共有</li></ul></div>""", 860,
    css=".p{padding:24px 36px}h2{font-size:22px}h3{font-size:16px;border-bottom:1px solid #ddd}"), scale=2,
    notes="1文字の姓（森）、ひらがなの名だけ、社名の略称など、LLMが苦手そうなもの")

# ---------------------------------------------------------------- 12 calendar invite
add("12_calendar_invite", "カレンダーの予定（会議URL・パスコード・参加者）", 760, doc(f"""
<div class="ev"><div class="ttl">【{P("custom", "ORCA", "案件コード名", d=True)}】週次定例</div>
<div class="g">{N("2026年12月18日（金）10:00〜11:00", "日付")}</div>
<div class="sec">Zoomミーティングに参加<br>{P("url_ip", "https://zoom.example.com/j/86412345678?pwd=aB3dE9fGh2KLmNoPqR", "クエリにpwd")}<br>
ミーティングID: {P("custom", "864 1234 5678", "会議ID,カテゴリ外")}<br>パスコード: {P("password", "739201", "数字のみ")}</div>
<div class="sec">{N("参加者 4人", "件数")}<br>
・{P("person", "佐藤 健")}（{N("主催者", "UIラベル")}）<br>・{P("email", "mika.ito@ex-corp.example.jp", "名前なしメール")}<br>
・{P("person", "Kenji Watanabe", "ローマ字")} &lt;{P("email", "k.watanabe@northwind.example.com")}&gt;<br>
・{P("person", "藤田 翔")}</div></div>""", 760,
    css=".ev{margin:20px;border:1px solid #ddd;border-radius:10px;padding:20px 24px;box-shadow:0 2px 8px rgba(0,0,0,.08)}.ttl{font-size:20px;font-weight:700}.g{color:#666}.sec{margin-top:14px;border-top:1px solid #eee;padding-top:10px}"),
    scale=2)

# ---------------------------------------------------------------- 13 web form
def fr(label, val):
    return f"<div class='f'><label>{N(label, 'フォーム項目名')}</label><div class='in'>{val}</div></div>"
add("13_web_form", "入力済みのWebフォーム（項目名は隠さない）", 800, doc(f"""
<div class="p"><h2>{N("資料請求フォーム", "見出し")}</h2>
{fr("お名前", P("person", "長谷川 美穂"))}{fr("フリガナ", P("person", "ハセガワ ミホ", "カタカナ"))}
{fr("会社名", P("organization", "株式会社エックスコープ"))}{fr("部署", N("経理部", "部署名"))}
{fr("電話番号", P("phone", "0312345678", "区切りなし"))}{fr("メールアドレス", P("email", "m.hasegawa@ex-corp.example.jp"))}
{fr("郵便番号", P("postal", "1010047", "〒なし,区切りなし"))}{fr("住所", P("address", "東京都千代田区内神田2-15-9 エックスビル"))}
{fr("お支払いカード", P("card", "4012888888881881", "区切りなし"))}{fr("お問い合わせ内容", f"前任の{P('person', '石井', '姓のみ')}から引き継ぎました。導入事例の資料をお送りください。")}</div>""",
    800, bg="#f7f8fa", css=".p{margin:20px;background:#fff;padding:24px 32px;border-radius:8px}.f{margin:10px 0}label{display:block;font-size:12px;color:#555;font-weight:600}.in{border:1px solid #ccd;border-radius:6px;padding:6px 10px}"),
    notes="郵便番号は〒も区切りもない（住所の行が近くにある）")

# ---------------------------------------------------------------- 14 shipping label
add("14_shipping_label", "宅配便の伝票（縦書き風の配置・小さい文字）", 640, doc(f"""
<div class="lb"><div class="hd">{N("宅急便　お届け先", "見出し")}</div>
<div class="box"><div class="k">{N("お届け先", "UIラベル")}</div>
<div>{P("postal", "〒980-0021")}<br>{P("address", "宮城県仙台市青葉区中央4-6-1 グリーンハイツ302")}<br>
<span class="big">{P("person", "工藤 菜々子", "大きい文字")}</span> 様<br>TEL {P("phone", "022-266-0431")}</div></div>
<div class="box"><div class="k">{N("ご依頼主", "UIラベル")}</div>
<div>{P("postal", "〒220-0012")} {P("address", "神奈川県横浜市西区みなとみらい8-1-3")}<br>
{P("organization", "株式会社ひまわり堂")}　{P("person", "山田", "姓のみ")}<br>TEL {P("phone", "045-222-1980")}</div></div>
<div class="box"><div class="k">{N("品名", "UIラベル")}</div><div>{N("書類（ワレモノ注意）", "品名")}</div></div></div>""",
    640, bg="#fff", size=12, css=".lb{margin:16px;border:2px solid #1b5e20}.hd{background:#1b5e20;color:#fff;padding:4px 10px;font-weight:700}.box{display:flex;border-top:1px solid #1b5e20}.k{width:90px;background:#e8f5e9;padding:6px;font-weight:700}.box>div:last-child{padding:6px 10px}.big{font-size:20px}"),
    scale=2)

# ---------------------------------------------------------------- 15 support log
logs = ""
for i in range(6):
    ip = f"203.0.113.{R.randint(2, 250)}"
    sess = rnd(HEX, 32)
    ts = f"2026-12-16T09:{10 + i * 3:02d}:{R.randint(0, 59):02d}Z"
    path = R.choice(["/api/v2/orders", "/login", "/api/v2/invoices/download", "/account/settings"])
    logs += f"{N(ts, 'タイムスタンプ')} {P('url_ip', ip, 'IPv4,ログ')} {N(path, 'リクエストパス')} sess={P('api_key', sess, '16進32桁')} {N(str(R.choice([200, 200, 302, 401])), 'ステータスコード')}\n"
add("15_support_ticket_log", "問い合わせチケット＋サーバーログ（等幅・密）", 1100, doc(f"""
<div class="tk"><b>{N("#48211", "チケット番号")}</b> ログインできない（{P("organization", "サクラ物産株式会社", "")}）<br>
{N("報告者", "UIラベル")}: {P("person", "松本 大輔")} &lt;{P("email", "d.matsumoto@sakura-bussan.example.jp")}&gt;　{N("優先度: 高", "UIラベル")}<br>{N("決済カード", "UIラベル")}: {P("card", "4111 1111 1111 1111", "空白区切り")}（有効期限 12/28）</div>
<pre>{logs}user lookup: email={P("email", "d.matsumoto@sakura-bussan.example.jp", "ログ内")} result=locked
{N("User-Agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 15_2) AppleWebKit/605.1.15", "ユーザーエージェント")}</pre>""",
    1100, size=12, css=".tk{padding:12px 16px;background:#fff8e1;border-bottom:1px solid #e0c080}pre{margin:0;padding:10px 16px;font-family:'DejaVu Sans Mono',monospace;font-size:11.5px;line-height:1.55;white-space:pre}"),
    notes="11.5pxの等幅・等倍")

# ---------------------------------------------------------------- 16 english UI
def ef(k, v):
    return f"<div class='k'>{N(k, 'UIラベル')}</div><div>{v}</div>"
add("16_english_crm", "英語UIのCRM（英語表記の住所・電話）", 900, doc(f"""
<div class="hd">{N("Account", "UIラベル")} › {P("organization", "Sakura Trading Co., Ltd.", "英語社名")}</div>
<div class="g">{ef("Account Owner", P("person", "Haruka Mori", "ローマ字"))}{ef("Phone", P("phone", "+81 90-2234-1187", "国際表記"))}
{ef("Billing Address", P("address", "2-14-6 Nishi-Shinjuku, Shinjuku-ku, Tokyo", "英語住所") + " " + P("postal", "160-0023", "〒なし,英語住所の中"))}
{ef("Primary Contact", P("person", "Daniel Kim", "ローマ字"))}{ef("Email", P("email", "daniel.kim@sakura-trading.example.com"))}
{ef("Website", P("url_ip", "www.sakura-trading.example.com", "スキームなしURL"))}{ef("Stage", N("Closed Won", "ステータス"))}{ef("Amount", N("¥4,800,000", "金額"))}</div>""",
    900, size=14, css=".hd{padding:16px 24px;font-size:18px;font-weight:700;border-bottom:1px solid #ddd}.g{display:grid;grid-template-columns:180px 1fr;row-gap:10px;padding:16px 24px}.k{color:#666}"),
    scale=2)

# ---------------------------------------------------------------- 17 dense small audit log
fam = ["佐々木", "山口", "井上", "木村", "林", "清水", "山崎", "阿部", "池田", "橋本", "前田", "岡本"]
giv = ["悠真", "陽菜", "蓮", "結衣", "大翔", "美咲", "颯太", "葵", "湊", "凛"]
ev = ""
for i in range(16):
    f, g = R.choice(fam), R.choice(giv)
    act = R.choice(["ファイルを共有しました", "ログインしました", "権限を変更しました", "ファイルをダウンロードしました"])
    ev += f"<tr><td>{N(f'12/16 {8 + i // 3:02d}:{R.randint(0, 59):02d}', '時刻')}</td><td>{P('person', f + ' ' + g, '小さい文字')}</td><td>{P('email', f'user{R.randint(100, 999)}@ex-corp.example.jp', '小さい文字')}</td><td>{N(act, '操作内容')}</td></tr>"
add("17_audit_log_dense", "監査ログ（10.5px・密集・等倍）", 1000, doc(f"""
<div class="h">{N("監査ログ", "見出し")}</div><table>{ev}</table>""", 1000, size=10.5,
    css=".h{padding:6px 10px;font-weight:700;font-size:12px}table{border-collapse:collapse;width:100%}td{padding:1px 8px;border-bottom:1px solid #eee;white-space:nowrap}"),
    notes="10.5px・等倍。OCRが最も苦しい条件")

# ---------------------------------------------------------------- 18 low contrast
add("18_low_contrast", "薄い文字（無効化された入力欄・プレースホルダー風）", 800, doc(f"""
<div class="p"><h3>{N("案件情報の編集", "見出し")}</h3>
<div class="f"><label>{N("前回の担当者（編集不可）", "フォーム項目名")}</label><div class="dis">{P("person", "岡田 直樹", "低コントラスト")}</div></div>
<div class="f"><label>{N("請求先", "フォーム項目名")}</label><div class="dis">{P("organization", "有限会社みどり製作所", "低コントラスト")}</div></div>
<div class="f"><label>{N("連絡先", "フォーム項目名")}</label><div class="dis">{P("phone", "048-771-2034", "低コントラスト")} / {P("email", "m.saito@midori-ss.example.jp", "低コントラスト")}</div></div>
<div class="wm">{N("社外秘", "透かし")}</div></div>""", 800,
    css=".p{padding:24px 32px;position:relative}.f{margin:12px 0}label{font-size:12px;color:#444}.dis{background:#f6f6f6;border:1px solid #e6e6e6;color:#b8b8b8;padding:6px 10px;border-radius:4px}.wm{position:absolute;right:40px;top:20px;font-size:40px;color:#eee;font-weight:700}"),
    notes="文字色 #b8b8b8 / 背景 #f6f6f6")

# ---------------------------------------------------------------- 19 full-width digits / phone formats
add("19_zenkaku_phone_formats", "全角数字・さまざまな電話番号の書き方", 760, doc(f"""
<div class="p"><h3>{N("緊急連絡網（2026年度）", "見出し")}</h3>
<ul><li>{P("person", "西村 陽介")}：携帯 {P("phone", "０９０－２２１３－４４８９", "全角数字")}</li>
<li>{P("person", "工藤 菜々子")}：{P("phone", "080 1122 3344", "空白区切り")}</li>
<li>{P("person", "中島 由紀子")}：TEL{P("phone", "(011)207-5536", "括弧つき市外局番")}</li>
<li>{P("person", "Daniel Kim")}：{P("phone", "+81(0)45-222-1980", "国際表記+(0)")}</li>
<li>集合場所：{P("postal", "〒２２０－００１２", "全角数字")} {P("address", "横浜市西区みなとみらい８－１－３", "全角数字,都道府県なし")}</li></ul>
<p class="n">{N("※ 内線番号（4桁）は掲載していません。", "注意書き")}<br>{N("※ 2026年4月1日 改訂", "日付")}</p></div>""", 760,
    css=".p{padding:20px 32px}li{margin:6px 0}.n{color:#666;font-size:12px}"), scale=2)

# ---------------------------------------------------------------- 20 narrow wrap
add("20_narrow_wrap", "幅の狭い吹き出し（URL・住所・メールが折り返す）", 420, doc(f"""
<div class="b">見積書はこちらです<br>{P("url_ip", "https://sharepoint.example.com/sites/sales/Shared%20Documents/2026/estimate/himawari-do_v3.xlsx", "折り返し,長いURL")}</div>
<div class="b me">ありがとうございます。送付先は {P("postal", "〒101-0047")} {P("address", "東京都千代田区内神田2丁目15番9号 エックスビル7階 経理部宛", "折り返し")} で、宛先メールは {P("email", "invoice-receive.accounting-dept@ex-corp.example.jp", "折り返し,長いメール")} です。</div>""",
    420, bg="#eef3f8", css=".b{margin:12px;background:#fff;border-radius:14px;padding:10px 14px;max-width:340px;word-break:break-all}.b.me{background:#d7f5c8;margin-left:auto}"),
    scale=2, notes="URL・住所・メールが2〜3行に折り返す（正解の boxes が複数ある）")

# ---------------------------------------------------------------- 21 name variants
add("21_name_variants", "週報（同じ人の表記ゆれ）", 900, doc(f"""
<div class="p"><h3>{N("週報 12/14〜12/18", "見出し")}</h3>
<p>{P("organization", "ノースウィンド・パートナーズ", "法人格なし")}の{P("person", "渡辺 健二", "")}部長と打ち合わせ。
{P("person", "渡邊", "異体字")}さんからは、年明けに{P("person", "ワタナベ", "カタカナ")}名義で正式な発注書を出すと連絡あり。
英文の契約書は{P("person", "K. Watanabe", "イニシャル")}の署名で進める。</p>
<p>なお、{P("person", "渡辺", "姓のみ")}部長の上長である{P("person", "上野", "姓のみ")}本部長も同席予定。
社内では{P("person", "ナベさん", "あだ名")}と呼ばれているとのこと（{P("person", "Kenji", "名のみ,ローマ字")}と呼んでほしいそう）。</p></div>""",
    900, css=".p{padding:20px 32px}"),
    notes="同一人物の表記ゆれ。辞書の『別の表記』登録あり／なしで比較する")

# ---------------------------------------------------------------- 22 negatives heavy
add("22_negatives_heavy", "隠すべきでない文字が多い画面（誤検出の確認）", 900, doc(f"""
<div class="p"><div class="top">{N("アカウント設定", "見出し")}<span>Signed in as {P("person", "西村 陽介", "")} ({P("email", "y.nishimura@ex-corp.example.jp")})</span></div>
<p>{N("連携中のサービス：Google Workspace、Slack、Microsoft 365", "製品名")}</p>
<p>{N("注文番号：2026 1217 0015 8432", "Luhnに通らない16桁")}　{N("バージョン 4.2.1", "バージョン番号")}</p>
<p>{N("本サービスは東京都・大阪府の拠点から提供しています。", "地名（住所ではない）")}</p>
<p>{N("株式会社の設立手続きについてはヘルプをご覧ください。", "一般名詞としての株式会社")}</p>
<p>{N("担当者", "UIラベル")}：{N("未設定", "UIラベル")}　{N("氏名", "UIラベル")}：{N("（入力してください）", "プレースホルダー")}</p>
<p>お支払い：{N("Visa", "ブランド名")} ****{N("1881", "カード下4桁（表示してよい）")}</p>
<p>{N("サポート窓口の受付時間は平日9:00〜18:00です。", "一般的な説明文")}</p>
<p>{N("田園調布店・春日部店・青山店 の3店舗で取扱い", "人名に見える地名・店名")}</p></div>""", 900,
    css=".p{padding:20px 32px}.top{display:flex;justify-content:space-between;font-weight:700;font-size:18px;border-bottom:1px solid #ddd;padding-bottom:10px}.top span{font-weight:400;font-size:13px;color:#555}"),
    scale=2, notes="正解は2件だけ。negatives を何件拾ってしまうかを見る")

# ---------------------------------------------------------------- 23 notifications over desktop
def notif(app, title, body):
    return f"<div class='nt'><div class='app'>{N(app, 'アプリ名')}</div><div class='t'>{title}</div><div>{body}</div></div>"
add("23_notifications", "デスクトップの通知バナー", 900, doc(f"""
<div class="desk">{notif("メッセージ", P("person", "高橋 美咲"), f"明日の打ち合わせ、{P('organization', 'ABCテクノ', '略称')}の件で15分早めに来られますか？")}
{notif("メール", "請求書送付のご案内", f"{P('organization', '株式会社ひまわり堂')} {P('person', '吉田 真由美')}様より")}
{notif("カレンダー", N("10分後：【定例】", "予定名"), f"場所：{P('address', '品川区大崎1-11-2 ゲートシティ大崎 18F', '都道府県なし')}")}</div>""",
    900, bg="#4a6fa5", size=13, css=".desk{padding:30px;min-height:420px;background:linear-gradient(160deg,#5b86c4,#2f4f7f);display:flex;flex-direction:column;align-items:flex-end;gap:10px}.nt{width:380px;background:rgba(245,245,245,.92);border-radius:14px;padding:10px 14px}.app{font-size:11px;color:#666}.t{font-weight:700}"),
    scale=2, notes="背景がグラデーション、半透明のバナー")

# ---------------------------------------------------------------- 24 long scroll list
pref = [("東京都", "新宿区西新宿"), ("神奈川県", "川崎市中原区小杉町"), ("大阪府", "堺市北区中百舌鳥町"), ("愛知県", "名古屋市中村区名駅"),
        ("福岡県", "北九州市小倉北区京町"), ("北海道", "旭川市宮下通"), ("京都府", "京都市下京区四条通"), ("広島県", "広島市中区紙屋町")]
fam2 = fam + ["佐藤", "鈴木", "田中", "伊藤", "渡辺", "中村", "小林", "加藤", "吉田", "山田", "松本", "井口"]
rows = ""
for i in range(1, 121):
    nm = R.choice(fam2) + " " + R.choice(giv)
    p, c = R.choice(pref)
    ad = f"{p}{c}{R.randint(1, 9)}-{R.randint(1, 30)}-{R.randint(1, 20)}"
    ph = f"0{R.choice(['80', '90', '70'])}-{R.randint(1000, 9999)}-{R.randint(1000, 9999)}"
    rows += f"<tr><td>{N(f'M{10000 + i}', '会員番号（今回は対象外）')}</td><td>{P('person', nm)}</td><td>{P('phone', ph)}</td><td>{P('address', ad)}</td><td>{N(R.choice(['一般', 'ゴールド', '一般', '退会']), '区分')}</td></tr>"
add("24_long_member_list", "縦に長い会員一覧（スクロール撮影を想定・120行）", 900, doc(f"""
<div class="h">{N("会員一覧（120件）", "見出し")}</div><table><tr>{''.join(f'<th>{N(h, "列見出し")}</th>' for h in ["会員番号", "氏名", "電話番号", "住所", "区分"])}</tr>{rows}</table>""",
    900, size=13, css=".h{padding:10px 14px;font-weight:700}table{border-collapse:collapse;width:100%}th{background:#f3f4f6;text-align:left;position:static}th,td{padding:5px 10px;border-bottom:1px solid #e5e7eb;white-space:nowrap}"),
    notes="縦に長い1枚（スクロール撮影でつないだ結果を想定）。会員番号は今回 negatives 扱い（辞書の正規表現を試すなら custom に読み替える）")

# ---------------------------------------------------------------- 25 contract
add("25_contract_pdf_like", "契約書（PDF風・明朝体・甲乙）", 820, doc(f"""
<div class="pg"><div class="t">{N("業務委託契約書", "見出し")}</div>
<p>{P("organization", "株式会社エックスコープ", "")}（以下「甲」という。）と{P("person", "森下 亮", "個人事業主")}（以下「乙」という。）は、
{N("次のとおり業務委託契約（以下「本契約」という。）を締結する。", "定型文")}</p>
<p>{N("第1条（目的）", "条項見出し")}　甲は乙に対し、業務プロセス改善に関する助言業務を委託し、乙はこれを受託する。</p>
<p>{N("第2条（委託料）", "条項見出し")}　{N("委託料は月額金500,000円（消費税別）とする。", "金額")}</p>
<div class="sign"><div>甲　{P("address", "東京都千代田区内神田二丁目15番9号", "漢数字")}<br>　　{P("organization", "株式会社エックスコープ")}<br>
　　{N("代表取締役", "役職")}　{P("person", "長尾 正人")}</div>
<div>乙　{P("address", "東京都調布市布田4-22-1-305", "部屋番号つき")}<br>　　{P("person", "森下 亮")}</div></div></div>""",
    820, bg="#e9e9e9", font="'Noto Serif CJK JP', serif", size=14, css=".pg{margin:24px;background:#fff;padding:44px 52px;box-shadow:0 1px 4px rgba(0,0,0,.2)}.t{text-align:center;font-size:22px;margin-bottom:20px}.sign{display:flex;gap:40px;margin-top:30px;font-size:13px}"),
    scale=2)
