#!/usr/bin/env python3
"""找出還寫死、換語言時不會跟著換的中文。

用法：python tools/i18n_check.py [檔案或資料夾…]   有漏就印出來、結束碼 1。--count 只印每個檔幾處。

算過關的：
- L("…")；SwiftUI 直接寫字的（Text("…")、Button("…")，整個參數只有字或「條件 ? 字 : 字」）
- 紀錄（log、onLog、print…）：給多米查問題用，不翻
- 同一行有「// i18n: 理由」，或在「// i18n-off: 理由」到「// i18n-on」中間：存檔的值、比對用的字、除錯字
- SKIP 裡的檔案：示範資料和除錯畫面
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {"DemoProject.swift", "CaptionProbe.swift", "DebugOverlayView.swift"}
CJK = re.compile(r"[\u3105-\u312f\u3400-\u9fff]")
LOGS = {"log", "onLog", "print", "NSLog", "debugPrint", "fatalError", "preconditionFailure", "assertionFailure",
        "assert", "precondition", "notice", "debug"}
SWIFTUI = {"Text", "Button", "Label", "Toggle", "Picker", "TextField", "SecureField", "Section", "Menu", "Link",
           "LabeledContent", "Stepper", "Slider", "DatePicker", "ProgressView", "GroupBox", "DisclosureGroup",
           "ContentUnavailableView", "ShareLink", "NavigationLink", "ControlGroup", "navigationTitle", "alert",
           "confirmationDialog", "accessibilityLabel", "accessibilityHint", "accessibilityValue",
           "accessibilityAction", "help", "LocalizedStringKey", "LocalizedStringResource"}


class Frame:
    def __init__(self, kind, name=""):
        self.kind, self.name, self.plus, self.pending = kind, name, False, []


def scan(src):
    """回傳 [(行, 字, 過不過關)]。"""
    found, i, n = [], 0, len(src)
    frames = [Frame("top")]
    prev, word, off = "", "", False
    line_ok = {k for k, l in enumerate(src.split("\n"), 1) if re.search(r"//\s*i18n:\s*\S", l)}

    def line_at(p):
        return src.count("\n", 0, p) + 1

    def close_arg(frame):
        for item in frame.pending:
            if frame.plus:
                item[2] = False
        frame.pending, frame.plus = [], False

    def text(p, hashes):
        """讀一段字串，p 在開頭的引號上。回傳 (結尾位置, 字)。中間的 \\( ) 遞迴處理。"""
        triple = src.startswith('"""', p)
        quote = '"""' if triple else '"'
        p += len(quote)
        out = []
        escape = "\\" + "#" * hashes
        while p < n:
            if src.startswith(quote + "#" * hashes, p):
                return p + len(quote) + hashes, "".join(out)
            if src.startswith(escape, p):
                p += len(escape)
                if p < n and src[p] == "(":
                    p = walk(p + 1, Frame("(", "\\("))
                    out.append("%@")
                else:
                    p += 1
                continue
            out.append(src[p])
            p += 1
        return p, "".join(out)

    def walk(p, frame):
        nonlocal prev, word, off
        depth = len(frames)
        frames.append(frame)
        saved = (prev, word)
        prev, word = "(", ""
        while p < n:
            c = src[p]
            if src.startswith("//", p):
                e = src.find("\n", p)
                e = n if e < 0 else e
                note = src[p:e]
                if re.search(r"i18n-off:\s*\S", note):
                    off = True
                elif "i18n-on" in note:
                    off = False
                p = e
                continue
            if src.startswith("/*", p):
                e = src.find("*/", p)
                p = n if e < 0 else e + 2
                continue
            m = re.compile(r'(#*)"').match(src, p)
            if m:
                start, top = p, frames[-1]
                before = prev
                in_log = any(f.name in LOGS for f in frames)
                item = [line_at(start), "", True]
                found.append(item)
                p, value = text(m.end(1), len(m.group(1)))
                after = re.compile(r"\s*").match(src, p).end()
                nxt = src[after:after + 1]
                item[1] = value
                if CJK.search(value):
                    ok = off or in_log or item[0] in line_ok or line_at(p) in line_ok
                    if not ok and top.name == "L":
                        ok = before == "(" and nxt == ")"  # 逗號之後 before 也是 "("
                    elif not ok and top.name in SWIFTUI:
                        ok = before in "(?:" and nxt in "),:?"
                        if ok:
                            top.pending.append(item)
                    item[2] = ok
                prev, word = '"', ""
                continue
            m = re.compile(r"[A-Za-z_]\w*").match(src, p)
            if m:
                word, prev = m.group(0), "a"
                p = m.end()
                continue
            if c in "([{":
                frames.append(Frame(c, word if c == "(" and prev == "a" else ""))
                prev, word = "(", ""
            elif c in ")]}":
                top = frames.pop()
                close_arg(top)
                if len(frames) == depth:
                    prev, word = saved
                    return p + 1
                prev, word = ")", ""
            elif c == ",":
                close_arg(frames[-1])
                prev, word = "(", ""
            elif c == "+":
                frames[-1].plus = True
                prev, word = "+", ""
            elif not c.isspace():
                prev, word = c, ""
            p += 1
        return p

    walk(0, Frame("{"))
    return [tuple(x) for x in found if CJK.search(x[1])]


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    paths = []
    for base in args or [os.path.join(ROOT, "BroccoliCam")]:
        if os.path.isfile(base):
            paths.append(base)
        for folder, _, names in os.walk(base):
            paths += [os.path.join(folder, x) for x in names if x.endswith(".swift")]
    total = 0
    for path in sorted(paths):
        if os.path.basename(path) in SKIP:
            continue
        with open(path, encoding="utf-8") as f:
            bad = [(l, t) for l, t, ok in scan(f.read()) if not ok]
        total += len(bad)
        name = os.path.abspath(path).replace(ROOT + os.sep, "").replace("\\", "/")
        if "--count" in sys.argv:
            if bad:
                print(len(bad), name)
            continue
        for line, value in bad:
            print(f"{name}:{line}: {value[:60]!r}")
    print(f"寫死的中文：{total} 處")
    return 1 if total else 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
