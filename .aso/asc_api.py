# 花椰菜相機：App Store Connect API 共用的東西（金鑰、呼叫、讀定稿文案）。
# .aso/asc_*.py 都從這裡匯入，不單獨執行。
#
# 金鑰從環境變數讀，在 GitHub Actions 由 repo secrets 帶進來：
#   ASC_KEY_ID、ASC_ISSUER_ID、ASC_KEY_P8（.p8 全文；整個檔案的 base64、只有中間那段也可以）
# 這個 repo 是公開的，Actions 的紀錄任何人都看得到：金鑰、JWT、審查聯絡人資料一律不印。
#
# 安全閘（寫在 ASC.call 裡，每個請求都會經過）：
#   ASC() 預設唯讀，GET 以外的請求直接停；要 ASC(write=True) 才能寫。
#   送審相關的路徑（reviewSubmissions、reviewSubmissionItems）另外要 ASC(submit=True) 才放行。
import base64
import os
import re
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = "org.domyweb.broccolicam"
APP_NAME = "河馬相機"
# 要送哪一版。環境變數 ASC_VERSION 可以換，不設就是這個
VERSION = os.environ.get("ASC_VERSION") or "1.1"
# 還沒有任何一版公開過（1.0 審過但沒發布），所以不能填「此版本的新功能」，審查備註用整份 審查備註.md。
# 這一版公開之後改成 False
FIRST_RELEASE = True
# 後台還留著這些版本號的草稿，就改名成 VERSION
RENAME_FROM = {"1.0"} - {VERSION}
PRIMARY = "zh-Hant"
# 2026-12-16 多米：1.0 先不做英國英文商店頁。要做時加回 "en-GB"（文案在 04-英國英文.md）
LOCALES = ("zh-Hant",)
# 豆鍵：同一個團隊、已經上架的 app，上架地區和審查聯絡人可以照它
REFERENCE_BUNDLE_ID = "org.domyweb.bigkeyboard"

# 版本在這些狀態才能改文案、截圖、審查資訊
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
# 上架過的版本
LIVE = {"READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE",
        "DEVELOPER_REMOVED_FROM_SALE", "PROCESSING_FOR_DISTRIBUTION", "PENDING_APPLE_RELEASE",
        "PENDING_DEVELOPER_RELEASE"}
