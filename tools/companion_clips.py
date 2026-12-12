"""聆聽者短片的轉檔與檢查。

用法：
    python -I tools/companion_clips.py <原始影片資料夾> <定格圖.png> <輸出資料夾> [--fix-seam] [--person a] [--crf 22]

對資料夾裡每一支 companion_*.mp4：
  1. 裁成 9:16、縮到 720×1280、30 fps、刪音軌，輸出 H.264 MP4
  2. 比對第一幀、最後一幀和定格圖的 SSIM（接縫檢查）
  3. 抽 8 格排成一條，存成 <名稱>_frames.png 方便人眼看動作
--fix-seam：最後 0.2 秒淡回定格圖，讓尾幀和定格圖一致。
--person b：只處理 companion_b_*.mp4。三位聆聽者的定格圖不同，同一個資料夾要分三次跑。
--crf 24：壓縮率，預設 22，數字越大檔案越小。
「臉首vs尾」只比臉那一塊，毛衣紋理壓縮後每一格都有雜訊，整張的數字會被拉低，接縫看這一欄，0.96 以上算過。
動作起點太晚的片先用 tools/companion_trim.py 剪過，再拿剪好的當原始檔。

接縫平滑（已經轉好的片再處理一次）：
    python -I tools/companion_clips.py --smooth <輸入資料夾> <輸出資料夾> [--crf 22]
輸入資料夾要有 companion_*.mp4 和每一位的 companion_<人>_still.jpg，輸出同檔名。
  片尾：AI 產的片最後兩三格常常是人「硬跳」回定格姿勢（--fix-seam 的 0.2 秒淡化也一樣跳）。
        丟掉最後 3 格，前面一段用光流把人慢慢移回定格姿勢（不是疊影），最後補幾格定格圖。
  片頭：反應片第 1 格就開始動，前幾格用光流從定格姿勢慢慢放開，動作是加速出來的。
  移回去的格數照「離定格圖幾像素」和「這支片自己的動作速度」算，移動速度不超過片子本身常見的速度。
  驗收：最後 6 格、最前 3 格的臉部 SSIM 都要 0.95 以上，表格印處理前後的最低值。
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

W, H = 720, 1280
FPS = 30
SEAM_FADE = 0.2
# 臉部區域（720×1280 裡的 寬:高:x:y），三位聆聽者構圖一樣，共用一組。
FACE = "420:500:150:20"
VF_SQUARE = f"crop='min(iw,ih*9/16)':'min(ih,iw*16/9)',scale={W}:{H},fps={FPS},format=yuv420p"


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode != 0:
        raise SystemExit(f"[companion_clips] 指令失敗：{' '.join(map(str, cmd))}\n{r.stderr[-2000:]}")
    return r


def duration(path):
    r = run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)])
    return float(r.stdout.strip())


def ssim(a, b, crop=None):
    cut = f",crop={crop}" if crop else ""
    r = run(["ffmpeg", "-hide_banner", "-i", str(a), "-i", str(b), "-lavfi",
             f"[0]scale={W}:{H},format=gray{cut}[x];[1]scale={W}:{H},format=gray{cut}[y];[x][y]ssim",
             "-f", "null", "-"])
    m = re.search(r"All:([0-9.]+)", r.stderr)
    return float(m.group(1)) if m else float("nan")


def convert(src, dst, hub, fix_seam, crf):
    if not fix_seam:
        run(["ffmpeg", "-y", "-hide_banner", "-i", str(src), "-an", "-vf", VF_SQUARE,
             "-c:v", "libx264", "-crf", crf, "-preset", "slow", "-pix_fmt", "yuv420p",
             "-movflags", "+faststart", str(dst)])
        return
    length = duration(src)
    # 多留兩幀，讓最後一幀完全是定格圖（最後一幀的時間點比片長早 1/FPS）。
    offset = max(0.0, length - SEAM_FADE - 2.0 / FPS)
    run(["ffmpeg", "-y", "-hide_banner", "-i", str(src), "-loop", "1", "-t", str(SEAM_FADE + 0.1), "-i", str(hub),
         "-filter_complex",
         f"[0]{VF_SQUARE},settb=AVTB[a];[1]{VF_SQUARE},settb=AVTB[b];"
         f"[a][b]xfade=transition=fade:duration={SEAM_FADE}:offset={offset:.3f}[v]",
         "-map", "[v]", "-an", "-t", f"{length:.3f}", "-c:v", "libx264", "-crf", crf, "-preset", "slow",
         "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(dst)])


def frames_strip(clip, out_png, count=8):
    length = duration(clip)
    fps = count / length
    run(["ffmpeg", "-y", "-hide_banner", "-i", str(clip), "-vf",
         f"fps={fps:.4f},scale=180:320,tile={count}x1", "-frames:v", "1", str(out_png)])


# ---- 接縫平滑（--smooth）----

FW, FH, FX, FY = (int(v) for v in FACE.split(":"))
# 驗收：最後 TAIL_CHECK 格、最前 HEAD_CHECK 格的臉部 SSIM 都要到 SEAM_MIN。
SEAM_MIN = 0.95
TAIL_CHECK, HEAD_CHECK = 6, 3
# 處理時先留這麼多餘量；壓縮後量起來沒過，就換下一個更嚴的再做一次（片尾多補定格、片頭放慢）。
TARGETS = (0.955, 0.962, 0.97)
# 舊片尾巴硬跳的格數：倒數第 3 格開始離開原本的姿勢，最後一格是定格圖。
JUMP_FRAMES = 3
# 移回定格姿勢用幾格：最少 8 格（0.27 秒），最多 24 格（0.8 秒）。
TAIL_MIN, TAIL_MAX = 8, 24
# 片頭放開用幾格的上限。
HEAD_MAX = 16
# 最後補定格圖的上限格數。
HOLD_MAX = 6


def smoothstep(x):
    x = min(max(x, 0.0), 1.0)
    return x * x * (3 - 2 * x)


def decode_rgb(path):
    import numpy as np
    r = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-vf", f"scale={W}:{H}", "-pix_fmt", "rgb24",
                        "-f", "rawvideo", "-"], capture_output=True)
    if r.returncode != 0:
        raise SystemExit(f"[companion_clips] 讀不到 {path}：{r.stderr.decode('utf-8', 'replace')[-500:]}")
    return list(np.frombuffer(r.stdout, np.uint8).reshape(-1, H, W, 3))


def encode_rgb(frames, dst, crf):
    cmd = ["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS),
           "-i", "-", "-an", "-c:v", "libx264", "-crf", crf, "-preset", "slow", "-pix_fmt", "yuv420p",
           "-movflags", "+faststart", str(dst)]
    r = subprocess.run(cmd, input=b"".join(f.tobytes() for f in frames), capture_output=True)
    if r.returncode != 0:
        raise SystemExit(f"[companion_clips] 壓不了 {dst}：{r.stderr.decode('utf-8', 'replace')[-500:]}")


def face_gray(rgb):
    import cv2
    return cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)[FY:FY + FH, FX:FX + FW]


def ssim_gray(a, b):
    """和 ffmpeg 的 ssim 濾鏡同一套算法（4×4 方塊、8×8 視窗、步長 4），數字可以直接和舊表比。"""
    import numpy as np
    a, b = a.astype(np.float64), b.astype(np.float64)
    h, w = a.shape[0] // 4 * 4, a.shape[1] // 4 * 4
    a, b = a[:h, :w], b[:h, :w]

    def blocks(x):
        return x.reshape(h // 4, 4, w // 4, 4).sum(axis=(1, 3))

    def windows(x):
        return x[:-1, :-1] + x[1:, :-1] + x[:-1, 1:] + x[1:, 1:]

    s1, s2 = windows(blocks(a)), windows(blocks(b))
    ss, s12 = windows(blocks(a * a + b * b)), windows(blocks(a * b))
    c1, c2 = .01 * .01 * 255 * 255 * 64, .03 * .03 * 255 * 255 * 64 * 63
    var, cov = ss * 64 - s1 * s1 - s2 * s2, s12 * 64 - s1 * s2
    return float(np.mean((2 * s1 * s2 + c1) * (2 * cov + c2) / ((s1 * s1 + s2 * s2 + c1) * (var + c2))))


def flow(a, b):
    """a→b 的光流，單位是全解析度像素：a(p) 的東西在 b 的 p + flow(p)。半解析度算再放大。"""
    import cv2

    def prep(x):
        return cv2.GaussianBlur(cv2.resize(cv2.cvtColor(x, cv2.COLOR_RGB2GRAY), (W // 2, H // 2),
                                           interpolation=cv2.INTER_AREA), (0, 0), 1.0)

    f = cv2.calcOpticalFlowFarneback(prep(a), prep(b), None, 0.5, 5, 31, 5, 7, 1.5, 0)
    return cv2.resize(f, (W, H), interpolation=cv2.INTER_LINEAR) * 2


def face_shift(a, b):
    """兩格之間臉移動了幾像素（臉部區域光流的中位數）。"""
    import numpy as np
    f = flow(a, b)[FY:FY + FH, FX:FX + FW]
    return float(np.median(np.hypot(f[..., 0], f[..., 1])))


class Morpher:
    """把一格往定格圖移。a=0 是原格，a=1 就是定格圖；中間照光流移位再混合，不會有疊影。"""

    def __init__(self, still):
        import numpy as np
        self.still = still
        self.gx, self.gy = np.meshgrid(np.arange(W, dtype=np.float32), np.arange(H, dtype=np.float32))
        self.cache = {}

    def _warp(self, img, fl, t):
        import cv2
        return cv2.remap(img, self.gx + t * fl[..., 0], self.gy + t * fl[..., 1], cv2.INTER_LINEAR,
                         borderMode=cv2.BORDER_REPLICATE)

    def __call__(self, key, frame, a):
        import cv2
        if a <= 0:
            return frame
        if a >= 1:
            return self.still.copy()
        if key not in self.cache:
            # still(p) ≈ frame(p + to_frame(p))；frame(p) ≈ still(p + to_still(p))
            self.cache[key] = (flow(self.still, frame), flow(frame, self.still))
        to_frame, to_still = self.cache[key]
        moved = self._warp(frame, to_frame, a)
        back = self._warp(self.still, to_still, 1 - a)
        return cv2.addWeighted(moved, 1 - a, back, a, 0)


def smooth_tail(frames, morph, still_face, speed, target):
    """回傳 (新的格, 說明)。最後 6 格本來就夠像定格圖的不動。"""
    if min(ssim_gray(face_gray(f), still_face) for f in frames[-TAIL_CHECK:]) >= TARGETS[0]:
        return frames, "不動"
    body = frames[:len(frames) - JUMP_FRAMES]
    shift = face_shift(body[-1], morph.still)
    # smoothstep 最快的時候是平均速度的 1.5 倍，讓它不超過這支片自己常見的速度。
    span = int(min(TAIL_MAX, max(TAIL_MIN, -(-1.5 * shift // speed))))
    start = len(body) - span
    moved = [morph(start + k, body[start + k], smoothstep((k + 1) / span)) for k in range(span)]
    for hold in range(HOLD_MAX + 1):
        tail = moved + [morph.still.copy() for _ in range(hold)]
        if min(ssim_gray(face_gray(f), still_face) for f in tail[-TAIL_CHECK:]) >= target:
            break
    return body[:start] + tail, f"丟{JUMP_FRAMES}格、{span}格移回（離{shift:.0f}px）、補{hold}格"


def smooth_head(frames, morph, still_face, target):
    if min(ssim_gray(face_gray(f), still_face) for f in frames[:HEAD_CHECK]) >= TARGETS[0]:
        return frames, "不動"
    for span in range(4, HEAD_MAX + 1):
        head = [morph(k, frames[k], 1 - smoothstep(k / span)) for k in range(HEAD_CHECK)]
        if min(ssim_gray(face_gray(f), still_face) for f in head) >= target:
            break
    head = [morph(k, frames[k], 1 - smoothstep(k / span)) for k in range(span)]
    return head + frames[span:], f"前{span}格放開"


def seam_scores(frames, still_face):
    tail = min(ssim_gray(face_gray(f), still_face) for f in frames[-TAIL_CHECK:])
    head = min(ssim_gray(face_gray(f), still_face) for f in frames[:HEAD_CHECK])
    return head, tail


def smooth_folder(src_dir, out_dir, crf):
    import numpy as np
    out_dir.mkdir(parents=True, exist_ok=True)
    clips = sorted(src_dir.glob("companion_*.mp4"))
    if not clips:
        raise SystemExit(f"[companion_clips] {src_dir} 裡沒有 companion_*.mp4")
    print(f"{'檔名':<22}{'頭3前':>7}{'頭3後':>7}{'尾6前':>7}{'尾6後':>7}{'格數':>9}{'KB':>11}  處理")
    for src in clips:
        person = src.stem.split("_")[1]
        still = decode_rgb(src_dir / f"companion_{person}_still.jpg")[0]
        still_face = face_gray(still)
        frames = decode_rgb(src)
        before = seam_scores(frames, still_face)
        # 這支片自己常見的動作速度（相鄰兩格臉移動的第 90 百分位，最少 1 像素／格）。
        shifts = [face_shift(frames[i], frames[i + 1]) for i in range(0, len(frames) - 1, 2)]
        speed = max(1.0, float(np.percentile(shifts, 90)))
        dst = out_dir / src.name
        tail_morph = Morpher(still)
        for target in TARGETS:
            new, tail_note = smooth_tail(frames, tail_morph, still_face, speed, target)
            # 片頭的光流要拿處理過的格算（短片的片頭片尾可能重疊），每次重算。
            new, head_note = smooth_head(new, Morpher(still), still_face, target)
            if tail_note == head_note == "不動":
                if dst.resolve() != src.resolve():
                    dst.write_bytes(src.read_bytes())
            else:
                encode_rgb(new, dst, crf)
            after = seam_scores(decode_rgb(dst), still_face)
            if min(after) >= SEAM_MIN:
                break
        print(f"{src.name:<22}{before[0]:>7.3f}{after[0]:>7.3f}{before[1]:>7.3f}{after[1]:>7.3f}"
              f"{len(frames):>4}→{len(new):<4}{src.stat().st_size // 1024:>5}→{dst.stat().st_size // 1024:<5}"
              f"  尾：{tail_note}；頭：{head_note}"
              f"{'' if min(after) >= SEAM_MIN else '  ← 沒過'}", flush=True)


def main():
    args = sys.argv[1:]

    def option(name, default):
        if name not in args:
            return default
        i = args.index(name)
        value = args[i + 1]
        del args[i:i + 2]
        return value

    person, crf = option("--person", None), option("--crf", "22")
    if "--smooth" in args:
        args = [a for a in args if not a.startswith("--")]
        if len(args) != 2:
            raise SystemExit(__doc__)
        smooth_folder(Path(args[0]), Path(args[1]), crf)
        return
    fix_seam = "--fix-seam" in args
    args = [a for a in args if not a.startswith("--")]
    if len(args) != 3:
        raise SystemExit(__doc__)
    src_dir, hub, out_dir = Path(args[0]), Path(args[1]), Path(args[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    pattern = f"companion_{person}_*.mp4" if person else "companion_*.mp4"
    clips = sorted(src_dir.glob(pattern))
    if not clips:
        raise SystemExit(f"[companion_clips] {src_dir} 裡沒有 {pattern}")

    print(f"{'檔名':<22}{'秒數':>6}{'大小KB':>8}{'首幀vs定格':>11}{'尾幀vs定格':>11}{'首vs尾':>8}{'臉首vs尾':>9}")
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        for src in clips:
            dst = out_dir / src.name
            convert(src, dst, hub, fix_seam, crf)
            first, last = tmp / "first.png", tmp / "last.png"
            run(["ffmpeg", "-y", "-hide_banner", "-i", str(dst), "-frames:v", "1", str(first)])
            run(["ffmpeg", "-y", "-hide_banner", "-sseof", "-0.1", "-i", str(dst), "-update", "1", str(last)])
            frames_strip(dst, out_dir / f"{dst.stem}_frames.png")
            print(f"{dst.name:<22}{duration(dst):>6.2f}{dst.stat().st_size // 1024:>8}"
                  f"{ssim(first, hub):>11.3f}{ssim(last, hub):>11.3f}{ssim(first, last):>8.3f}"
                  f"{ssim(first, last, FACE):>9.3f}")


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    main()
