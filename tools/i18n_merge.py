#!/usr/bin/env python3
"""檢查譯文、合進翻譯表。

  python tools/i18n_merge.py check <語言> <句子檔.json> <譯文.json>     譯文有沒有漏、%@ %lld 對不對、還有沒有中文
  python tools/i18n_merge.py merge <語言> <表.xcstrings> <譯文.json…>   合進去

譯文檔是 {鑰匙: 譯文}。單複數不一樣的寫 {"one": "%lld part", "other": "%lld parts"}，只限整句剛好一個 %lld、沒有別的 %。
換順序用 %1$@ %2$lld；一用就要全部都編號。
"""
import json
import re
import sys

SPEC = re.compile(r"%(?:(\d+)\$)?(lld|@)|%%|%")
CJK = re.compile(r"[\u3000-\u303f\u3105-\u312f\u3400-\u9fff\uff00-\uffef]")
KEEP = ("河馬相機",)


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def specs(text):
    """回傳 (依引數順序的型別, 問題)。"""
    plain, numbered = [], {}
    has_percent = bool(re.search(r"%%", text))
    for m in SPEC.finditer(text):
        if m.group(2) is None:
            if m.group(0) == "%":
                # 整句沒有插值的，百分號本來就只寫一個
                if re.search(r"%(?:\d+\$)?(?:lld|@)|%%", text.replace(m.group(0), "", 0)) and not has_percent:
                    return None, "單獨的 % 要寫成 %%"
            continue
        if m.group(1):
            numbered[int(m.group(1))] = m.group(2)
        else:
            plain.append(m.group(2))
    if plain and numbered:
        return None, "編號和沒編號的混在一起"
    if numbered:
        if sorted(numbered) != list(range(1, len(numbered) + 1)):
            return None, "編號跳號"
        return [numbered[i] for i in sorted(numbered)], ""
    return plain, ""


def problems(key, source, value):
    want, _ = specs(source)
    forms = value if isinstance(value, dict) else {"": value}
    if isinstance(value, dict):
        if set(value) != {"one", "other"}:
            return ["單複數要剛好 one 和 other"]
        if want != ["lld"]:
            return ["只有剛好一個 %lld 的句子能分單複數"]
    out = []
    for text in forms.values():
        if not isinstance(text, str) or (not text.strip() and source.strip()):
            out.append("空的")
            continue
        got, why = specs(text)
        if why:
            out.append(why)
        elif got != want:
            out.append(f"插值不對：要 {want}，是 {got}")
        if ("%%" in source) != ("%%" in text):
            out.append("%% 不一致")
        bare = text
        for word in KEEP:
            bare = bare.replace(word, "")
        if CJK.search(bare):
            out.append("還有中文或全形標點")
    return out


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    command, language = sys.argv[1:3]
    if command == "check":
        rows, done = load(sys.argv[3]), load(sys.argv[4])
        bad = 0
        for row in rows:
            key = row["key"]
            found = ["漏翻"] if key not in done else problems(key, row.get("zh", key), done[key])
            for why in found:
                bad += 1
                print(f"{why}：{key!r} → {done.get(key)!r}")
        for key in set(done) - {r["key"] for r in rows}:
            bad += 1
            print(f"多出來的鑰匙：{key!r}")
        print(f"{len(rows)} 句，{bad} 個問題")
        return 1 if bad else 0
    table = load(sys.argv[3])
    count = 0
    for path in sys.argv[4:]:
        for key, value in load(path).items():
            entry = table["strings"][key]
            unit = lambda text: {"stringUnit": {"state": "translated", "value": text}}
            entry.setdefault("localizations", {})[language] = (
                {"variations": {"plural": {k: unit(v) for k, v in value.items()}}} if isinstance(value, dict)
                else unit(value))
            count += 1
    with open(sys.argv[3], "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(table, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n")
    left = [k for k, v in table["strings"].items() if k.strip() and language not in v.get("localizations", {})]
    print(f"合進 {count} 句，還沒有譯文的 {len(left)} 句：{left[:30]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