# App 資訊（名稱、副標、類別）在這些狀態是線上那份，不能改
INFO_LIVE = {"READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "REPLACED_WITH_NEW_INFO", "ACCEPTED", "PENDING_RELEASE"}

# 欄位字數上限（以字元算；豆鍵實測關鍵字 63 個中文字可以過，所以不是 bytes）
LIMITS = {"name": 30, "subtitle": 30, "keywords": 100, "description": 4000,
          "promotionalText": 170, "whatsNew": 4000}
# 審查備註的上限是 4000 bytes，不是 4000 字（豆鍵上架經驗）
NOTES_MAX_BYTES = 4000

# App Store 類別：API 的 id → 台灣店面的名稱。第一個是正式名稱，後面是 04-metadata.md 可能出現的寫法
CATEGORIES = {
    "PHOTO_AND_VIDEO": ("攝影與錄影", "照片與影片", "攝影與影片", "攝影"),
    "UTILITIES": ("工具程式", "工具"),
    "PRODUCTIVITY": ("生產力工具", "生產力"),
    "ENTERTAINMENT": ("娛樂",),
    "LIFESTYLE": ("生活風格", "生活"),
    "SOCIAL_NETWORKING": ("社交", "社交網路"),
    "EDUCATION": ("教育",),
    "GRAPHICS_AND_DESIGN": ("圖形與設計", "圖形和設計", "設計"),
    "BUSINESS": ("商業",),
    "MUSIC": ("音樂",),
    "BOOKS": ("書籍",),
    "REFERENCE": ("參考",),
    "NEWS": ("新聞",),
    "HEALTH_AND_FITNESS": ("健康與健身",),
    "MEDICAL": ("醫療",),
    "FOOD_AND_DRINK": ("美食佳飲",),
    "TRAVEL": ("旅遊",),
    "NAVIGATION": ("導航",),
    "WEATHER": ("天氣",),
    "SPORTS": ("運動",),
    "FINANCE": ("財經",),
    "SHOPPING": ("購物",),
    "MAGAZINES_AND_NEWSPAPERS": ("報章雜誌",),
    "DEVELOPER_TOOLS": ("開發者工具",),
    "GAMES": ("遊戲",),
    "STICKERS": ("貼圖",),
}

# 年齡分級問卷（2026 年 Apple API 的欄位）。值是 NONE／INFREQUENT／FREQUENT 或 true／false
AGE_RATING_QUESTIONS = {
    "alcoholTobaccoOrDrugUseOrReferences": "酒精、菸草或藥物",
    "contests": "競賽",
    "gamblingSimulated": "模擬賭博",
    "gunsOrOtherWeapons": "槍枝或其他武器",
    "horrorOrFearThemes": "恐怖或驚悚題材",
    "matureOrSuggestiveThemes": "成人或暗示性題材",
    "medicalOrTreatmentInformation": "醫療或治療資訊",
    "profanityOrCrudeHumor": "粗話或低俗笑話",
    "sexualContentGraphicAndNudity": "露骨的性內容與裸露",
    "sexualContentOrNudity": "性內容或裸露",
    "violenceCartoonOrFantasy": "卡通或奇幻暴力",
    "violenceRealistic": "寫實暴力",
    "violenceRealisticProlongedGraphicOrSadistic": "長時間、血腥或虐待的寫實暴力",
    "advertising": "App 裡有廣告",
    "ageAssurance": "有年齡驗證",
    "datingAndRelationships": "交友或感情",
    "gambling": "真錢賭博",
    "healthOrWellnessTopics": "健康或身心主題",
    "lootBox": "戰利品箱",
    "messagingAndChat": "訊息或聊天",
    "parentalControls": "家長控制",
    "sharedLocation": "分享位置",
    "socialMedia": "社群媒體",
    "unrestrictedWebAccess": "不受限制的網頁瀏覽",
    "userGeneratedContent": "使用者產生的內容",
}
# 不是每個 app 都要答的（兒童類別年齡層、社群媒體的年齡限制只在相關時才答）
AGE_RATING_OPTIONAL = {"kidsAgeBand", "socialMediaAgeRestricted", "ageRatingOverride", "ageRatingOverrideV2",
                       "koreaAgeRatingOverride", "gracRatingClassificationNumber", "developerAgeRatingInfoUrl"}

# 截圖：資料夾名稱 → (舊版 API 的 screenshotDisplayType, 收的尺寸)
# 舊版 API（appScreenshotSets）Apple 標成 deprecated，但豆鍵 2026-11 還用它傳成功；新版是 App Asset Library。
# 6.9 吋（1320×2868）在舊版 API 是 APP_IPHONE_67（列舉裡沒有 APP_IPHONE_69），
# 新版 API 叫 IPHONE_DYNAMIC_ISLAND_LARGE_DISPLAY。6.3 吋（1206×2622）是 APP_IPHONE_61。
SCREENSHOT_SIZES = {
    "6.9": ("APP_IPHONE_67", {(1320, 2868), (1290, 2796), (1260, 2736)}),
    "6.3": ("APP_IPHONE_61", {(1206, 2622), (1179, 2556)}),
}


def merged_argv(tokens=None):
    """命令列參數，加上推分支觸發時 commit 訊息裡的旗標、手動執行時填的參數。
    工作流程把 commit 訊息放進 HEAD_MSG、手動執行填的放進 DISPATCH_ARGS：
      [asc-apply]          → --apply（真的寫入）
      [asc: --build 31]    → 中括號裡的照原樣加進參數（用 shlex 切，不經過 shell）
      tokens 另外對照的，例如 asc_release.py 的 [asc-submit-for-review] → --submit-for-review
    commit 訊息是公開的：聯絡人、電話這類資料不要寫在這裡，放 repo secrets。"""
    import shlex
    tokens = {"[asc-apply]": "--apply", **(tokens or {})}
    argv = list(sys.argv[1:])
    msg = os.environ.get("HEAD_MSG") or ""
    for token, flag in tokens.items():
        if token in msg:
            argv.append(flag)
    for chunk in re.findall(r"\[asc:([^\]]*)\]", msg):
        argv += shlex.split(chunk)
    argv += shlex.split(os.environ.get("DISPATCH_ARGS") or "")
    return argv


def parse_known(parser, tokens=None):
    args, unknown = parser.parse_known_args(merged_argv(tokens))
    if unknown:
        print(f"（這支用不到的參數，略過：{' '.join(unknown)}）")
    return args


class ASCError(Exception):
    def __init__(self, method, path, status, text):
        self.status = status
        self.text = text
        super().__init__(f"{method} {path} → {status}\n{text[:2000]}")


def have_credentials():
    return all(os.environ.get(k) for k in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8"))


def _private_key():
    """把 ASC_KEY_P8 整理成標準 PEM（跟 ios.yml 同一套：原文、base64、只有中間那段都收）。內容不印"""
    raw = (os.environ.get("ASC_KEY_P8") or "").replace("\r", "").lstrip("﻿")
    if "BEGIN PRIVATE KEY" not in raw:
        packed = "".join(raw.split())
        try:
            decoded = base64.b64decode(packed + "=" * (-len(packed) % 4)).decode("utf-8", "ignore")
        except Exception:
            decoded = ""
        if "BEGIN PRIVATE KEY" in decoded:
            raw = decoded.replace("\r", "")
    body = "".join(re.sub(r"-----(BEGIN|END) PRIVATE KEY-----", "", raw).split())
    lines = [body[i:i + 64] for i in range(0, len(body), 64)]
    return "-----BEGIN PRIVATE KEY-----\n" + "\n".join(lines) + "\n-----END PRIVATE KEY-----\n"


SUBMIT_PATHS = ("/v1/reviewSubmissions", "/v1/reviewSubmissionItems")


class ASC:
    def __init__(self, write=False, submit=False):
        import jwt
        import requests
        if not have_credentials():
            sys.exit("缺 ASC_KEY_ID／ASC_ISSUER_ID／ASC_KEY_P8 環境變數（在 GitHub Actions 由 repo secrets 帶進來）")
        self.jwt = jwt
        self.s = requests.Session()
        self.write = write
        self.submit = submit
        self.key = _private_key()
        self._token_at = 0
        self._auth = None
        self._headers()  # 金鑰格式不對的話現在就停

    def _headers(self):
        now = int(time.time())
        if now - self._token_at > 900:  # JWT 最長 20 分鐘，用 15 分鐘就換新的
            try:
                tok = self.jwt.encode(
                    {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
                    self.key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})
            except Exception as e:
                sys.exit(f"ASC_KEY_P8 讀不成 .p8 金鑰（{type(e).__name__}，內容不印）。請用 .p8 檔案重新設定這個 secret。")
            self._auth = {"Authorization": f"Bearer {tok}", "Content-Type": "application/json"}
            self._token_at = now
        return self._auth

    def call(self, method, path, body=None, allow_404=False):
        method = method.upper()
        url = path if path.startswith("http") else API + path
        route = url[len(API):] if url.startswith(API) else url
        if method != "GET":
            if not self.write:
                sys.exit(f"!! 唯讀模式擋下 {method} {route}（要寫入請加 --apply）")
            if route.startswith(SUBMIT_PATHS) and not self.submit:
                sys.exit(f"!! 沒有送審旗標，擋下 {method} {route}")
        for attempt in range(5):
            res = self.s.request(method, url, headers=self._headers(), json=body, timeout=90)
            if res.status_code == 429 or (res.status_code >= 500 and method == "GET"):
                time.sleep(3 * 2 ** attempt)
                continue
            break
        if res.status_code == 404 and allow_404:
            return None
        if res.status_code >= 400:
            raise ASCError(method, route, res.status_code, res.text)
        return res.json() if res.text else {}

    def get_all(self, path):
        """把分頁全部讀完，回傳 (data, included)"""
        data, included, url = [], [], path
        while url:
            j = self.call("GET", url)
            data += j.get("data") or []
            included += j.get("included") or []
            url = (j.get("links") or {}).get("next")
        return data, included

    def upload_parts(self, operations, data):
        """照 Apple 給的 uploadOperations 分段上傳（截圖、審查附件共用）。上傳網址不用 JWT，也不印"""
        for op in operations:
            chunk = data[op["offset"]:op["offset"] + op["length"]]
            hdr = {h["name"]: h["value"] for h in op.get("requestHeaders") or []}
            up = self.s.request(op["method"], op["url"], headers=hdr, data=chunk, timeout=300)
            if up.status_code >= 400:
                sys.exit(f"!! 上傳第 {op['offset']} byte 起那段失敗：{up.status_code} {up.text[:300]}")


def find_app(asc, bundle_id=BUNDLE_ID):
    data = asc.call("GET", f"/v1/apps?filter[bundleId]={bundle_id}")["data"]
    exact = [a for a in data if a["attributes"].get("bundleId") == bundle_id]
    if not exact:
        sys.exit(f"這把金鑰看不到 bundle id {bundle_id} 的 App（沒建 App 紀錄，或金鑰不是這個團隊的）")
    return exact[0]


def vstate(v):
    a = v["attributes"]
    return a.get("appVersionState") or a.get("appStoreState")


def istate(info):
    a = info["attributes"]
    return a.get("state") or a.get("appStoreState")


def ios_versions(asc, app_id):
    data, _ = asc.get_all(f"/v1/apps/{app_id}/appStoreVersions?filter[platform]=IOS&limit=50")
    return sorted(data, key=lambda v: v["attributes"].get("createdDate") or "", reverse=True)


def editable_app_info(asc, app_id):
    infos, _ = asc.get_all(f"/v1/apps/{app_id}/appInfos?include=primaryCategory,secondaryCategory&limit=10")
    cands = [i for i in infos if istate(i) not in INFO_LIVE]
    return (cands or [None])[0], infos


def version_locs(asc, version_id):
    data, _ = asc.get_all(f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations?limit=50")
    return {x["attributes"]["locale"]: x for x in data}


def info_locs(asc, info_id):
    data, _ = asc.get_all(f"/v1/appInfos/{info_id}/appInfoLocalizations?limit=50")
    return {x["attributes"]["locale"]: x for x in data}


def review_detail(asc, version_id):
    j = asc.call("GET", f"/v1/appStoreVersions/{version_id}/appStoreReviewDetail", allow_404=True)
    return (j or {}).get("data")


def rel_id(obj, name):
    d = ((obj.get("relationships") or {}).get(name) or {}).get("data")
    return d.get("id") if isinstance(d, dict) else None


def short(v, n=60):
    v = "" if v is None else str(v)
    v = v.replace("\n", "⏎")
    return v if len(v) <= n else v[:n - 1] + "⋯"


def category_id(text):
    """04-metadata.md 寫的類別名稱（或 API id）→ API id；認不得就回 None"""
    t = re.sub(r"\s+", "", text or "")
    if t.upper() in CATEGORIES:
        return t.upper()
    for cid, names in CATEGORIES.items():
        if t in names:
            return cid
    return None


# ── 讀定稿文案（.aso/*.md）─────────────────────────────────────────────
# 格式照豆鍵：定稿放在「沒標語言的程式碼區塊」裡（```bash 這種有標語言的不算）。
# 每個區塊用它上面的各層標題找：例如「## 描述（4000）」底下的區塊就是描述。

class CopyMissing(Exception):
    pass


def md_text(name):
    path = HERE / name
    if not path.exists():
        raise CopyMissing(f".aso/{name} 還沒有")
    return path.read_text(encoding="utf-8")


def md_blocks(name):
    """回傳 [(標題路徑, 內容)]：每個沒標語言的程式碼區塊，和它上面各層標題（用 > 串起來）"""
    lines = md_text(name).splitlines()
    heads, out, i = [], [], 0
    while i < len(lines):
        line = lines[i]
        fence = re.match(r"^```(\S*)\s*$", line)
        if fence:
            j = i + 1
            while j < len(lines) and not lines[j].startswith("```"):
                j += 1
            if not fence.group(1):
                out.append((" > ".join(h for _, h in heads), "\n".join(lines[i + 1:j]).strip()))
            i = j + 1
            continue
        m = re.match(r"^(#{1,6})\s+(.*\S)", line)
        if m:
            level = len(m.group(1))
            heads = [(lv, h) for lv, h in heads if lv < level] + [(level, m.group(2))]
        i += 1
    return out


def pick(blocks, keys, exclude=()):
    """第一個標題路徑含 keys 任一個、不含 exclude 的區塊 → (標題路徑, 內容)；沒有就 (None, None)"""
    for head, body in blocks:
        if any(k in head for k in keys) and not any(x in head for x in exclude):
            return head, body
    return None, None


def gate_row(text, label):
    """豆鍵的 04-metadata.md 把定案寫在「閘門 3」表格：| 名稱 | 定案（附註） | 日期 |。去掉結尾的（附註）"""
    sec = re.search(r"^#+[^\n]*閘門\s*3[^\n]*\n(.*?)(?=^#{1,2}\s|\Z)", text, re.S | re.M)
    if not sec:
        return None
    m = re.search(rf"^\|\s*{label}\s*\|\s*([^|\n]+?)\s*\|", sec.group(1), re.M)
    if not m:
        return None
    return re.sub(r"（[^（）]*）\s*$", "", m.group(1)).strip() or None


URL_LABELS = {
    "supportUrl": ("支援網址", "Support URL"),
    "marketingUrl": ("行銷網址", "Marketing URL"),
    "privacyPolicyUrl": ("隱私權政策網址", "Privacy Policy URL"),
}


def find_url(name, field):
    """網址：先找「支援網址」這類標題底下的程式碼區塊，再找同一行寫著「支援網址：https://…」的"""
    try:
        text = md_text(name)
    except CopyMissing:
        return None, None
    labels = URL_LABELS[field]
    head, body = pick(md_blocks(name), labels)
    if body and re.match(r"https?://\S+$", body.strip()):
        return body.strip(), f"{name} 〈{head}〉"
    for label in labels:
        m = re.search(rf"{re.escape(label)}[^\n]*?(https?://[^\s|）)」>`]+)", text)
        if m:
            return m.group(1), f"{name}「{label}」那一行"
    return None, None


def load_copy(version=VERSION):
    """讀定稿 → ({語系: {欄位: 值}}, {(語系, 欄位): 從哪裡讀的}, [缺的東西])
    第一次公開上架不能填「此版本的新功能」，FIRST_RELEASE 時不讀。"""
    copy = {loc: {} for loc in LOCALES}
    src, missing = {}, []

    def put(loc, field, value, where):
        if value:
            copy[loc][field] = value.strip()
            src[(loc, field)] = where
        else:
            missing.append(f"{loc} {field}")

    first = FIRST_RELEASE
    # 繁中：名稱、副標、關鍵字在 04-metadata.md；描述、宣傳文字（推廣文字）在 05-素材文案.md
    try:
        meta_text = md_text("04-metadata.md")
        meta = md_blocks("04-metadata.md")
        english = ("英國", "英文", "English", "en-GB")
        for field, label in (("name", "名稱"), ("subtitle", "副標")):
            head, body = pick(meta, (label,), english)
            if body:
                put("zh-Hant", field, body, f"04-metadata.md 〈{head}〉")
            else:
                put("zh-Hant", field, gate_row(meta_text, label), f"04-metadata.md 閘門 3 表格「{label}」那一列")
        head, body = pick(meta, ("關鍵字",), english)
        put("zh-Hant", "keywords", body, f"04-metadata.md 〈{head}〉")
    except CopyMissing as e:
        missing.append(str(e))
    try:
        zh = md_blocks("05-素材文案.md")
        head, body = pick(zh, ("描述",))
        put("zh-Hant", "description", body, f"05-素材文案.md 〈{head}〉")
        head, body = pick(zh, ("推廣文字", "宣傳文字"))
        put("zh-Hant", "promotionalText", body, f"05-素材文案.md 〈{head}〉")
        if not first:
            head, body = pick(zh, ("新功能",))
            put("zh-Hant", "whatsNew", body, f"05-素材文案.md 〈{head}〉")
    except CopyMissing as e:
        missing.append(str(e))
    # 英國英文：全部在 04-英國英文.md（LOCALES 沒有 en-GB 就不讀）
    try:
        if "en-GB" not in LOCALES:
            raise CopyMissing("")
        uk = md_blocks("04-英國英文.md")
        fields = [("name", ("名稱", "Name")), ("subtitle", ("副標", "Subtitle")), ("keywords", ("關鍵字", "Keywords")),
                  ("description", ("描述", "Description")), ("promotionalText", ("推廣文字", "宣傳文字", "Promotional"))]
        if not first:
            fields.append(("whatsNew", ("新功能", "What's New")))
        for field, keys in fields:
            head, body = pick(uk, keys)
            put("en-GB", field, body, f"04-英國英文.md 〈{head}〉")
    except CopyMissing as e:
        if str(e):
            missing.append(str(e))
    # 網址：兩個語系一樣（豆鍵上架經驗：自動建的英文語系缺網址，要照繁中補）
    for field in URL_LABELS:
        url, where = find_url("04-metadata.md", field)
        if not url:
            url, where = find_url("05-素材文案.md", field)
        for loc in LOCALES:
            if url:
                copy[loc][field] = url
                src[(loc, field)] = where
    return copy, src, missing


def stop_if_pending_release(vs):
    """有版本審過、在等發布的時候不能建或改別的版本。腳本不代按「取消發布」，要多米在後台按。"""
    for v in vs:
        if vstate(v) == "PENDING_DEVELOPER_RELEASE":
            sys.exit(f"{v['attributes']['versionString']} 審過了、在等你發布。要先到 App Store Connect 的版本頁"
                     "發布它或取消發布，才能動下一版。停。")


BOPOMOFO = re.compile(r"[㄀-ㄯㆠ-ㆿˇˋˊ˙]")
BANNED_SYMBOLS = re.compile(r"[▌⌄]")


def copy_problems(copy):
    """字數超過、注音符號（上架後會被吃掉）、後台不收的符號、關鍵字逗號後有空格"""
    out = []
    for loc, fields in copy.items():
        for k, v in fields.items():
            if k in LIMITS and len(v) > LIMITS[k]:
                out.append(f"{loc} {k} 超過字數：{len(v)}/{LIMITS[k]}")
            if k in ("description", "promotionalText", "whatsNew", "name", "subtitle", "keywords"):
                bad = sorted(set(BOPOMOFO.findall(v)) | set(BANNED_SYMBOLS.findall(v)))
                if bad:
                    out.append(f"{loc} {k} 有後台會吃掉或不收的符號：{''.join(bad)}")
        kw = fields.get("keywords") or ""
        if re.search(r",\s", kw):
            out.append(f"{loc} keywords 逗號後面有空格（白白占字數）")
    return out
