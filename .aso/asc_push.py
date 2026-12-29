# 河馬相機：把 .aso 的定稿文案、類別、年齡分級寫進 App Store Connect（繁中＋英文（英國））。
# 在 GitHub Actions 跑（.github/workflows/asc-metadata.yml，推 asc-metadata 分支觸發），金鑰用 repo secrets。
#
# 預設只讀（--dry-run）：讀後台現況，印出「後台現在 vs 定稿」，什麼都不寫。
# 加 --apply 才寫；寫完重讀一次逐欄比對，有一欄對不上就失敗。
#
# 寫的東西：
#   版本 1.0 的語系：描述、關鍵字、宣傳文字（推廣文字）、支援網址、行銷網址
#     （第一次上架不能填「此版本的新功能」，不寫）
#   App 資訊的語系：名稱、副標、隱私權政策網址
#   App 資訊：主要／次要類別、年齡分級問卷（答案在下面 AGE_RATING）
#   版本：版權字樣（--copyright「…」、--copyright-from <bundle id> 照另一個 app，或 04-metadata.md 寫的「版權：…」），
#         沒給就不動；發布方式（--release-type manual＝通過後手動發布、after-approval＝通過就上架），沒給就不動
#   App：第三方內容宣告（--content-rights none|uses），沒給就不動
#   價格（--price-free）：還沒設價格才設成免費（基準地區台灣）；已經設了就不動
#   上架地區（--territories-from <bundle id>）：還沒設才照那個 app 的地區設；已經設了只比對、不動
# 只想寫文字和網址，加 --text-only，上面類別以下那幾項都不動。
# 不動截圖、審查資訊、build，不送審。
# 推分支觸發時，旗標寫在 commit 訊息裡：[asc-apply] 是 --apply，其他的寫成 [asc: --price-free --content-rights none]。
#
# 文案從哪裡讀（格式照豆鍵：定稿放在沒標語言的程式碼區塊，用上面的標題找）：
#   04-metadata.md：繁中名稱、副標（「名稱」「副標」標題下的區塊；沒有就讀「閘門 3」表格那一列）、
#                   關鍵字、類別（「主要：攝影與錄影｜次要：生產力工具」這種寫法）、網址
#   05-素材文案.md：繁中描述、宣傳文字（推廣文字）
#   04-英國英文.md：英國英文的名稱、副標、關鍵字、描述、宣傳文字
# 網址沒寫在 .aso 裡就用 --support-url、--marketing-url、--privacy-url，再沒有就沿用後台現有的。
#
# 本機只想看會寫什麼（不連 Apple）：python -I .aso/asc_push.py
import argparse
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from asc_api import (  # noqa: E402
    AGE_RATING_QUESTIONS, ASC, ASCError, CATEGORIES, EDITABLE, LOCALES, PRIMARY, VERSION, BUNDLE_ID,
    FIRST_RELEASE, RENAME_FROM, stop_if_pending_release,
    CopyMissing, category_id, copy_problems, editable_app_info, find_app, have_credentials, info_locs,
    ios_versions, istate, load_copy, md_text, parse_known, rel_id, short, version_locs, vstate,
)

sys.stdout.reconfigure(encoding="utf-8")

INFO_FIELDS = ("name", "subtitle", "privacyPolicyUrl")
VERSION_FIELDS = ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl") + (
    () if FIRST_RELEASE else ("whatsNew",))
# 少了這些就不准 --apply（送審一定要有）
REQUIRED = ("name", "keywords", "description", "supportUrl", "privacyPolicyUrl")

# 年齡分級問卷的答案。花椰菜相機：拍口播影片的相機＋提詞＋字幕，沒有網頁、廣告、帳號、
# 使用者之間的聊天或分享（支援對話只寫給開發者），所以全部答「沒有」。App 加了這類功能（或多米判斷不同）就改這裡再跑。
NONE_FIELDS = ("alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
               "horrorOrFearThemes", "matureOrSuggestiveThemes", "medicalOrTreatmentInformation",
               "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity",
               "violenceCartoonOrFantasy", "violenceRealistic", "violenceRealisticProlongedGraphicOrSadistic")
