# -*- coding: utf-8 -*-
"""成就郵票：12 個器材圖案，不放角色、不畫拍電影的東西（多米 2026-12-28 選的）。
只用圖示的三個顏色：錄影紅、剪輯棕、出片奶油；沒拿到的是深灰。有直的（120×148）也有橫的（180×124），
尺寸要跟 AchievementStyle.swift 的 stampSize 一樣。
陰影、郵戳、沒拿到那圈會亮的小孔都由 App 畫，圖裡不帶。
跑 python tools/achievement_stamps.py 會重新匯出 Assets.xcassets 的 sticker-<id>（拿到的）和 sticker-<id>-locked（沒拿到的）。
左上角的「10 段」是畫在圖裡的，所以每種語言一套，檔名後面多 -en、-ja、-ko。只要其中幾種：python tools/achievement_stamps.py ja ko（中文是 zh）。
要裝 playwright 和 Noto Sans TC 字型，韓文用 Malgun Gothic（Windows 內建）。改圖就改這支再重跑，不要直接改 png。"""
import json, os, sys
ASSETS = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'BroccoliCam', 'Assets.xcassets')
# 郵票 1 單位輸出幾 px。詳情頁的橫郵票最寬 330pt，三倍差不多是 1080px
SCALE = 6
INK, CREAM, RED, PAPER = '#2B1D08', '#F8EAD2', '#E5432E', '#FFFAF0'

def c(x, y, r, f): return f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r:.1f}" fill="{f}"/>'
def rr(x, y, w, h, r, f): return f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" rx="{r}" fill="{f}"/>'
def ln(d, s, w): return f'<path d="{d}" fill="none" stroke="{s}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"/>'
def p(d, f): return f'<path d="{d}" fill="{f}"/>'

# 顏色的角色：BG 底、I 主形、N 主形裡面的挖空、A 重點、T 面額的字、K 重點上面的線
RECORD = dict(BG=RED, I=INK, N=CREAM, A=RED, T=CREAM, K=CREAM)
EDIT = dict(BG='#3A280E', I=CREAM, N='#3A280E', A=RED, T=CREAM, K=CREAM)
EXPORT = dict(BG='#F1DDB9', I=INK, N='#F1DDB9', A=RED, T=INK, K=CREAM)
LOCKED = dict(BG='#1D1A19', I='#7E756A', N='#38322D', A='#B3A58E', T='#A79C8D', K='#38322D')

def phone(k):     # 開錄了：直的手機架在腳架上，錄影鍵亮著
    I, N, A = k['I'], k['N'], k['A']
    return (ln('M60 104L40 134M60 104L80 134M60 104V134', I, 6) + rr(35, 30, 50, 80, 10, I) + rr(41, 36, 38, 56, 5, N) + c(60, 56, 9, I)
            + p('M45 92v-3a15 15 0 0 1 30 0v3z', I) + c(60, 101, 5.5, N) + c(60, 101, 3.2, A))
def prompter(k):  # 越講越順：提詞機，玻璃上是稿子，下面是鏡頭
    I, N = k['I'], k['N']
    return (rr(16, 36, 88, 56, 9, I) + rr(30, 46, 44, 5, 2.5, N) + rr(30, 58, 60, 9, 4.5, N) + rr(30, 74, 50, 5, 2.5, N) + p('M19.5 56l7 6.5-7 6.5z', N)
            + ln('M60 92v36M40 131h40', I, 7) + c(60, 107, 15, k['BG']) + c(60, 107, 12.5, I) + c(60, 107, 6.25, N))
def mic(k):       # 口播老手：麥克風
    I, N = k['I'], k['N']
    return rr(41, 32, 38, 62, 19, I) + ''.join(ln(f'M50 {y}h20', N, 4) for y in (50, 60, 70)) + ln('M29 74v6a31 31 0 0 0 62 0v-6M60 111v20M42 131h36', I, 7)
def calendar(k):
    I, BG = k['I'], k['BG']
    return (rr(20, 34, 140, 74, 10, k['N']) + p('M20 57V44a10 10 0 0 1 10-10h120a10 10 0 0 1 10 10v13z', I)
            + rr(48, 25, 9, 18, 4.5, I) + rr(123, 25, 9, 18, 4.5, I) + c(52.5, 46, 3, BG) + c(127.5, 46, 3, BG))
def week(k):      # 熟面孔：七格，第七格亮
    I, A = k['I'], k['A']
    return calendar(k) + ''.join(c(34 + j * 18.7, 76, 7, I if j < 6 else A) for j in range(7)) + ln('M27 93h114', I, 4) + ln('M146 93h7', A, 4)
