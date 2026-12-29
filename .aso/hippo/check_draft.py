# 河馬相機商店文案草稿的檢查，不連 Apple。
# 查：每欄字數有沒有超過、跟草稿字數表寫的一不一樣、關鍵字有沒有跟名稱副標類別重複、
#     描述和宣傳文字跟現有版本比改了哪幾行（收費那幾行一字不能動）、審查備註照表替換後的 bytes、截圖說明文字長度。
# 用法：python -I .aso/hippo/check_draft.py（有問題時結束碼是 1）
import difflib
import re
import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
HERE = Path(__file__).resolve().parent
ASO = HERE.parent
DRAFT = (HERE / "商店文案草稿.md").read_text(encoding="utf-8")
LIMITS = {"名稱": 30, "副標": 30, "關鍵字": 100, "宣傳文字": 170, "描述": 4000}
MONEY = re.compile(r"免費|送你|先送|買|付|訂閱|收錢|3 支|後製：|不會多算|原片照樣")
BANNED = ["開拍", "CapCut", "剪映", "VoiceScroll", "Cue", "TikTok", "Reels", "Shorts", "YouTube", "Instagram",
          "autocue", "Android", "花椰菜", "神器"]
problems = []


def bad(text):
    problems.append(text)


def block(text, heading):
    m = re.search(rf"^#+ [^\n]*{heading}[^\n]*\n.*?^```[a-z]*\n(.*?)\n```", text, re.S | re.M)
    if not m:
        sys.exit(f"找不到「{heading}」的區塊")
    return m.group(1).strip()


def table(heading):
    part = DRAFT.split(heading, 1)[1].split("\n#", 1)[0]
    rows = [[c.strip() for c in r.strip().strip("|").split("|")] for r in part.splitlines() if r.startswith("|")]
    return rows[2:]


def stated(label):
    m = re.search(rf"^\| {label} \| (\d+)／", DRAFT, re.M)
    return int(m.group(1)) if m else None


fields = {k: block(DRAFT, k) for k in LIMITS}
for k, limit in LIMITS.items():
    n = len(fields[k])
    print(f"{k:5} {n:4}/{limit}")
    if n > limit:
        bad(f"{k} 超過")
    if stated(k) != n:
        bad(f"字數表的「{k}」寫 {stated(k)}，實際 {n}")
    hit = [w for w in BANNED if w.lower() in fields[k].lower()]
    if hit:
        bad(f"{k} 有不能用的字：{hit}")
for k in ("名稱", "副標"):
    if re.search(r"免費|買|\$|NT|元", fields[k]):
        bad(f"{k} 有價格字樣")

kws = fields["關鍵字"].split(",")
head = fields["名稱"] + fields["副標"]
dup = [k for k in kws if k in head or kws.count(k) > 1 or k != k.strip()
       or any(c in k for c in ("照片", "影片", "生產力", "工具"))]
print(f"關鍵字 {len(kws)} 個，重複的：{dup or '無'}")
if dup:
    bad(f"關鍵字重複：{dup}")

old05 = (ASO / "05-素材文案.md").read_text(encoding="utf-8")
for k in ("描述", "宣傳文字"):
    old, new = block(old05, k), fields[k]
    if k == "宣傳文字":  # 收費那半句
        tail = old[old.index("下載免費"):]
        print("宣傳文字收費那句一字沒動：", new.endswith(tail))
        if not new.endswith(tail):
            bad("宣傳文字的收費說法被改了")
    print(f"\n{k}改過的行：")
    for line in difflib.unified_diff(old.splitlines(), new.splitlines(), lineterm="", n=0):
        if line.startswith(("---", "+++", "@@")):
            continue
        print(" ", line)
        if k == "描述" and MONEY.search(line):
            bad(f"描述動到收費說法：{line}")

notes = block((ASO / "審查備註.md").read_text(encoding="utf-8"), "審查備註")
for row in table("## 六、審查備註"):
    before, after = (c.strip("`") for c in row[1:3])
    if after in notes:  # 已經換進審查備註
        continue
    if notes.count(before) != 1:
        bad(f"審查備註原句對不到：{before}")
    notes = notes.replace(before, after)
size = len(notes.encode("utf-8"))
print(f"\n審查備註換完 {size}/4000 bytes；還有舊名字的地方：{re.findall(r'.{0,24}(?:花椰菜|roccoli).{0,24}', notes)}")
if size > 4000:
    bad("審查備註超過 4000 bytes")
if stated("審查備註") != size:
    bad(f"字數表的審查備註寫 {stated('審查備註')}，實際 {size}")

print("\n截圖說明文字（大標 10 字內、一句 24 字內）")
for no, title, line, *_ in table("## 七、截圖文字"):
    print(f"  {no:>2} {len(title):2} {title}｜{len(line):2} {line}")
    if len(title) > 10 or len(line) > 24 or re.search(r"免費|\$|NT|元|http|\.com|花椰菜", title + line):
        bad(f"截圖 {no} 的字要改")

print()
for p in problems:
    print("!!", p)
print("沒發現問題。" if not problems else f"共 {len(problems)} 個問題。")
sys.exit(1 if problems else 0)