FALSE_FIELDS = ("advertising", "ageAssurance", "datingAndRelationships", "gambling", "healthOrWellnessTopics",
                "lootBox", "messagingAndChat", "parentalControls", "sharedLocation", "socialMedia",
                "unrestrictedWebAccess", "userGeneratedContent")
AGE_RATING = {**{k: "NONE" for k in NONE_FIELDS}, **{k: False for k in FALSE_FIELDS}}
# 發布方式（appStoreVersions 的 releaseType；SCHEDULED 要另外給日期，這裡不做）
RELEASE_TYPES = {"manual": "MANUAL", "after-approval": "AFTER_APPROVAL"}
assert set(AGE_RATING) == set(AGE_RATING_QUESTIONS), "年齡分級題目跟 asc_api.py 對不上"


def parse_args():
    p = argparse.ArgumentParser(description="河馬相機 文案、類別、年齡分級寫進 App Store Connect")
    p.add_argument("--apply", action="store_true", help="真的寫入（不加就只讀、印出差異）")
    p.add_argument("--dry-run", action="store_true", help="只讀（預設就是）")
    p.add_argument("--support-url")
    p.add_argument("--marketing-url")
    p.add_argument("--privacy-url")
    p.add_argument("--primary-category", help="API id（例如 PHOTO_AND_VIDEO）或台灣店面的名稱")
    p.add_argument("--secondary-category")
    p.add_argument("--copyright", help="版權字樣，例如「2026 某某某」")
    p.add_argument("--copyright-from", metavar="BUNDLE_ID", help="照這個 app 最新版本的版權字樣（例如豆鍵）")
    p.add_argument("--release-type", choices=tuple(RELEASE_TYPES),
                   help="發布方式：manual＝審核通過後自己按發布；after-approval＝通過就自動上架")
    p.add_argument("--content-rights", choices=("none", "uses"),
                   help="App 有沒有用到第三方內容（none＝沒有、uses＝有且有授權）")
    p.add_argument("--skip-age-rating", action="store_true", help="不動年齡分級")
    p.add_argument("--price-free", action="store_true", help="還沒設價格的話，設成免費（基準地區台灣）")
    p.add_argument("--territories-from", metavar="BUNDLE_ID", help="還沒設上架地區的話，照這個 app 的地區設")
    p.add_argument("--exclude-territories", metavar="CODES",
                   help="搭配 --territories-from：照抄時拿掉這些地區（逗號分隔，例如 CHN，中國大陸要 ICP 備案）")
    p.add_argument("--text-only", action="store_true",
                   help="只寫各語系的文字和網址，不動類別、年齡分級、版權字樣、發布方式、內容宣告、價格、地區")
    a = parse_known(p)
    if a.apply and a.dry_run:
        p.error("--apply 跟 --dry-run 只能選一個")
    if a.text_only and any((a.primary_category, a.secondary_category, a.copyright, a.copyright_from, a.release_type,
                            a.content_rights, a.price_free, a.territories_from)):
        p.error("--text-only 不能跟類別、版權、發布方式、內容宣告、價格、地區的參數一起用")
    return a


def current_prices(asc, app_id):
    """[(地區, 售價)]；沒設過價格回 None（價格表讀得到空殼，裡面的價格是 404）"""
    j = asc.call("GET", f"/v1/apps/{app_id}/appPriceSchedule?include=baseTerritory", allow_404=True)
    sched = (j or {}).get("data")
    if not sched:
        return None
    try:
        prices, inc = asc.get_all(f"/v1/appPriceSchedules/{sched['id']}/manualPrices?include=appPricePoint,territory&limit=50")
    except ASCError as e:
        if e.status == 404:
            return None
        raise
    points = {x["id"]: x["attributes"] for x in inc if x["type"] == "appPricePoints"}
    out = [(rel_id(p, "territory") or rel_id(sched, "baseTerritory"),
            (points.get(rel_id(p, "appPricePoint")) or {}).get("customerPrice")) for p in prices]
    return out or None


