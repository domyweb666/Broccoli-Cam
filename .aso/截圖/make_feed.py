# 把一段直式人像影片做成灌進 limrun 相機的 1920×1080 影片（lim ios camera play）。
# limrun 的假相機固定給橫的 1920×1080 影格；模擬器版 App 設 debugCameraTurn=90 會把影格順時針轉 90 度變直的，
# 所以這裡先把直式畫面逆時針轉 90 度。人往下移 530 像素（1080×1920 時），頭才會落在主畫面的頭像框裡；
# 上面空出來的地方補牆的顏色（WALL），接縫往上淡出 80 像素。換了人、換了房間，改 WALL 和 SHIFT 再看一次頭像框。
# 用法：python -I .aso/截圖/make_feed.py [直式影片] [輸出]
#   預設讀 E:\花椰菜相機\上架素材\鏡頭人像\原始直式.mp4（沒有就讀占位的 原始直式_占位_聆聽者b.mp4），
#   輸出 E:\花椰菜相機\上架素材\鏡頭人像\feed.mp4。需要 ffmpeg、Pillow。
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

FOLDER = Path(r"E:\花椰菜相機\上架素材\鏡頭人像")
SHIFT = 530          # 1080×1920 時人往下移幾像素（要是偶數）
FADE = 80            # 接縫淡出幾像素
WALL = "0xAA9298"    # 補上去的牆色（占位影片的牆）

src = Path(sys.argv[1]) if len(sys.argv) > 1 else next(
    (p for p in (FOLDER / "原始直式.mp4", FOLDER / "原始直式_占位_聆聽者b.mp4") if p.exists()), None)
out = Path(sys.argv[2]) if len(sys.argv) > 2 else FOLDER / "feed.mp4"
if src is None or not src.exists():
    sys.exit("找不到直式影片")
keep = 1920 - SHIFT
with tempfile.TemporaryDirectory() as tmp:
    mask = Path(tmp) / "mask.png"
    m = Image.new("L", (1080, keep), 255)
    px = m.load()
    for y in range(FADE):
        for x in range(1080):
            px[x, y] = int(255 * y / FADE)
    m.save(mask)
    graph = (f"[0:v]fps=30,scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920,setsar=1,"
             f"crop=1080:{keep}:0:0,format=rgba[fg];[1:v]format=gray[m];[fg][m]alphamerge[fga];"
             f"[2:v][fga]overlay=0:{SHIFT}:shortest=1,transpose=2,format=yuv420p[out]")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(src), "-loop", "1", "-i", str(mask),
                    "-f", "lavfi", "-i", f"color=c={WALL}:s=1080x1920:r=30", "-filter_complex", graph,
                    "-map", "[out]", "-an", "-c:v", "libx264", "-preset", "veryfast", "-crf", "26", str(out)],
                   check=True)
print("完成", out)