def month(k):     # 老主顧：三十格，第三十格亮
    return calendar(k) + ''.join(c(32 + (j % 10) * 12.9, 66 + (j // 10) * 13.5, 4.6, k['I'] if j < 29 else k['A']) for j in range(30))
def cut(k):       # 第一刀：時間軸上的一段，從中間剪開
    I, N, A = k['I'], k['N'], k['A']
    return (rr(18, 34, 62, 34, 7, I) + rr(100, 34, 62, 34, 7, I) + ln('M90 27v26', A, 5) + ln('M80 98L99 58M100 98L81 58', k['BG'], 14) + ln('M81 95L99 57M99 95L81 57', I, 6.5)
            + c(75, 102, 11, I) + c(75, 102, 5, N) + c(105, 102, 11, I) + c(105, 102, 5, N) + c(90, 76, 3, A))
def patch(k):     # 漏講救回來：缺一塊，把那塊放回去
    I = k['I']
    gap = f'<rect x="71" y="73.5" width="38" height="31" rx="6" fill="none" stroke="{I}" stroke-width="3" stroke-dasharray="1 7" stroke-linecap="round"/>'
    return (rr(18, 72, 46, 34, 7, I) + rr(116, 72, 46, 34, 7, I) + gap + rr(70, 20, 40, 34, 7, k['A']) + ln('M90 29v16M82 37h16', k['K'], 5) + ln('M90 62v24M82 79l8 8 8-8', I, 5))
def caption(k):   # 字幕上身：人在講話，下面一行字幕
    I, N = k['I'], k['N']
    return (rr(40, 18, 100, 76, 10, I) + c(90, 44, 12, N) + p('M64 82v-2a26 22 0 0 1 52 0v2z', N) + rr(24, 76, 132, 24, 8, N) + rr(28, 80, 124, 16, 6, I)
            + rr(37, 85.5, 38, 5, 2.5, N) + rr(81, 85.5, 28, 5, 2.5, k['A']) + rr(115, 85.5, 28, 5, 2.5, N))
def tidy(k):      # 一鍵收工：長短不齊的聲音排整齊，打勾
    waves = ''.join(ln(f'M{31 + j * 10} {70 - a / 2}v{a}', k['N'], 4.6) for j, a in enumerate((10, 20, 30, 16, 26, 12, 22)))
    return rr(18, 44, 144, 52, 10, k['I']) + waves + c(130, 70, 27, k['BG']) + c(130, 70, 22, k['A']) + ln('M120 71l7 7 13-14', k['K'], 5.5)
def export(k):    # 出片：成品放進盤子
    I = k['I']
    return rr(38, 30, 44, 62, 8, I) + p('M54 51v20l17-10z', k['A']) + ln('M60 99v14M51 106l9 9 9-9', I, 6) + ln('M24 112v12a8 8 0 0 0 8 8h56a8 8 0 0 0 8-8v-12', I, 7)
def ten(k):       # 十支成品：十支直的影片
    g = ''
    for j in range(10):
        x, y = 15 + (j % 5) * 18.7, 46 + (j // 5) * 42
        g += rr(x, y, 15.4, 34, 4, k['I'] if j < 9 else k['A']) + p(f'M{x + 5.3:.1f} {y + 12.5:.1f}v9l6.5-4.5z', k['N'])
    return g
def minute(k):    # 一鏡到底：碼錶走完整整一圈
    I = k['I']
    return (rr(53, 30, 14, 22, 4, I) + ln('M91 52l6-6', I, 8) + c(60, 87, 41, I) + c(60, 87, 32, k['N'])
            + f'<circle cx="60" cy="87" r="24.5" fill="none" stroke="{k["A"]}" stroke-width="8"/>' + ln('M60 87V70', I, 6) + c(60, 87, 5.5, I))
def question(k):  # 一鏡到底沒拿到：只畫問號
    return ln('M46 60a14 14 0 1 1 20 12.7c-4.5 2.3-6 4.8-6 9.3v3', k['I'], 9) + c(60, 100, 5.5, k['I'])

TALL, WIDE = (120, 148), (180, 124)
# id, 尺寸, 顏色, 面額數字, 單位, 圖。名稱和條件在 AchievementStore.swift
LIST = [('firstRecording', TALL, RECORD, '1', '段', phone), ('tenRecordings', TALL, RECORD, '10', '段', prompter), ('fiftyRecordings', TALL, RECORD, '50', '段', mic),
        ('days7', WIDE, RECORD, '7', '天', week), ('days30', WIDE, RECORD, '30', '天', month),
        ('firstCut', WIDE, EDIT, '1', '刀', cut), ('firstPatch', WIDE, EDIT, '1', '句', patch), ('firstCaption', WIDE, EDIT, '1', '次', caption), ('firstTidy', WIDE, EDIT, '1', '鍵', tidy),
        ('firstExport', TALL, EXPORT, '1', '支', export), ('tenExports', TALL, EXPORT, '10', '支', ten), ('longTake', TALL, EXPORT, '1', '分', minute)]

# 左上角的單位，中文以外的寫這裡（中文在 LIST）。說法跟翻譯表的 achievement.unit.* 一樣，長度要留在圖案上面那一條裡
UNITS = {
    'en': {'firstRecording': 'recording', 'tenRecordings': 'recordings', 'fiftyRecordings': 'recordings', 'days7': 'days', 'days30': 'days',
           'firstCut': 'cut', 'firstPatch': 'line', 'firstCaption': 'video', 'firstTidy': 'tap',
           'firstExport': 'video', 'tenExports': 'videos', 'longTake': 'min'},
    'ja': {'firstRecording': '本', 'tenRecordings': '本', 'fiftyRecordings': '本', 'days7': '日', 'days30': '日',
           'firstCut': 'カット', 'firstPatch': '文', 'firstCaption': '回', 'firstTidy': 'タップ',
           'firstExport': '本', 'tenExports': '本', 'longTake': '分'},
    'ko': {'firstRecording': '개', 'tenRecordings': '개', 'fiftyRecordings': '개', 'days7': '일', 'days30': '일',
           'firstCut': '컷', 'firstPatch': '문장', 'firstCaption': '번', 'firstTidy': '탭',
           'firstExport': '편', 'tenExports': '편', 'longTake': '분'},
}
# 語言：檔名後面加什麼
LANGS = {'zh': '', 'en': '-en', 'ja': '-ja', 'ko': '-ko'}

def paper(w, h, r=2.7, pitch=8.2):
    """打孔的紙邊"""
    d = 'M0 0'
    for length, dx, dy in ((w, 1, 0), (h, 0, 1), (w, -1, 0), (h, 0, -1)):
        n = round(length / pitch)
        a = length / n / 2 - r
        d += f'l{dx * a:.2f} {dy * a:.2f}a{r} {r} 0 0 0 {dx * 2 * r:.2f} {dy * 2 * r:.2f}l{dx * a:.2f} {dy * a:.2f}' * n
    return p(d + 'z', PAPER)

def stamp(item, off=False, lang='zh'):
    i, (w, h), colors, n, u, draw = item
    if lang != 'zh':
        u = UNITS[lang][i]
    k, m = LOCKED if off else colors, 7.5
    g = rr(0, 0, w, h, 4, k['BG']) if off else paper(w, h) + rr(m, m, w - 2 * m, h - 2 * m, 1.5, k['BG'])
    if off and i == 'longTake':
        g += question(k)
    else:
        art = draw(k)
        g += art if w == 120 else f'<g transform="translate(11 12) scale(.88)">{art}</g>'
        g += f'<text x="14" y="25" fill="{k["T"]}" font-weight="900" font-size="16">{n}<tspan font-size="9" dx="2" font-weight="700">{u}</tspan></text>'
    return f'<svg width="{w * SCALE}" height="{h * SCALE}" viewBox="0 0 {w} {h}" style="display:block">{g}</svg>'

def export_all(langs=tuple(LANGS)):
    from playwright.sync_api import sync_playwright
    with sync_playwright() as w:
        b = w.chromium.launch(); g = b.new_page(device_scale_factor=1)
        for item in LIST:
            g.set_viewport_size({'width': item[1][0] * SCALE, 'height': item[1][1] * SCALE})
            for lang, off in ((lang, off) for lang in langs for off in (False, True)):
                name = 'sticker-' + item[0] + ('-locked' if off else '') + LANGS[lang]
                folder = os.path.join(ASSETS, name + '.imageset'); os.makedirs(folder, exist_ok=True)
                g.set_content('<meta charset="utf-8"><style>*{margin:0}body{background:transparent;font-family:"Noto Sans TC","Malgun Gothic",sans-serif}</style>' + stamp(item, off, lang))
                g.wait_for_timeout(80)
                g.screenshot(path=os.path.join(folder, name + '.png'), omit_background=True)
                with open(os.path.join(folder, 'Contents.json'), 'w', encoding='utf-8', newline='\n') as f:
                    json.dump({'images': [{'filename': name + '.png', 'idiom': 'universal'}], 'info': {'author': 'xcode', 'version': 1}}, f, indent=2)
        b.close()
if __name__ == '__main__':
    export_all(sys.argv[1:] or tuple(LANGS))
