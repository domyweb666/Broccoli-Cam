# -*- coding: utf-8 -*-
"""成就郵票：12 個器材圖案，不放角色（多米 2026-12-27：要專業的生產力 App，花椰菜貼紙太可愛）。
每個圖案畫在 120×120，平面色塊、不描黑邊。陰影由 App 畫，圖裡不帶。
跑 python tools/achievement_stamps.py 會重新匯出 Assets.xcassets 的 sticker-<id>（拿到的）和 sticker-<id>-locked（沒拿到的）。
要裝 playwright 和 Noto Sans TC 字型。改圖就改這支再重跑，不要直接改 png。"""
import json, math, os
ASSETS = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'BroccoliCam', 'Assets.xcassets')
# 詳情頁的大圖最高 290pt，三倍是 870px
HEIGHT = 870
D, M, L, S, C, R, K = '@D', '@M', '@L', '@S', '@C', '@R', '@K'   # 深、中、淺、底、白、重點、次深
def r(x, y, w, h, rx, f, e=''): return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{f}" {e}/>'
def c(x, y, a, f, e=''): return f'<circle cx="{x}" cy="{y}" r="{a}" fill="{f}" {e}/>'
def p(d, f='none', e=''): return f'<path d="{d}" fill="{f}" {e}/>'
def st(col, w): return f'stroke="{col}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"'

def film(y, h, n=4, x=8, w=104, frames=None):
    """橫的一條底片：上下齒孔，中間 n 格。"""
    g = r(x, y, w, h, 4, D)
    k = 10
    for i in range(k):
        hx = x + 5 + i * (w - 10 - 5) / (k - 1)
        g += r(round(hx, 1), y + 4, 5, 5, 1.2, S) + r(round(hx, 1), y + h - 9, 5, 5, 1.2, S)
    fw = (w - 8 - (n - 1) * 3) / n
    for i in range(n):
        g += r(round(x + 4 + i * (fw + 3), 1), y + 13, round(fw, 1), h - 26, 2, (frames or [L] * n)[i])
    return g

def phone():      # 開錄了：手機架在腳架上，紅色錄影鍵
    return (p('M60 82L36 112M60 82L84 112M60 82V112', 'none', st(K, 6)) + r(50, 74, 20, 12, 4, D)
            + r(14, 14, 92, 60, 10, D) + r(21, 20, 66, 48, 4, L) + p('M54 20h29a4 4 0 0 1 4 4v40a4 4 0 0 1-4 4H42z', M)
            + c(54, 38, 9, C) + p('M36 68c0-12 8-18 18-18s18 6 18 18z', C) + c(96.5, 44, 6.5, C) + c(96.5, 44, 4.5, R))
def prompter():   # 越講越順：提詞機
    return (r(56, 78, 8, 24, 0, K) + r(34, 100, 52, 9, 4.5, D) + r(12, 14, 96, 66, 7, D) + r(18, 20, 84, 54, 3, C)
            + r(26, 28, 50, 6, 3, L) + r(26, 40, 66, 8, 4, R) + r(26, 54, 58, 6, 3, M) + r(26, 64, 36, 5, 2.5, M) + p('M12 40l-7-5v18l7-5z', R))
def cinema():     # 口播老手：電影攝影機
    reel = lambda x, y, a: c(x, y, a, D) + c(x, y, a - 5, M) + c(x, y, 4, D) + ''.join(c(round(x + (a - 11) * math.cos(t), 1), round(y + (a - 11) * math.sin(t), 1), 3.4, D) for t in [k * math.tau / 5 - math.pi / 2 for k in range(5)])
    return (p('M52 88L36 114M52 88L68 114', 'none', st(K, 6)) + reel(32, 30, 20) + reel(72, 28, 22) + p('M86 62l24-13v38L86 74z', K) + r(106, 46, 7, 44, 3, D)
            + r(12, 48, 78, 42, 7, D) + r(20, 56, 40, 26, 4, L) + p('M40 56h16a4 4 0 0 1 4 4v18a4 4 0 0 1-4 4H30z', S) + c(75, 63, 5, R) + r(69, 75, 13, 4, 2, M))