def free_price_point(asc, app_id, territory="TWN"):
    url = f"/v1/apps/{app_id}/appPricePoints?filter[territory]={territory}&limit=200"
    while url:
        j = asc.call("GET", url)
        for p in j.get("data") or []:
            try:
                if float(p["attributes"].get("customerPrice")) == 0:
                    return p["id"]
            except (TypeError, ValueError):
                pass
        url = (j.get("links") or {}).get("next")
    return None


def territories(asc, app_id):
    """(新地區自動上架, {地區: 有沒有上架})；沒設過回 None"""
    j = asc.call("GET", f"/v1/apps/{app_id}/appAvailabilityV2", allow_404=True)
    av = (j or {}).get("data")
    if not av:
        return None
    rows, _ = asc.get_all(f"/v2/appAvailabilities/{av['id']}/territoryAvailabilities?include=territory&limit=200")
    return av["attributes"].get("availableInNewTerritories"), {rel_id(r, "territory"): bool(r["attributes"].get("available"))
                                                                for r in rows}


def section_text(text, keyword):
    """標題含 keyword 的那一段（到下一個同級或更高的標題為止）"""
    m = re.search(rf"^(#+)[^\n]*{keyword}[^\n]*\n(.*?)(?=^#{{1,3}}\s|\Z)", text, re.S | re.M)
    return m.group(2) if m else None


def load_settings(args):
    """類別、版權：參數優先，沒給就讀 04-metadata.md"""
    out, notes = {}, []
    try:
        meta = md_text("04-metadata.md")
    except CopyMissing:
        meta = ""
    cats = section_text(meta, "類別") or ""
    for key, arg, label in (("primary", args.primary_category, "主要"), ("secondary", args.secondary_category, "次要")):
        raw = arg
        if not raw:
            m = re.search(rf"{label}[：:]\s*([^｜|（(\n，,]+)", cats)
            raw = m.group(1).strip() if m else None
        if raw:
            cid = category_id(raw)
            if cid:
                out[key] = cid
            else:
                notes.append(f"{label}類別「{raw}」認不得，可以用的：{'、'.join(n[0] for n in CATEGORIES.values())}")
    cr = args.copyright
    if not cr:
        m = re.search(r"^[^\n|]*版權[^\n：:|]*[：:]\s*(.+?)\s*$", meta, re.M)
        cr = m.group(1).strip("`「」") if m else None
    if cr:
        out["copyright"] = cr
    return out, notes


def targets(copy, args):
    """把參數給的網址補進定稿（.aso 裡寫的優先）"""
    cli = {"supportUrl": args.support_url, "marketingUrl": args.marketing_url, "privacyPolicyUrl": args.privacy_url}
    for loc in LOCALES:
        for k, v in cli.items():
            if v and not copy[loc].get(k):
                copy[loc][k] = v
    return copy


def show_local(copy, src, missing, settings, notes):
    print("── 定稿（從 .aso 讀到的）")
    for loc in LOCALES:
        print(f"  {loc}")
        for k in INFO_FIELDS + VERSION_FIELDS:
            v = copy[loc].get(k)
            where = src.get((loc, k)) or ("參數" if v else "")
            print(f"    {k:16} {('（' + str(len(v)) + ' 字）') if v else '（沒有）':10} {short(v)}  ← {where}")
    print(f"  類別：主要 {settings.get('primary') or '（沒給）'}｜次要 {settings.get('secondary') or '（沒給）'}")
    print(f"  版權字樣：{settings.get('copyright') or '（沒給，不動）'}")
    for m in missing:
        print(f"  缺：{m}")
    for n in notes:
        print(f"  !! {n}")


def diff_line(label, cur, new):
    mark = "不變" if cur == new else ("新增" if not cur else "要改")
    print(f"  [{mark}] {label}\n      現在：{short(cur)}\n      定稿：{short(new)}")
    return cur != new


