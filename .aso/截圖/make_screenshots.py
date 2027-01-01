# 花椰菜相機商店展示圖：limrun 模擬器截圖（1206×2622）＋大標＋一句 → 6.9 吋與 6.3 吋兩組。
# 版型照豆鍵（E:\豆鍵\.aso\截圖\make_screenshots.py）：整組同一個漸層底；一行大標＋一句說明；手機放大、從底部出血；
# 要指給人看的那一塊放大跳出手機框。顏色換成花椰菜相機自己的：App icon 的花椰菜綠當底、奶油白大標和說明（App 主色 2026-12-24 從藕荷換成奶油白）。
# 用法：python -I .aso/截圖/make_screenshots.py
# 大標和一句從 .aso/05-素材文案.md 的截圖腳本表讀（「格」「大標」「一句」三欄），改字改那張表再重跑；
# 讀不到的格子用「（占位）」字樣，不會中斷。原圖放 .aso/截圖/raw/，檔名照格號 1.png～10.png。
# 輸出：out/6.9/（1320×2868）、out/6.3/（1206×2622），檔名 01.jpg～10.jpg（asc_screenshots.py 照檔名排順序）；
# 總覽和搜尋結果預覽放 out/ 最上層，不會被上傳。
import re
import shutil
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

sys.stdout.reconfigure(encoding="utf-8")
HERE = Path(__file__).parent
ROOT = HERE.parent.parent
RAW = HERE / "raw"
OUT = HERE / "out-1.0"  # out/ 是 1.2 的成品（.aso/hippo/截圖/make_screenshots.py 做的），不要蓋掉
COPY = HERE.parent / "05-素材文案.md"
ICON = ROOT / "BroccoliCam/Assets.xcassets/AppIcon.appiconset/icon.png"
FONT = r"C:\Windows\Fonts\NotoSansTC-VF.ttf"
SIZES = {"6.3": (1206, 2622), "6.9": (1320, 2868)}
APP_NAME = "花椰菜相機"

# 花椰菜綠（icon 的 #2F8A38）往上壓深
BG_TOP, BG_BOTTOM = (16, 52, 22), (47, 138, 56)
CREAM = (248, 234, 210)   # 大標：icon 的米白
SUBLINE = (232, 222, 200) # 一句：跟大標同一個奶油白，壓暗一點分出主次（2026-12-25，App 主色從藕荷換成奶油白，原本是粉色）
ACCENT = (248, 234, 210)  # App 的主色 Theme.accent，奶油白
BEZEL = (10, 22, 12)      # 手機邊框
SHADOW = (0, 16, 4)

# 每格的版面。pops：把原圖裡的一塊放大跳出手機框 [(x0, y0, x1, y1, 倍率, 圓角)]，座標是原圖（1206 寬）像素。
# top：手機上緣（1206 寬時的 y），不寫就接在字下面。
# note：畫面在講後製功能的格子，要註明之後得買（審核準則 2.3.2）。不寫「免費」和售價。
LAYOUT = {
    1: dict(hero=True),
    3: dict(pops=[], note=True),
    6: dict(note=True),
    7: dict(note=True),
    8: dict(note=True),
}
NOTE = "後製功能，先送 3 支，之後買斷"


def read_copy():
    """{格號: (大標, 一句)}，從 05 的截圖腳本表讀。"""
    found = {}
    if not COPY.exists():
        return found
    header = None
    for line in COPY.read_text(encoding="utf-8").splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if line.startswith("|") and "格" in cells and "大標" in cells and "一句" in cells:
            header = cells
            continue
        if header is None:
            continue
        if not line.startswith("|"):
            header = None
            continue
        if len(cells) != len(header) or not re.fullmatch(r"\d+", cells[header.index("格")]):
            continue
        n = int(cells[header.index("格")])
        found[n] = (cells[header.index("大標")], cells[header.index("一句")])
    return found


def font(size, weight=900):
    f = ImageFont.truetype(FONT, int(size))
    f.set_variation_by_axes([weight])
    return f


def fit(d, text, size, max_w, weight=900):
    """字太長就縮到放得下。"""
    f = font(size, weight)
    while d.textlength(text, font=f) > max_w and size > 20:
        size -= 2
        f = font(size, weight)
    return f


def center(d, w, y, text, f, fill):
    d.text(((w - d.textlength(text, font=f)) / 2, y), text, font=f, fill=fill)


def split_line(text):
    """一句太長時從中間附近的標點切成兩行（標點留在上一行尾巴就拿掉）。"""
    marks = [i for i, c in enumerate(text) if c in "，；、：。"]
    if not marks:
        mid = len(text) // 2
        return [text[:mid], text[mid:]]
    i = min(marks, key=lambda m: abs(m - len(text) / 2))
    return [text[:i], text[i + 1:]]


def gradient(size):
    w, h = size
    col = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / (h - 1)
        col.putpixel((0, y), tuple(int(a + (b - a) * t) for a, b in zip(BG_TOP, BG_BOTTOM)))
    return col.resize(size)


def mask(size, radius):
    ss = 3
    m = Image.new("L", (size[0] * ss, size[1] * ss), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size[0] * ss - 1, size[1] * ss - 1], radius * ss, fill=255)
    return m.resize(size, Image.LANCZOS)


def shadow(im, box, radius, blur, alpha=130, dy=18):
    sh = Image.new("RGBA", im.size, (0, 0, 0, 0))
    x0, y0, x1, y1 = box
    ImageDraw.Draw(sh).rounded_rectangle([x0, y0 + dy, x1, y1 + dy], radius, fill=(*SHADOW, alpha))
    return Image.alpha_composite(im.convert("RGBA"), sh.filter(ImageFilter.GaussianBlur(blur))).convert("RGB")


