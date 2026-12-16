# 花椰菜相機：檢查 ASO 文案草稿（不連 Apple）。照豆鍵的 check_metadata.py、check_copy.py 改的。
# 查：名稱／副標／關鍵字候選的字數（以字元算）、三欄重複的詞、關鍵字含名稱副標的詞、類別已有的詞、
#     逗號後的空格、注音符號和後台不收的符號；截圖說明文字長度；描述、宣傳文字字數；審查備註 bytes。
# 用法：python -I .aso/check_copy.py
# 名稱副標還沒定（閘門 3），候選寫在下面 SETS；04-metadata.md 改候選就改這裡再跑。
# 定稿寫進 04 的程式碼區塊之後，用另一個子代理的 check_metadata.py 檢查要送進後台的那一份。
import re
import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
HERE = Path(__file__).resolve().parent
LIMITS = {"name": 30, "subtitle": 30, "keywords": 100}
BOPOMOFO = re.compile(r"[㄀-ㄯㆠ-ㆿˇˋˊ˙]")
BANNED = re.compile(r"[▌⌄]")
CJK = re.compile(r"[一-鿿]")

# 主要類別「照片和影片」、次要「生產力工具」：這些字類別已經有了，關鍵字不用再放（2-2）
CATEGORY_WORDS = {"zh": ["照片", "影片", "生產力", "工具"], "en": ["photo", "video", "productivity"]}

# 2026-12-16 改成「新手拍短影音」定位。名稱有「拍」、副標 S1 有「唸」，所以關鍵字不放自拍、拍攝、唸稿（會被算成含名稱副標的字）
KW_A = "自動,字幕,口播,提詞器,讀稿機,講稿,提字機,台詞,跟讀,聲控,語音,錄影,剪輯,降噪,SRT,停頓,重講,剪掉,腳本,演講,麥克風,遙控,念稿,鏡頭,短片"
# 配 S2（副標已有自動、字幕、重講、剪掉）：補 S1 講的緊張、聆聽、補錄
KW_B = "口播,提詞器,讀稿機,講稿,提字機,台詞,跟讀,聲控,語音,錄影,剪輯,降噪,SRT,停頓,腳本,演講,麥克風,遙控,念稿,鏡頭,短片,緊張,聆聽,補錄"
# 配 N2（名稱沒有提詞機）：提詞機放這裡，拿掉提字機
KW_C = "提詞機,自動,字幕,口播,提詞器,讀稿機,講稿,台詞,跟讀,聲控,語音,錄影,剪輯,降噪,SRT,停頓,重講,剪掉,腳本,演講,麥克風,遙控,念稿,鏡頭,短片"
# 英國英文：配 ES1（副標已有 short、videos、beginners）。autocue 是英國提詞機的品牌名，不放
KW_EN = "prompter,script,captions,subtitles,srt,speech,selfie,vlog,recorder,denoise,mic,mandarin,retake"
# 配 ES2（副標已有 auto、captions、retakes）：補 short、beginner
KW_EN2 = "prompter,script,subtitles,srt,short,beginner,speech,selfie,vlog,recorder,denoise,mic,mandarin"

N1 = ("花椰菜相機：新手拍短影音・提詞機", ["花椰菜", "相機", "新手", "拍", "短影音", "提詞機"])
N2 = ("花椰菜相機：新手拍短影音", ["花椰菜", "相機", "新手", "拍", "短影音"])
SF = ("看著提詞機唸、有人聽，錄壞了還能補錄", ["看著", "提詞機", "唸", "有人聽", "錄壞", "還能", "補錄"])
NF = ("花椰菜相機：新手拍短影音神器", ["花椰菜", "相機", "新手", "拍", "短影音", "神器"])
N3 = ("花椰菜相機 新手拍短影音・提詞機", ["花椰菜", "相機", "新手", "拍", "短影音", "提詞機"])
S1 = ("看字唸、有人聽，錄壞了還能補錄", ["看字", "唸", "有人聽", "錄壞", "還能", "補錄"])
S2 = ("自動字幕，唸錯重講一鍵剪掉", ["自動", "字幕", "唸錯", "重講", "一鍵", "剪掉"])
E1 = ("Broccoli Cam: Teleprompter", ["broccoli", "cam", "teleprompter"])
E2 = ("Broccoli Cam - Teleprompter", ["broccoli", "cam", "teleprompter"])
ES1 = ("Short videos for beginners", ["short", "videos", "for", "beginners"])
ES2 = ("Auto captions, easy retakes", ["auto", "captions", "easy", "retakes"])

SETS = {
    "定稿（2026-12-16 多米選）名稱自訂＋副標加提詞機＋A 組": ("zh", NF, SF, KW_A),
    "A（建議）N1＋S1": ("zh", N1, S1, KW_A),
    "B　N1＋S2": ("zh", N1, S2, KW_B),
    "C　N2＋S1（名稱沒有提詞機，提詞機放關鍵字）": ("zh", N2, S1, KW_C),
    "D　N3＋S1（N1 不用冒號的備案）": ("zh", N3, S1, KW_A),
    "英國英文 E1＋ES1（建議）": ("en", E1, ES1, KW_EN),
    "英國英文 E2＋ES1（不用冒號）": ("en", E2, ES1, KW_EN),
    "英國英文 E1＋ES2": ("en", E1, ES2, KW_EN2),
}

problems = []


