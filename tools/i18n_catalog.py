#!/usr/bin/env python3
"""翻譯表的雜事，雲端測試用。

  specs  <Localizable.xcstrings>            小數直接塞進句子的（%lf、%f）會顯示成 1.500000，有就結束碼 1
  pseudo <xcstrings…>                       加一份假英文：每句前後加 ⟦ ⟧，用來找沒翻到的畫面。只在雲端用，不要存進版控
  diff   <版控裡的> <剛抽出來的>            兩份的句子一不一樣，不一樣結束碼 1
"""
import json
import re
import sys


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    command, paths = sys.argv[1], sys.argv[2:]
    if command == "specs":
        bad = [k for k in load(paths[0])["strings"] if re.search(r"%(\d+\$)?(l?f|lg|g)", k)]
        for key in bad:
            print("::error::小數沒有先排成字：", key)
        return 1 if bad else 0
    if command == "pseudo":
        for path in paths:
            data = load(path)
            for key, entry in data["strings"].items():
                own = entry.get("localizations", {}).get(data["sourceLanguage"], {}).get("stringUnit", {}).get("value")
                entry.setdefault("localizations", {})["en"] = {
                    "stringUnit": {"state": "translated", "value": f"⟦{own or key}⟧"}}
            with open(path, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
            print(path, len(data["strings"]), "句")
        return 0
    if command == "diff":
        kept, fresh = (set(load(p)["strings"]) for p in paths)
        for key in sorted(fresh - kept):
            print("表裡少了：", key)
        for key in sorted(kept - fresh):
            print("程式裡沒有了：", key)
        return 1 if kept != fresh else 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
