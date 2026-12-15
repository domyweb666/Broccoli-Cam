# 花椰菜相機：檢查定稿文案，不連 Apple。
# 查：字數（以字元算）、注音符號和後台不收的符號（上架後會被吃掉）、關鍵字逗號後的空格、
#     關鍵字跟名稱／副標重複的詞（白占字數）、關鍵字自己重複、審查備註有沒有超過 4000 bytes。
# 讀的檔案跟 asc_push.py 一樣：04-metadata.md、05-素材文案.md、04-英國英文.md，另外看 審查備註.md。
# 用法：python -I .aso/check_metadata.py（有問題時結束碼是 1）
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from asc_api import LIMITS, LOCALES, NOTES_MAX_BYTES, VERSION, CopyMissing, copy_problems, load_copy, md_blocks  # noqa: E402

sys.stdout.reconfigure(encoding="utf-8")


def overlap(fields):
    kws = [k.strip() for k in (fields.get("keywords") or "").split(",") if k.strip()]
    head = f"{fields.get('name') or ''} {fields.get('subtitle') or ''}".lower()
    words = set(re.findall(r"[a-z0-9']+", head))
    dup_in_title = [k for k in kws if k.lower() in words or (not k.isascii() and k.lower() in head)]
    seen, dup_self = set(), []
    for k in kws:
        if k.lower() in seen:
            dup_self.append(k)
        seen.add(k.lower())
    return kws, dup_in_title, dup_self


def main():
    copy, src, missing = load_copy(VERSION)
    for loc in LOCALES:
        print(f"\n== {loc}")
        for k, limit in LIMITS.items():
            v = copy[loc].get(k)
            if v is None:
                continue
            flag = "OK" if len(v) <= limit else "超過！"
            print(f"  {k:16} {len(v):4}/{limit:<4} {flag}  ← {src.get((loc, k))}")
        kws, in_title, dup = overlap(copy[loc])
        if kws:
            print(f"  關鍵字 {len(kws)} 個；已經在名稱／副標裡的：{'、'.join(in_title) or '無'}；重複的：{'、'.join(dup) or '無'}")
        for k in ("supportUrl", "marketingUrl", "privacyPolicyUrl"):
            print(f"  {k:16} {copy[loc].get(k) or '（.aso 裡沒寫）'}")
    for m in missing:
        print(f"  缺：{m}")
    problems = copy_problems(copy)
    try:
        found = md_blocks("審查備註.md")
        if found:
            size = len(found[0][1].encode("utf-8"))
            print(f"\n審查備註：{len(found[0][1])} 字、{size}/{NOTES_MAX_BYTES} bytes {'OK' if size <= NOTES_MAX_BYTES else '超過！'}")
            if size > NOTES_MAX_BYTES:
                problems.append(f"審查備註超過 {NOTES_MAX_BYTES} bytes")
        else:
            print("\n審查備註.md 裡沒有沒標語言的程式碼區塊")
    except CopyMissing as e:
        print(f"\n{e}")
    print()
    for p in problems:
        print(f"!! {p}")
    if problems:
        sys.exit(1)
    print("沒發現問題。" if not missing else "沒發現格式問題，但還有缺的欄位（上面「缺」那幾行）。")


if __name__ == "__main__":
    main()