def check_set(label, lang, name, sub, kw):
    print(f"\n== {label}")
    for field, text in (("name", name[0]), ("subtitle", sub[0]), ("keywords", kw)):
        n = len(text)
        ok = n <= LIMITS[field]
        print(f"  {field:9} {n:3}/{LIMITS[field]} {'OK' if ok else '超過！'}  {text}")
        if not ok:
            problems.append(f"{label} {field} 超過")
        bad = sorted(set(BOPOMOFO.findall(text)) | set(BANNED.findall(text)))
        if bad:
            problems.append(f"{label} {field} 有會被吃掉的符號：{''.join(bad)}")
    kws = kw.split(",")
    if any(k != k.strip() for k in kws):
        problems.append(f"{label} 關鍵字逗號旁邊有空格")
    seen = {}
    for field, words in (("名稱", name[1]), ("副標", sub[1]), ("關鍵字", kws), ("類別", CATEGORY_WORDS[lang])):
        for w in words:
            seen.setdefault(w.lower(), []).append(field)
    dups = {w: f for w, f in seen.items() if len(f) > 1}
    contains = sorted({(k, w) for k in kws for w in name[1] + sub[1] + CATEGORY_WORDS[lang]
                       if w.lower() in k.lower() and w.lower() != k.lower()})
    selfdup = sorted({k for k in kws if kws.count(k) > 1})
    print("  三欄（含類別）重複的詞：", dups or "無")
    print("  關鍵字含名稱／副標／類別的詞：", contains or "無")
    print("  關鍵字自己重複：", selfdup or "無")
    if dups or contains or selfdup:
        problems.append(f"{label} 有重複")
    if lang == "zh":
        chars = {}
        for field, text in (("名稱", name[0]), ("副標", sub[0]), ("關鍵字", kw)):
            for c in set(CJK.findall(text)):
                chars.setdefault(c, []).append(field)
        shared = {c: f for c, f in chars.items() if len(f) > 1}
        print("  （參考）不同欄位共用的單字：", "、".join(f"{c}({'/'.join(f)})" for c, f in sorted(shared.items())) or "無")


def plain_blocks(name):
    path = HERE / name
    if not path.exists():
        return None
    lines = path.read_text(encoding="utf-8").splitlines()
    heads, out, i = [], [], 0
    while i < len(lines):
        fence = re.match(r"^```(\S*)\s*$", lines[i])
        if fence:
            j = i + 1
            while j < len(lines) and not lines[j].startswith("```"):
                j += 1
            if not fence.group(1):
                out.append((" > ".join(h for _, h in heads), "\n".join(lines[i + 1:j]).strip()))
            i = j + 1
            continue
        m = re.match(r"^(#{1,6})\s+(.*\S)", lines[i])
        if m:
            heads = [(lv, h) for lv, h in heads if lv < len(m.group(1))] + [(len(m.group(1)), m.group(2))]
        i += 1
    return out


def first(blocks, keys):
    for head, body in blocks or []:
        if any(k in head for k in keys):
            return body
    return None


def check_text(label, text, limit):
    if text is None:
        print(f"{label}: 還沒寫")
        return
    bad = sorted(set(BOPOMOFO.findall(text)) | set(BANNED.findall(text)))
    ok = len(text) <= limit
    print(f"{label}: {len(text)}/{limit} {'OK' if ok else '超過！'}  會被吃掉的符號：{''.join(bad) or '無'}")
    if not ok or bad:
        problems.append(label)


def check_captions():
    path = HERE / "05-素材文案.md"
    if not path.exists():
        return
    rows = [r for r in path.read_text(encoding="utf-8").splitlines() if re.match(r"^\|\s*\d+\s*\|", r)]
    print("\n== 截圖說明文字（大標建議 10 字內、一句 24 字內，縮到 200 像素寬才讀得出來）")
    for r in rows:
        cols = [c.strip() for c in r.strip().strip("|").split("|")]
        if len(cols) < 5:
            continue
        no, title, line = cols[0], cols[3], cols[4]
        warn = []
        if len(title) > 10:
            warn.append("大標太長")
        if len(line) > 24:
            warn.append("一句太長")
        if re.search(r"免費|\$|NT|元|http|\.com", title + line):
            warn.append("有價格或網址（4+ 素材規則不准）")
        print(f"  {no:>2}｜{len(title):2} 字｜{title}｜{len(line):2} 字｜{line}  {'、'.join(warn)}")
        if warn:
            problems.append(f"截圖 {no}：{'、'.join(warn)}")


for label, (lang, name, sub, kw) in SETS.items():
    check_set(label, lang, name, sub, kw)
check_captions()
print()
zh = plain_blocks("05-素材文案.md")
check_text("繁中 描述", first(zh, ("描述",)), 4000)
check_text("繁中 宣傳文字", first(zh, ("推廣文字", "宣傳文字")), 170)
uk = plain_blocks("04-英國英文.md")
check_text("英國英文 描述", first(uk, ("描述", "Description")), 4000)
check_text("英國英文 宣傳文字", first(uk, ("推廣文字", "宣傳文字", "Promotional")), 170)
notes = plain_blocks("審查備註.md")
if notes:
    size = len(notes[0][1].encode("utf-8"))
    print(f"審查備註: {len(notes[0][1])} 字、{size}/4000 bytes {'OK' if size <= 4000 else '超過！'}")
    if size > 4000:
        problems.append("審查備註超過 4000 bytes")
else:
    print("審查備註: 還沒寫")
print()
for p in problems:
    print(f"!! {p}")
print("沒發現問題。" if not problems else f"共 {len(problems)} 個問題。")
sys.exit(1 if problems else 0)