def compose(size, raw, title, sub, top=None, pops=None, hero=False, note=False):
    w, h = size
    k = w / 1206
    im = gradient(size)
    d = ImageDraw.Draw(im)
    phone_w = 1000
    y = 96 * k
    if hero:
        # 第 1 張：圖示＋名字一行，再接大標
        icon = Image.open(ICON).convert("RGB").resize((int(96 * k),) * 2, Image.LANCZOS)
        fn = font(58 * k, 800)
        tw = d.textlength(APP_NAME, font=fn)
        x0 = (w - (icon.width + 22 * k + tw)) / 2
        im.paste(icon, (int(x0), int(y)), mask(icon.size, int(22 * k)))
        d.text((x0 + icon.width + 22 * k, y + (icon.height - fn.size * 1.45) / 2), APP_NAME, font=fn, fill=CREAM)
        y += icon.height + 40 * k
    ft = fit(d, title, 138 * k, w * 0.9)
    center(d, w, y, title, ft, CREAM)
    y += ft.size * 1.25 + 30 * k
    fs = font(56 * k, 600)
    lines = [sub] if d.textlength(sub, font=fs) <= w * 0.9 else split_line(sub)
    for line in lines:
        center(d, w, y, line, fit(d, line, 56 * k, w * 0.9, 600), SUBLINE)
        y += 56 * k * 1.45
    if note:
        fn = font(38 * k, 600)
        tw, bh = d.textlength(NOTE, font=fn), 66 * k
        y += 14 * k
        d.rounded_rectangle([(w - tw) / 2 - 30 * k, y, (w + tw) / 2 + 30 * k, y + bh], bh / 2,
                            outline=SUBLINE, width=max(2, int(3 * k)))
        d.text((w / 2, y + bh / 2), NOTE, font=fn, fill=SUBLINE, anchor="mm")
        y += bh
    top = top or (y / k + 48)
    shot = Image.open(raw).convert("RGB")
    sc = phone_w * k / shot.width          # 手機畫面放大，底部出血
    pw, ph = int(shot.width * sc), int(shot.height * sc)
    x, y = (w - pw) // 2, int(top * k)
    r, b = int(92 * k * phone_w / 1000), int(18 * k)
    im = shadow(im, (x - b, y - b, x + pw + b, y + ph + b), r + b, int(w * 0.025))
    ImageDraw.Draw(im).rounded_rectangle([x - b, y - b, x + pw + b, y + ph + b], r + b, fill=BEZEL)
    im.paste(shot.resize((pw, ph), Image.LANCZOS), (x, y), mask((pw, ph), r))
    for x0, y0, x1, y1, zoom, rad in pops or []:
        # 重點那一塊放大，疊在原位置上，超出手機邊框
        piece = shot.crop((x0, y0, x1, y1))
        qw, qh = int(piece.width * sc * zoom), int(piece.height * sc * zoom)
        cx, cy = x + (x0 + x1) / 2 * sc, y + (y0 + y1) / 2 * sc
        qx = int(min(max(cx - qw / 2, 14 * k), w - qw - 14 * k))
        qy = int(min(cy - qh / 2, h - qh - 40 * k))
        qr = int(rad * sc * zoom)
        im = shadow(im, (qx, qy, qx + qw, qy + qh), qr, int(w * 0.022), alpha=120, dy=16)
        im.paste(piece.resize((qw, qh), Image.LANCZOS), (qx, qy), mask((qw, qh), qr))
    return im


def main():
    copy = read_copy()
    slots = sorted(int(p.stem) for p in RAW.glob("*.png") if p.stem.isdigit())
    if not slots:
        print("raw/ 裡沒有 1.png～10.png")
        return
    placeholders = []
    for label, size in SIZES.items():
        out_dir = OUT / label
        shutil.rmtree(out_dir, ignore_errors=True)
        out_dir.mkdir(parents=True)
        for n in slots:
            title, sub = copy.get(n, (f"（占位）第 {n} 格大標", "（占位）說明文字"))
            if n not in copy and n not in placeholders:
                placeholders.append(n)
            im = compose(size, RAW / f"{n}.png", title, sub, **LAYOUT.get(n, {}))
            im.save(out_dir / f"{n:02d}.jpg", quality=92)
    # 總覽給人看；搜尋結果預覽給 5 秒測試用（前三張縮到約 200 寬）
    W = 400
    H = int(W * 2622 / 1206)
    cols = 5
    rows = (len(slots) + cols - 1) // cols
    sheet = Image.new("RGB", (W * cols + 12 * (cols - 1), H * rows + 12 * (rows - 1)), (245, 245, 245))
    for i, n in enumerate(slots):
        im = Image.open(OUT / "6.3" / f"{n:02d}.jpg").resize((W, H), Image.LANCZOS)
        sheet.paste(im, ((i % cols) * (W + 12), (i // cols) * (H + 12)))
    sheet.save(OUT / "總覽（不用上傳）.jpg", quality=88)
    tw, th, gap = 200, int(200 * 2622 / 1206), 12
    pre = Image.new("RGB", (tw * 3 + gap * 4, th + gap * 2), "#FFFFFF")
    for i, n in enumerate(slots[:3]):
        pre.paste(Image.open(OUT / "6.3" / f"{n:02d}.jpg").resize((tw, th), Image.LANCZOS), (gap + i * (tw + gap), gap))
    pre.save(OUT / "搜尋結果預覽（不用上傳）.jpg", quality=90)
    print("完成", len(slots), "張 ×", len(SIZES), "種尺寸")
    if placeholders:
        print("占位字的格：", placeholders)


if __name__ == "__main__":
    main()