def main():
    args = parse_args()
    copy, src, missing = load_copy(VERSION)
    copy = targets(copy, args)
    settings, notes = load_settings(args)
    if args.text_only:
        settings, notes, args.skip_age_rating = {}, [], True
    problems = copy_problems(copy) + notes
    show_local(copy, src, missing, settings, problems)
    if problems:
        print("\n文案有問題（上面 !! 那幾行），先修再寫。")
        if args.apply:
            sys.exit(1)
    if not have_credentials():
        print("\n沒有金鑰環境變數，只檢查本機文案，沒連 Apple。")
        return

    asc = ASC(write=args.apply)
    mode = "寫入" if args.apply else "只讀（加 --apply 才寫）"
    app = find_app(asc, BUNDLE_ID)
    print(f"\nApp：{app['attributes']['name']}（{app['id']}）主要語系 {app['attributes'].get('primaryLocale')}｜模式：{mode}")
    if app["attributes"].get("primaryLocale") != PRIMARY:
        print(f"  !! 主要語系不是 {PRIMARY}，名稱以主要語系那份為準，請多米確認")

    vs = ios_versions(asc, app["id"])
    for v in vs:
        print(f"  版本 {v['attributes']['versionString']}：{vstate(v)}")
    stop_if_pending_release(vs)
    mine = [v for v in vs if v["attributes"]["versionString"] == VERSION]
    if mine and vstate(mine[0]) not in EDITABLE:
        sys.exit(f"{VERSION} 現在是 {vstate(mine[0])}，不能改文案。停。")
    if not mine:
        others = [v for v in vs if vstate(v) in EDITABLE]
        if others and others[0]["attributes"]["versionString"] not in RENAME_FROM:
            sys.exit(f"後台有準備中的版本 {others[0]['attributes']['versionString']}，不是 {VERSION}。停，請多米確認。")
        if not args.apply:
            print(f"  後台沒有 {VERSION}，--apply 時會{'把 ' + others[0]['attributes']['versionString'] + ' 改名' if others else '建一個草稿'}。後面的比對先跳過。")
            return
        if others:
            old = others[0]
            print(f"  把 {old['attributes']['versionString']} 改名成 {VERSION}")
            asc.call("PATCH", f"/v1/appStoreVersions/{old['id']}", {"data": {
                "type": "appStoreVersions", "id": old["id"], "attributes": {"versionString": VERSION}}})
        else:
            print(f"  後台沒有 {VERSION}，建一個草稿")
        mine = [old] if others else [asc.call("POST", "/v1/appStoreVersions", {"data": {
            "type": "appStoreVersions", "attributes": {"platform": "IOS", "versionString": VERSION},
            "relationships": {"app": {"data": {"type": "apps", "id": app["id"]}}}}})["data"]]
    version = mine[0]
    info, _ = editable_app_info(asc, app["id"])
    if not info:
        sys.exit("找不到可以編輯的 App 資訊（名稱、副標、類別放在這裡）。停。")
    print(f"  App 資訊 {info['id'][:8]}：{istate(info)}")

    vloc, iloc = version_locs(asc, version["id"]), info_locs(asc, info["id"])
    print(f"  目前的語系：版本 {sorted(vloc)}／App 資訊 {sorted(iloc)}")
    # 網址：.aso 和參數都沒給的，沿用後台現有的（先用同語系，再用繁中）
    for loc in LOCALES:
        for k in ("supportUrl", "marketingUrl", "privacyPolicyUrl"):
            if copy[loc].get(k):
                continue
            table = iloc if k == "privacyPolicyUrl" else vloc
            have = ((table.get(loc) or {}).get("attributes") or {}).get(k) or \
                ((table.get(PRIMARY) or {}).get("attributes") or {}).get(k)
            if have:
                copy[loc][k] = have
                src[(loc, k)] = "後台現有的"
    lacking = [f"{loc} {k}" for loc in LOCALES for k in REQUIRED if not copy[loc].get(k)]
    if lacking:
        print(f"\n  !! 缺必填：{'、'.join(lacking)}")
        if args.apply:
            sys.exit("缺必填欄位，不寫。先把文案寫進 .aso（或給網址參數）再跑。")

    changes = 0
    for loc in LOCALES:
        print(f"\n── {loc}（後台現在 vs 定稿）")
        cur = {**((iloc.get(loc) or {}).get("attributes") or {}), **((vloc.get(loc) or {}).get("attributes") or {})}
        if loc not in iloc:
            print("  （App 資訊還沒有這個語系，會新增）")
        if loc not in vloc:
            print("  （版本還沒有這個語系，會新增）")
        for k in INFO_FIELDS + VERSION_FIELDS:
            if copy[loc].get(k):
                changes += diff_line(k, cur.get(k), copy[loc][k])

    info_now = asc.call("GET", f"/v1/appInfos/{info['id']}?include=primaryCategory,secondaryCategory")["data"]
    cur_cat = {"primary": rel_id(info_now, "primaryCategory"), "secondary": rel_id(info_now, "secondaryCategory")}
    print("\n── 類別")
    for k in ("primary", "secondary"):
        if settings.get(k):
            changes += diff_line(f"{'主要' if k == 'primary' else '次要'}類別", cur_cat[k], settings[k])
    age = (asc.call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration", allow_404=True) or {}).get("data")
    age_diff = {}
    if not args.skip_age_rating:
        print("\n── 年齡分級問卷（答案在 asc_push.py 的 AGE_RATING）")
        if not age:
            print("  !! 讀不到年齡分級問卷，這次不寫")
        else:
            cur_age = age["attributes"]
            age_diff = {k: v for k, v in AGE_RATING.items() if cur_age.get(k) != v}
            for k, v in AGE_RATING.items():
                mark = "不變" if k not in age_diff else "要改"
                print(f"  [{mark}] {AGE_RATING_QUESTIONS[k]}（{k}）：{cur_age.get(k)} → {v}")
            changes += bool(age_diff)
    if args.copyright_from and not settings.get("copyright"):
        ref = find_app(asc, args.copyright_from)
        ref_vs = ios_versions(asc, ref["id"])
        cr = next((v["attributes"].get("copyright") for v in ref_vs if v["attributes"].get("copyright")), None)
        if cr:
            settings["copyright"] = cr
            print(f"\n  版權字樣照 {ref['attributes']['name']} 的：{cr}")
        else:
            print(f"\n  !! {ref['attributes']['name']} 沒有版權字樣可以照")
    release_type = RELEASE_TYPES.get(args.release_type)
    if settings.get("copyright") or release_type:
        print("\n── 版本設定")
    if settings.get("copyright"):
        changes += diff_line("版權字樣", version["attributes"].get("copyright"), settings["copyright"])
    if release_type:
        changes += diff_line("發布方式", version["attributes"].get("releaseType"), release_type)
    if args.content_rights:
        want = "USES_THIRD_PARTY_CONTENT" if args.content_rights == "uses" else "DOES_NOT_USE_THIRD_PARTY_CONTENT"
        changes += diff_line("第三方內容宣告", app["attributes"].get("contentRightsDeclaration"), want)

    price_point = None
    if args.price_free:
        print("\n── 價格")
        have = current_prices(asc, app["id"])
        if have:
            print(f"  已經有價格：{have}，不動")
        else:
            price_point = free_price_point(asc, app["id"], "TWN")
            if not price_point:
                sys.exit("找不到台灣的免費價格點。停。")
            print("  [新增] 免費，基準地區台灣（TWN）")
            changes += 1
    territory_plan = None
    if args.territories_from:
        print("\n── 上架地區")
        ref = find_app(asc, args.territories_from)
        ref_t = territories(asc, ref["id"])
        if not ref_t:
            sys.exit(f"{ref['attributes']['name']} 沒有上架地區可以照。停。")
        mine_t = territories(asc, app["id"])
        ref_yes = sorted(t for t, ok in ref_t[1].items() if ok)
        if mine_t:
            mine_yes = sorted(t for t, ok in mine_t[1].items() if ok)
            print(f"  已經設了（可下載 {len(mine_yes)} 個），不動。跟 {ref['attributes']['name']} 比：")
            print(f"    多的：{' '.join(sorted(set(mine_yes) - set(ref_yes))) or '沒有'}")
            print(f"    少的：{' '.join(sorted(set(ref_yes) - set(mine_yes))) or '沒有'}")
        else:
            drop = {t.strip().upper() for t in (args.exclude_territories or "").split(",") if t.strip()}
            if drop:
                ref_t = (ref_t[0], {t: (ok and t not in drop) for t, ok in ref_t[1].items()})
                ref_yes = sorted(t for t, ok in ref_t[1].items() if ok)
                print(f"  照 {ref['attributes']['name']}，但拿掉：{' '.join(sorted(drop))}")
            territory_plan = ref_t
            print(f"  [新增] 照 {ref['attributes']['name']}：可下載 {len(ref_yes)} 個、"
                  f"不上架 {len(ref_t[1]) - len(ref_yes)} 個、新地區自動上架 {ref_t[0]}")
            print(f"    可下載：{' '.join(ref_yes)}")
            changes += 1

    if not args.apply:
        print(f"\n只讀模式，沒寫任何東西。要改的有 {changes} 處；確認後加 --apply 再跑。")
        return

    # ── 寫入 ──
    for loc in LOCALES:
        attrs = {k: copy[loc][k] for k in INFO_FIELDS if copy[loc].get(k)}
        iloc = info_locs(asc, info["id"])
        if loc in iloc:
            cur = iloc[loc]
            d = {k: v for k, v in attrs.items() if cur["attributes"].get(k) != v}
            if d:
                asc.call("PATCH", f"/v1/appInfoLocalizations/{cur['id']}",
                         {"data": {"type": "appInfoLocalizations", "id": cur["id"], "attributes": d}})
                print(f"  {loc} App 資訊：改 {', '.join(d)}")
        else:
            asc.call("POST", "/v1/appInfoLocalizations", {"data": {
                "type": "appInfoLocalizations", "attributes": {"locale": loc, **attrs},
                "relationships": {"appInfo": {"data": {"type": "appInfos", "id": info["id"]}}}}})
            print(f"  {loc} App 資訊：新增語系")
        # 新增 App 資訊語系時，Apple 會順手建同語系的版本語系：先重讀再決定 PATCH 還是 POST（豆鍵踩過）
        vloc = version_locs(asc, version["id"])
        attrs = {k: copy[loc][k] for k in VERSION_FIELDS if copy[loc].get(k)}
        if loc in vloc:
            cur = vloc[loc]
            d = {k: v for k, v in attrs.items() if cur["attributes"].get(k) != v}
            if d:
                asc.call("PATCH", f"/v1/appStoreVersionLocalizations/{cur['id']}",
                         {"data": {"type": "appStoreVersionLocalizations", "id": cur["id"], "attributes": d}})
                print(f"  {loc} 版本：改 {', '.join(d)}")
        else:
            asc.call("POST", "/v1/appStoreVersionLocalizations", {"data": {
                "type": "appStoreVersionLocalizations", "attributes": {"locale": loc, **attrs},
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version["id"]}}}}})
            print(f"  {loc} 版本：新增語系")

    rels = {}
    for k, rel in (("primary", "primaryCategory"), ("secondary", "secondaryCategory")):
        if settings.get(k) and cur_cat[k] != settings[k]:
            rels[rel] = {"data": {"type": "appCategories", "id": settings[k]}}
    if rels:
        asc.call("PATCH", f"/v1/appInfos/{info['id']}",
                 {"data": {"type": "appInfos", "id": info["id"], "relationships": rels}})
        print(f"  類別：改 {', '.join(rels)}")
    if age_diff:
        asc.call("PATCH", f"/v1/ageRatingDeclarations/{age['id']}",
                 {"data": {"type": "ageRatingDeclarations", "id": age["id"], "attributes": age_diff}})
        print(f"  年齡分級：改 {len(age_diff)} 題")
    vattrs = {}
    if settings.get("copyright") and version["attributes"].get("copyright") != settings["copyright"]:
        vattrs["copyright"] = settings["copyright"]
    if release_type and version["attributes"].get("releaseType") != release_type:
        vattrs["releaseType"] = release_type
    if vattrs:
        asc.call("PATCH", f"/v1/appStoreVersions/{version['id']}", {"data": {
            "type": "appStoreVersions", "id": version["id"], "attributes": vattrs}})
        print(f"  版本設定：改 {', '.join(vattrs)}")
    if args.content_rights:
        want = "USES_THIRD_PARTY_CONTENT" if args.content_rights == "uses" else "DOES_NOT_USE_THIRD_PARTY_CONTENT"
        if app["attributes"].get("contentRightsDeclaration") != want:
            asc.call("PATCH", f"/v1/apps/{app['id']}", {"data": {
                "type": "apps", "id": app["id"], "attributes": {"contentRightsDeclaration": want}}})
            print("  第三方內容宣告：寫入")
    if price_point:
        asc.call("POST", "/v1/appPriceSchedules", {
            "data": {"type": "appPriceSchedules", "relationships": {
                "app": {"data": {"type": "apps", "id": app["id"]}},
                "baseTerritory": {"data": {"type": "territories", "id": "TWN"}},
                "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
            "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None},
                          "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": price_point}}}}]})
        print("  價格：設成免費")
    if territory_plan:
        new_ok, table = territory_plan
        ids = sorted(table)
        asc.call("POST", "/v2/appAvailabilities", {
            "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": bool(new_ok)},
                     "relationships": {
                         "app": {"data": {"type": "apps", "id": app["id"]}},
                         "territoryAvailabilities": {"data": [{"type": "territoryAvailabilities", "id": f"${{{t}}}"}
                                                              for t in ids]}}},
            "included": [{"type": "territoryAvailabilities", "id": f"${{{t}}}", "attributes": {"available": table[t]},
                          "relationships": {"territory": {"data": {"type": "territories", "id": t}}}} for t in ids]})
        print(f"  上架地區：設好 {len(ids)} 個地區")

    # ── 重讀比對 ──
    print("\n寫完，重新讀一次比對：")
    vloc, iloc = version_locs(asc, version["id"]), info_locs(asc, info["id"])
    bad = 0
    for loc in LOCALES:
        cur = {**((iloc.get(loc) or {}).get("attributes") or {}), **((vloc.get(loc) or {}).get("attributes") or {})}
        for k in INFO_FIELDS + VERSION_FIELDS:
            if copy[loc].get(k):
                ok = cur.get(k) == copy[loc][k]
                bad += not ok
                print(f"  {'OK ' if ok else '不符'} {loc} {k}（{len(copy[loc][k])} 字）")
    info_now = asc.call("GET", f"/v1/appInfos/{info['id']}?include=primaryCategory,secondaryCategory")["data"]
    for k, rel in (("primary", "primaryCategory"), ("secondary", "secondaryCategory")):
        if settings.get(k):
            ok = rel_id(info_now, rel) == settings[k]
            bad += not ok
            print(f"  {'OK ' if ok else '不符'} {rel} = {settings[k]}")
    if vattrs:
        now = asc.call("GET", f"/v1/appStoreVersions/{version['id']}")["data"]["attributes"]
        for k, v in vattrs.items():
            ok = now.get(k) == v
            bad += not ok
            print(f"  {'OK ' if ok else '不符'} 版本 {k} = {v}")
    if age_diff:
        now = asc.call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]["attributes"]
        wrong = [k for k, v in AGE_RATING.items() if now.get(k) != v]
        bad += bool(wrong)
        print(f"  {'OK ' if not wrong else '不符'} 年齡分級問卷{'：' + ', '.join(wrong) if wrong else ''}")
    if price_point:
        have = current_prices(asc, app["id"]) or []
        ok = any(float(p or "nan") == 0 for _, p in have)
        bad += not ok
        print(f"  {'OK ' if ok else '不符'} 價格：{have}")
    if territory_plan:
        now = territories(asc, app["id"])
        ok = bool(now) and {t for t, v in now[1].items() if v} == {t for t, v in territory_plan[1].items() if v}
        bad += not ok
        print(f"  {'OK ' if ok else '不符'} 上架地區")
    if bad:
        sys.exit(f"{bad} 項跟定稿對不上")
    print("\n全部跟定稿一致。截圖、審查資訊、build 沒動，也沒送審。")


if __name__ == "__main__":
    main()
