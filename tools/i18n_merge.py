#!/usr/bin/env python3
"""檢查譯文、合進翻譯表。

  python tools/i18n_merge.py check <語言> <句子檔.json 或 表.xcstrings> <譯文.json…>   譯文有沒有漏、%@ %lld 對不對、還有沒有中文
  python tools/i18n_merge.py merge <語言> <表.xcstrings> <譯文.json…>                  合進去，別的語言和中文都不動

譯文檔有兩種：
  {鑰匙: 譯文}
  [{"key": 鑰匙, "zh": 代號鑰匙才要, "en": …, "ja": …, "ko": …}]   新句子，表裡沒有的鑰匙會加進去；三種語言各跑一次
單複數不一樣的寫 {"one": "%lld part", "other": "%lld parts"}，只限整句剛好一個 %lld、沒有別的 %。日文、韓文不分，寫一個字串就好。
換順序用 %1$@ %2$lld；一用就要全部都編號。
日文可以有漢字和全形標點，只擋中文逗號、注音、中文才有的字；英文、韓文不准有漢字和全形標點。
"""
import json
import re
import sys

SPEC = re.compile(r"%(?:(\d+)\$)?(lld|@)|%%|%")
CJK = re.compile(r"[\u3000-\u303f\u3105-\u312f\u3400-\u9fff\uff00-\uffef]")
# 中文這樣寫、日文不這樣寫的字。跟 JapaneseKoreanContentTests 同一份。
NOT_JAPANESE = re.compile("[，\u3105-\u312f來們傳價兩區單嗎國圍圓壞學實寫專對幫應擔擴攝數會條樣橫檔權氣沒淺滿為燈燒獨產畫當疊發禪經綠繼聲腦與舊處"
                          "號螢裝覽觀說譯讀變讓輯轉這還邊錄錢錯關隱雙靜顆顯體麥麼黃點你您她呢吧啦喔哪誰歡樂藝濟廣鐵龍齊齒醫藥圖歲]")
KEEP = ("河馬相機", "花椰菜相機")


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


def rows_of(path):
    """句子檔（一句一筆）或整張翻譯表，都讀成 [{"key", "zh"}]。"""
    data = load(path)
    if isinstance(data, list):
        return data
    own = data["sourceLanguage"]
    rows = []
    for key, entry in data["strings"].items():
        unit = entry.get("localizations", {}).get(own, {}).get("stringUnit", {})
        # state 是 new 的只是系統把鑰匙抄一份，插值會多編號，照鑰匙就好。
        rows.append({"key": key, "zh": key if unit.get("state") == "new" else unit.get("value", key)})
    return rows


def translations(path, language):
    """{鑰匙: 譯文}，和新句子那幾筆 {鑰匙: 整筆}。"""
    data = load(path)
    if isinstance(data, dict):
        return data, {}
    return {row["key"]: row[language] for row in data}, {row["key"]: row for row in data}


def problems(key, source, value, language="en"):
    want, _ = specs(source)
    forms = value if isinstance(value, dict) else {"": value}
    if isinstance(value, dict):
        if language in ("ja", "ko"):
            if set(value) != {"other"}:
                return ["日文、韓文不分單複數，只能有 other"]
        elif set(value) != {"one", "other"}:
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
        if language == "ja":
            left = sorted(set(NOT_JAPANESE.findall(bare)))
            if left:
                out.append(f"不是日文的寫法 {''.join(left)}")
        elif CJK.search(bare):
            out.append("還有中文或全形標點")
    return out


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    command, language = sys.argv[1:3]
    if command == "check":
        rows, done = rows_of(sys.argv[3]), {}
        for path in sys.argv[4:]:
            texts, added = translations(path, language)
            done.update(texts)
            known = {r["key"] for r in rows}
            rows += [row for key, row in added.items() if key not in known]
        # 只有符號、不用翻的（「—」「%lld%%」）整張表對的時候不算漏翻。
        rows = [r for r in rows if r["key"] in done or re.search(r"[\u3400-\u9fff]", r.get("zh", r["key"]))]
        bad = 0
        for row in rows:
            key = row["key"]
            found = ["漏翻"] if key not in done else problems(key, row.get("zh", key), done[key], language)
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
        texts, added = translations(path, language)
        for key, value in texts.items():
            unit = lambda text: {"stringUnit": {"state": "translated", "value": text}}
            if key not in table["strings"]:
                if key not in added:
                    raise SystemExit(f"表裡沒有這把鑰匙：{key}")
                # 有代號的中文不在鑰匙裡，要另外寫。
                zh = added[key].get("zh")
                table["strings"][key] = {"extractionState": "manual", "localizations": {
                    table["sourceLanguage"]: unit(zh)}} if zh else {}
            entry = table["strings"][key]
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