def cal(kind):    # 熟面孔、老主顧：日曆
    b = r(14, 20, 92, 88, 9, C) + p('M14 46V29a9 9 0 0 1 9-9h74a9 9 0 0 1 9 9v17z', D) + r(33, 11, 9, 20, 4.5, M) + r(78, 11, 9, 20, 4.5, M)
    if kind == 7:
        g = ''.join(r(round(21.5 + (i % 7) * 11.2, 1), 54 + (i // 7) * 12.5, 9, 9, 2.5, R if i in (1, 3, 4, 9, 13, 16, 19) else S) for i in range(28))
    else:
        g = ''.join(r(round(22 + (i % 6) * 12.9, 1), 52 + (i // 6) * 10.8, 10.5, 8.4, 2.5, R if i == 29 else (M if (i // 6 + i % 6) % 2 else K)) for i in range(30))
    return b + g
def cut():        # 第一刀：剪刀剪底片
    blade = lambda a: f'<g transform="rotate({a} 60 52)">' + p('M55 56L58 8q2-4 5 0L66 56z', C) + p('M60.500 5.500q1.500 0 2.500 2.500L66 56h-5.500z', S) + p('M60 52L60 84', 'none', st(D, 8)) + c(60, 95, 13, D) + c(60, 95, 6.5, '@BG') + '</g>'
    return film(20, 46) + p('M60 14v58', 'none', st(C, 2.6) + ' stroke-dasharray="1 6"') + blade(-24) + blade(24) + c(60, 52, 4.5, R)
def patch():      # 漏講救回來：缺的一格補進底片
    return (film(58, 48, 4, frames=[L, L, '@BG', L]) + p('M72 26v26M62.500 43.500L72 53l9.500-9.500', 'none', st(D, 5.5))
            + r(60.5, 68, 21.5, 28, 2, R) + p('M71.200 76v12M65.200 82h12', 'none', st(C, 4)) + r(20, 14, 34, 34, 17, D) + r(31.5, 20, 11, 16, 5.5, L) + p('M27.500 30a9.500 9.500 0 0 0 19 0M37 39.500V43', 'none', st(L, 3)))
def caption():    # 字幕上身：畫面下面一行字幕
    return (r(8, 18, 104, 80, 8, D) + r(15, 25, 90, 66, 3, L) + p('M58 25h44a3 3 0 0 1 3 3v60a3 3 0 0 1-3 3H36z', M) + c(60, 42, 10, C) + p('M39 68c0-11 9-16 21-16s21 5 21 16z', C)
            + r(22, 71, 76, 15, 4, D) + r(28, 76, 22, 5, 2.5, C) + r(54, 76, 18, 5, 2.5, R) + r(76, 76, 16, 5, 2.5, C))
def tidy():       # 一鍵收工：上面有缺口的時間軸，下面排緊
    wave = lambda xs, y, col: ''.join(p(f'M{x} {y - h}V{y + h}', 'none', st(col, 3.4)) for x, h in xs)
    a = [(18, 5), (25, 9), (32, 4), (58, 7), (65, 10), (94, 5), (101, 8)]
    b = [(18, 5), (25, 9), (32, 4), (39, 7), (46, 10), (53, 5), (60, 8)]
    return (r(8, 18, 104, 34, 6, D) + r(12, 22, 26, 26, 3, K) + r(52, 22, 20, 26, 3, K) + r(88, 22, 20, 26, 3, K) + wave(a, 35, L)
            + r(8, 64, 104, 34, 6, D) + r(12, 68, 56, 26, 3, C) + wave(b, 81, D) + c(91, 81, 19, R) + p('M82 81.500l6.500 6.500 11.500-12.500', 'none', st(C, 5)))
def export():     # 出片：成品往下存
    return (p('M12 74v24a10 10 0 0 0 10 10h76a10 10 0 0 0 10-10V74', 'none', st(D, 9)) + r(26, 10, 68, 50, 7, D) + r(32, 16, 56, 38, 3, L) + p('M66 16h19a3 3 0 0 1 3 3v32a3 3 0 0 1-3 3H52z', M)
            + p('M54 26v18l15-9z', C, st(C, 3)) + p('M60 66v24M48 80l12 12 12-12', 'none', st(R, 8)))
def cans():       # 十支成品：一疊底片盒
    can = lambda x, y, f, e: r(x, y, 84, 17, 5, e) + r(x, y, 84, 7, 3.5, f) + r(x + 30, y + 7.5, 24, 7, 1.5, C)
    top = f'<ellipse cx="60" cy="28" rx="42" ry="15" fill="{D}"/><ellipse cx="60" cy="26" rx="42" ry="14" fill="{M}"/><ellipse cx="60" cy="26" rx="31" ry="9.500" fill="{L}"/><ellipse cx="60" cy="26" rx="9" ry="3.200" fill="{D}"/>'
    return can(20, 92, K, D) + can(15, 74, M, K) + can(22, 56, K, D) + can(18, 38, L, R) + top
def longtake():   # 一鏡到底：碼表
    tk = ''.join(p(f'M{60 + 27*math.sin(a):.1f} {68 - 27*math.cos(a):.1f}L{60 + 30.5*math.sin(a):.1f} {68 - 30.5*math.cos(a):.1f}', 'none', st(D, 2.8)) for a in [k * math.pi / 6 for k in range(12)])
    return (r(53, 14, 14, 14, 2, K) + r(46, 7, 28, 10, 5, D) + '<g transform="rotate(42 60 68)">' + r(54, 17, 12, 10, 4, D) + '</g>' + c(60, 68, 43, D) + c(60, 68, 35, C)
            + p('M60 68V33a35 35 0 1 1-17.500 4.700z', L) + tk + p('M60 68L44 41', 'none', st(R, 4.5)) + c(60, 68, 5.5, D))

# id, 名稱, 分區, 面額數字, 單位, 圖。名稱照 AchievementStore.swift，沒改
LIST = [('firstRecording', '開錄了', 'rec', '1', '段', phone()), ('tenRecordings', '越講越順', 'rec', '10', '段', prompter()), ('fiftyRecordings', '口播老手', 'rec', '50', '段', cinema()),
        ('days7', '熟面孔', 'rec', '7', '天', cal(7)), ('days30', '老主顧', 'rec', '30', '天', cal(30)),
        ('firstCut', '第一刀', 'edit', '1', '刀', cut()), ('firstPatch', '漏講救回來', 'edit', '1', '句', patch()), ('firstCaption', '字幕上身', 'edit', '1', '次', caption()), ('firstTidy', '一鍵收工', 'edit', '1', '鍵', tidy()),
        ('firstExport', '出片', 'out', '1', '支', export()), ('tenExports', '十支成品', 'out', '10', '支', cans()), ('longTake', '一鏡到底', 'out', '1', '分', longtake())]
THEME = {'rec': dict(BG='#E8503A', ink='#FFFFFF', D='#3A0F1C', K='#701C2C', M='#FFB04A', L='#FFE0B0', S='#FFEFD9', C='#FFFDF9', R='#FFCE3A'),
         'edit': dict(BG='#2C7BE5', ink='#FFFFFF', D='#0C2450', K='#184A94', M='#7CC4FF', L='#CBE7FF', S='#E6F3FF', C='#FFFDF9', R='#FF6A45'),
         'out': dict(BG='#F6EBD6', ink='#2A1F14', D='#2A1F14', K='#5C4630', M='#E2A93B', L='#F8D78A', S='#FFF6E2', C='#FFFDF9', R='#D9402F'),
         'off': dict(BG='#2A272B', ink='#8A8488', D='#4A464C', K='#544F56', M='#5E5960', L='#6A656C', S='#625D64', C='#777179', R='#6A656C')}
THEME['rec']['R2'] = '#E8352A'
def stamp(item, w_px, off=False):
    i, _, cat, n, u, art = item
    w, h, t = 116, 140, 6.6; m = f'{i}{int(off)}{w_px}'; T = THEME['off' if off else cat]
    if off and i == 'longTake': n, u, art = '？', '', f'<text x="60" y="88" text-anchor="middle" font-size="80" font-weight="800" fill="{L}">?</text>'
    if i == 'firstRecording': art = art.replace(f'r="4.5" fill="{R}"', f'r="4.5" fill="{T.get("R2", T["R"])}"')
    for v in ('BG', 'D', 'K', 'M', 'L', 'S', 'C', 'R'): art = art.replace('@' + v, T[v])
    holes = ''.join(c(round(x * w / 12, 2), y, 3.1, '#000') for x in range(13) for y in (0, h)) + ''.join(c(x, round(y * h / 15, 2), 3.1, '#000') for y in range(16) for x in (0, w))
    return (f'<svg width="{w_px}" height="{round(w_px * h / w)}" viewBox="0 0 {w} {h}" style="display:block"><defs><mask id="{m}"><rect width="{w}" height="{h}" fill="#fff"/>{holes}</mask></defs>'
            f'<g mask="url(#{m})"><rect width="{w}" height="{h}" fill="{"#38343A" if off else "#FFFDF9"}"/></g><rect x="{t}" y="{t}" width="{w - 2*t}" height="{h - 2*t}" fill="{T["BG"]}"/>'
            f'<text x="{t + 6}" y="{t + 22}" font-size="21" font-weight="800" fill="{T["ink"]}">{n}<tspan font-size="11" font-weight="700" dx="2">{u}</tspan></text>'
            f'<g transform="translate({58 - 60 * .82:.2f} {84 - 60 * .82:.2f}) scale(0.82)">{art}</g></svg>')

def export_all():
    from playwright.sync_api import sync_playwright
    width = round(HEIGHT * 116 / 140)
    with sync_playwright() as w:
        b = w.chromium.launch(); g = b.new_page(viewport={'width': width, 'height': HEIGHT}, device_scale_factor=1)
        for item in LIST:
            for off in (False, True):
                name = 'sticker-' + item[0] + ('-locked' if off else '')
                folder = os.path.join(ASSETS, name + '.imageset'); os.makedirs(folder, exist_ok=True)
                g.set_content('<meta charset="utf-8"><style>*{margin:0}body{background:transparent;font-family:"Noto Sans TC",sans-serif}</style>' + stamp(item, width, off))
                g.wait_for_timeout(80)
                g.screenshot(path=os.path.join(folder, name + '.png'), omit_background=True)
                with open(os.path.join(folder, 'Contents.json'), 'w', encoding='utf-8', newline='\n') as f:
                    json.dump({'images': [{'filename': name + '.png', 'idiom': 'universal'}], 'info': {'author': 'xcode', 'version': 1}}, f, indent=2)
        b.close()
if __name__ == '__main__':
    export_all()
