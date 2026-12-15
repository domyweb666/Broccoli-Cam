# 花椰菜相機：讀 App Store Connect 的現況，只讀不寫。
# 在 GitHub Actions 跑（.github/workflows/asc-status.yml：推 asc-status 分支，或手動執行）。
# 印出：App 紀錄、App Store 版本、build、App 資訊（類別、年齡分級）、價格、上架地區、
# 各語系的文案、截圖、審查資訊、送審單，最後一張 1.0 送審前檢查表。
# 參考：同一組金鑰讀豆鍵（org.domyweb.bigkeyboard）的價格、上架地區、版權字樣。
#
# repo 是公開的，這份紀錄任何人都看得到：審查聯絡人只印「有填／沒填」，不印內容。
# 用 ASC() 唯讀模式：GET 以外的請求在 asc_api.py 就會被擋下。
import json
import sys
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from asc_api import (  # noqa: E402
    AGE_RATING_QUESTIONS, ASC, ASCError, BUNDLE_ID, CATEGORIES, EDITABLE, LOCALES, PRIMARY,
    REFERENCE_BUNDLE_ID, SCREENSHOT_SIZES, VERSION, find_app, ios_versions, istate, rel_id, vstate,
)

sys.stdout.reconfigure(encoding="utf-8")
CHECK = []  # (OK?, 項目, 說明)


def check(ok, item, note=""):
    CHECK.append((bool(ok), item, note))


def head(title):
    print(f"\n== {title}")


def safe(title, fn, *args):
    """一段讀不到不影響其他段：印出 Apple 回的錯誤，繼續往下"""
    try:
        return fn(*args)
    except ASCError as e:
        print(f"  !! {title} 讀不到：{e.status} {e.text[:300]}")
        return None


def cat_name(cid):
    return f"{CATEGORIES[cid][0]}（{cid}）" if cid in CATEGORIES else (cid or "沒設定")


def show_app(app):
    a = app["attributes"]
    head("App 紀錄")
    print(f"  名稱：{a.get('name')}｜Apple ID：{app['id']}｜bundle id：{a.get('bundleId')}")
    print(f"  主要語系：{a.get('primaryLocale')}｜SKU：{a.get('sku')}")
    print(f"  第三方內容宣告（contentRightsDeclaration）：{a.get('contentRightsDeclaration') or '沒填'}")
    print(f"  曾經是兒童類 app（isOrEverWasMadeForKids）：{a.get('isOrEverWasMadeForKids')}")
    check(a.get("primaryLocale") == PRIMARY, "主要語系是繁中", a.get("primaryLocale") or "")
    check(a.get("contentRightsDeclaration"), "第三方內容宣告", a.get("contentRightsDeclaration") or "沒填（第一次送審必填）")


def show_versions(asc, app):
    head("App Store 版本（iOS）")
    vs = ios_versions(asc, app["id"])
    if not vs:
        print("  一個版本都沒有")
    for v in vs:
        a = v["attributes"]
        b = asc.call("GET", f"/v1/appStoreVersions/{v['id']}/build", allow_404=True)
        bd = (b or {}).get("data")
        build = f"build {bd['attributes'].get('version')}" if bd else "沒選"
        print(f"  {a.get('versionString')}｜狀態 {vstate(v)}（appStoreState {a.get('appStoreState')}）"
              f"｜建立 {(a.get('createdDate') or '')[:10]}｜發布方式 {a.get('releaseType')}"
              f"｜版權：{a.get('copyright') or '（空）'}｜已選 {build}")
    return vs


def show_builds(asc, app):
    head("Build（最近 10 個）")
    j = asc.call("GET", f"/v1/builds?filter[app]={app['id']}&sort=-uploadedDate&limit=10&include=preReleaseVersion")
    pre = {x["id"]: x["attributes"].get("version") for x in j.get("included") or [] if x["type"] == "preReleaseVersions"}
    total = ((j.get("meta") or {}).get("paging") or {}).get("total")
    print(f"  總共 {total} 個")
    for b in j.get("data") or []:
        a = b["attributes"]
        enc = a.get("usesNonExemptEncryption")
        print(f"  build {a.get('version'):>4}｜版本 {pre.get(rel_id(b, 'preReleaseVersion'))}｜{a.get('processingState')}"
              f"｜上傳 {(a.get('uploadedDate') or '')[:16]}｜過期 {'是' if a.get('expired') else '否'}"
              f"（到期 {(a.get('expirationDate') or '')[:10]}）｜加密問題 {'未答' if enc is None else enc}"
              f"｜最低 iOS {a.get('minOsVersion')}")
    builds = [(b, pre.get(rel_id(b, "preReleaseVersion"))) for b in j.get("data") or []]
    ok = [b for b, ver in builds if ver == VERSION and b["attributes"].get("processingState") == "VALID"
          and not b["attributes"].get("expired")]
    check(ok, f"有版本號 {VERSION}、處理完成、沒過期的 build",
          f"build {ok[0]['attributes']['version']}" if ok else "目前的 build 版本號都不是 " + VERSION)
    return builds


def show_age_rating(asc, info_id):
    d = asc.call("GET", f"/v1/appInfos/{info_id}/ageRatingDeclaration", allow_404=True)
    a = ((d or {}).get("data") or {}).get("attributes") or {}
    if not a:
        print("    年齡分級問卷：讀不到（還沒建）")
        check(False, "年齡分級問卷", "讀不到")
        return
    unanswered = [k for k in AGE_RATING_QUESTIONS if a.get(k) is None]
    flagged = {k: a[k] for k in AGE_RATING_QUESTIONS if a.get(k) not in (None, "NONE", False)}
    print(f"    年齡分級問卷：{len(AGE_RATING_QUESTIONS) - len(unanswered)}/{len(AGE_RATING_QUESTIONS)} 題有答")
    if unanswered:
        print(f"      沒答：{'、'.join(AGE_RATING_QUESTIONS[k] for k in unanswered)}")
    print(f"      答「有」的：{', '.join(f'{AGE_RATING_QUESTIONS[k]}={v}' for k, v in flagged.items()) or '沒有'}")
    others = {k: v for k, v in a.items() if k not in AGE_RATING_QUESTIONS and v is not None}
    if others:
        print(f"      其他欄位：{json.dumps(others, ensure_ascii=False)}")
    check(not unanswered, "年齡分級問卷答完", f"還有 {len(unanswered)} 題沒答" if unanswered else "")


def show_app_infos(asc, app):
    head("App 資訊（appInfos：名稱、副標、類別、年齡分級）")
    infos, _ = asc.get_all(f"/v1/apps/{app['id']}/appInfos?include=primaryCategory,secondaryCategory&limit=10")
    out = {}
    for i in infos:
        a = i["attributes"]
        p, s = rel_id(i, "primaryCategory"), rel_id(i, "secondaryCategory")
        print(f"  appInfo {i['id'][:8]}｜狀態 {istate(i)}｜App Store 年齡分級 {a.get('appStoreAgeRating')}")
        print(f"    主要類別：{cat_name(p)}｜次要類別：{cat_name(s)}")
        safe("年齡分級問卷", show_age_rating, asc, i["id"])
        locs, _ = asc.get_all(f"/v1/appInfos/{i['id']}/appInfoLocalizations?limit=50")
        loc_map = {x["attributes"]["locale"]: x["attributes"] for x in locs}
        for loc, la in sorted(loc_map.items()):
            print(f"    語系 {loc}｜名稱：{la.get('name') or '（空）'}｜副標：{la.get('subtitle') or '（空）'}")
            print(f"      隱私權政策網址：{la.get('privacyPolicyUrl') or '（空）'}"
                  f"｜隱私選項網址：{la.get('privacyChoicesUrl') or '（空）'}")
        if istate(i) == "PREPARE_FOR_SUBMISSION" or len(infos) == 1:
            check(p, "主要類別", cat_name(p))
            for loc in LOCALES:
                la = loc_map.get(loc)
                if la is None:
                    check(False, f"App 資訊語系 {loc}", "還沒建")
                    continue
                check(la.get("name"), f"{loc} 名稱", la.get("name") or "空")
                check(la.get("privacyPolicyUrl"), f"{loc} 隱私權政策網址", "")
        out[i["id"]] = (i, loc_map)
    return out


def show_version_detail(asc, v):
    vid = v["id"]
    title = f"版本 {v['attributes']['versionString']}（{vstate(v)}）"
    head(f"{title} 的語系文案（appStoreVersionLocalizations）")
    locs, _ = asc.get_all(f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50")
    loc_map = {x["attributes"]["locale"]: x for x in locs}
    if not loc_map:
        print("  沒有任何語系")
    for loc, x in sorted(loc_map.items()):
        a = x["attributes"]
        desc = a.get("description") or ""
        print(f"  ── {loc}")
        print(f"    關鍵字：{a.get('keywords') or '（空）'}")
        print(f"    宣傳文字：{a.get('promotionalText') or '（空）'}")
        print(f"    支援網址：{a.get('supportUrl') or '（空）'}｜行銷網址：{a.get('marketingUrl') or '（空）'}")
        print(f"    此版本的新功能：{a.get('whatsNew') or '（空）'}")
        print(f"    描述（{len(desc)} 字）：" + ("（空）" if not desc else "\n      " + desc.replace("\n", "\n      ")))
    for loc in LOCALES:
        a = (loc_map.get(loc) or {}).get("attributes") or {}
        check(loc in loc_map, f"版本語系 {loc}", "" if loc in loc_map else "還沒建")
        if loc in loc_map:
            check(a.get("description"), f"{loc} 描述", f"{len(a.get('description') or '')} 字")
            check(a.get("keywords"), f"{loc} 關鍵字", "")
            check(a.get("supportUrl"), f"{loc} 支援網址", "")

    head(f"{title} 的截圖（舊版 API：appScreenshotSets）")
    want = {t for t, _ in SCREENSHOT_SIZES.values()}
    primary_types = set()
    for loc, x in sorted(loc_map.items()):
        sets, _ = asc.get_all(f"/v1/appStoreVersionLocalizations/{x['id']}/appScreenshotSets?limit=50")
        if not sets:
            print(f"  {loc}：沒有截圖組")
        for s in sets:
            t = s["attributes"]["screenshotDisplayType"]
            shots, _ = asc.get_all(f"/v1/appScreenshotSets/{s['id']}/appScreenshots?limit=50")
            states = sorted({((y["attributes"].get("assetDeliveryState") or {}).get("state") or "?") for y in shots})
            print(f"  {loc}：{t} {len(shots)} 張（{', '.join(states) or '—'}）")
            if loc == PRIMARY and shots and t in want:
                primary_types.add(t)
    check(primary_types, "繁中 iPhone 截圖（APP_IPHONE_67 或 APP_IPHONE_61）",
          "、".join(sorted(primary_types)) or "沒有")
    check("APP_IPHONE_61" in primary_types, "繁中 6.3 吋截圖（Apple 規格頁現在寫的必備尺寸）",
          "有" if "APP_IPHONE_61" in primary_types else "沒有；只傳 6.9 吋能不能過要看後台")

    head(f"{title} 的審查資訊（appStoreReviewDetail；聯絡人只說有沒有填）")
    d = asc.call("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail", allow_404=True)
    detail = (d or {}).get("data")
    if not detail:
        print("  還沒建審查資訊")
        check(False, "審查聯絡人", "沒建")
        check(False, "審查備註", "沒建")
        return loc_map
    a = detail["attributes"]
    filled = lambda k: "有" if a.get(k) else "沒有"  # noqa: E731
    print(f"  聯絡人名字 {filled('contactFirstName')}｜姓氏 {filled('contactLastName')}"
          f"｜電話 {filled('contactPhone')}｜Email {filled('contactEmail')}")
    print(f"  需要示範帳號：{a.get('demoAccountRequired')}｜示範帳號 {filled('demoAccountName')}")
    notes = a.get("notes") or ""
    print(f"  備註：{len(notes)} 字、{len(notes.encode('utf-8'))} bytes")
    att, _ = asc.get_all(f"/v1/appStoreReviewDetails/{detail['id']}/appStoreReviewAttachments?limit=50")
    for x in att:
        xa = x["attributes"]
        print(f"  附件：{xa.get('fileName')}（{xa.get('fileSize')} bytes，"
              f"{(xa.get('assetDeliveryState') or {}).get('state')}）")
    if not att:
        print("  附件：沒有")
    contact = all(a.get(k) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"))
    check(contact, "審查聯絡人四欄", "" if contact else "有欄位沒填")
    check(notes, "審查備註", f"{len(notes)} 字")
    check(att, "審查附件（操作影片）", f"{len(att)} 個")
    return loc_map


def show_price(asc, app, label=""):
    head(f"{label}價格（appPriceSchedule）")
    j = asc.call("GET", f"/v1/apps/{app['id']}/appPriceSchedule?include=baseTerritory", allow_404=True)
    sched = (j or {}).get("data")
    if not sched:
        print("  沒設定價格")
        return None
    base = rel_id(sched, "baseTerritory")
    try:
        prices, inc = asc.get_all(f"/v1/appPriceSchedules/{sched['id']}/manualPrices"
                                  f"?include=appPricePoint,territory&limit=50")
    except ASCError as e:
        if e.status != 404:
            raise
        # 沒設過價格的 app：價格表讀得到一個空殼，但裡面的價格是 404
        print(f"  沒設定價格（基準地區 {base or '沒設'}，價格表是空的）")
        return None
    points = {x["id"]: x["attributes"] for x in inc if x["type"] == "appPricePoints"}
    print(f"  基準地區：{base}")
    for p in prices:
        pa = p["attributes"]
        pp = points.get(rel_id(p, "appPricePoint")) or {}
        print(f"  {rel_id(p, 'territory') or base}：售價 {pp.get('customerPrice')}（實拿 {pp.get('proceeds')}）"
              f"｜開始 {pa.get('startDate') or '一開始'}｜結束 {pa.get('endDate') or '沒有'}")
    if not prices:
        print("  有價格表，但沒有手動設定的價格")
    return sched


def show_availability(asc, app, label=""):
    head(f"{label}上架地區（appAvailabilityV2）")
    j = asc.call("GET", f"/v1/apps/{app['id']}/appAvailabilityV2", allow_404=True)
    av = (j or {}).get("data")
    if not av:
        print("  沒設定上架地區")
        return None
    rows, _ = asc.get_all(f"/v2/appAvailabilities/{av['id']}/territoryAvailabilities?include=territory&limit=200")
    yes = sorted(rel_id(r, "territory") or "?" for r in rows if r["attributes"].get("available"))
    no = sorted(rel_id(r, "territory") or "?" for r in rows if not r["attributes"].get("available"))
    print(f"  新地區自動上架：{av['attributes'].get('availableInNewTerritories')}")
    print(f"  可下載 {len(yes)} 個：{' '.join(yes)}")
    print(f"  不上架 {len(no)} 個：{' '.join(no) or '沒有'}")
    pre = [rel_id(r, "territory") for r in rows if r["attributes"].get("preOrderEnabled")]
    if pre:
        print(f"  開預購：{' '.join(pre)}")
    statuses = {}
    for r in rows:
        for s in r["attributes"].get("contentStatuses") or []:
            statuses.setdefault(s, []).append(rel_id(r, "territory"))
    for s, ts in sorted(statuses.items()):
        if s != "AVAILABLE":
            print(f"  狀態 {s}：{len(ts)} 個（{' '.join(sorted(ts)[:20])}{' ⋯' if len(ts) > 20 else ''}）")
    return yes


def show_submissions(asc, app):
    head("送審單（reviewSubmissions）")
    data, _ = asc.get_all(f"/v1/reviewSubmissions?filter[app]={app['id']}&limit=20")
    for s in data:
        a = s["attributes"]
        print(f"  {s['id'][:8]}｜{a.get('platform')}｜{a.get('state')}｜送出 {(a.get('submittedDate') or '還沒')[:16]}")
    if not data:
        print("  沒有")


def show_asset_library(asc, app):
    head("新版素材 API（App Asset Library，只讀來對照）")
    lib = asc.call("GET", f"/v1/apps/{app['id']}/assetLibrary", allow_404=True)
    print(f"  這個 App 的素材庫：{'有' if (lib or {}).get('data') else '沒有／讀不到'}")
    ref = asc.call("GET", "/v1/appAssetLibraryRefData?fields[appAssetLibraryRefData]=placementProfileGroups,displayClasses",
                   allow_404=True)
    for d in (ref or {}).get("data") or []:
        a = d.get("attributes") or {}
        groups = [g for g in a.get("placementProfileGroups") or [] if "IPHONE" in json.dumps(g)]
        print(f"  iPhone 的放置群組 {len(groups)} 個：")
        for g in groups[:12]:
            print(f"    {json.dumps(g, ensure_ascii=False)[:220]}")


def show_reference(asc):
    head(f"參考：豆鍵（{REFERENCE_BUNDLE_ID}）")
    ref = find_app(asc, REFERENCE_BUNDLE_ID)
    a = ref["attributes"]
    print(f"  名稱：{a.get('name')}｜主要語系：{a.get('primaryLocale')}")
    vs = ios_versions(asc, ref["id"])
    for v in vs[:4]:
        print(f"  版本 {v['attributes'].get('versionString')}：{vstate(v)}｜版權：{v['attributes'].get('copyright')}")
    safe("豆鍵價格", show_price, asc, ref, "豆鍵 ")
    safe("豆鍵上架地區", show_availability, asc, ref, "豆鍵 ")


def main():
    asc = ASC()  # 唯讀
    app = find_app(asc, BUNDLE_ID)
    show_app(app)
    versions = safe("版本", show_versions, asc, app) or []
    safe("build", show_builds, asc, app)
    safe("App 資訊", show_app_infos, asc, app)
    target = [v for v in versions if v["attributes"].get("versionString") == VERSION]
    check(target and vstate(target[0]) in EDITABLE, f"版本 {VERSION} 在可以編輯的狀態",
          vstate(target[0]) if target else "沒有這個版本")
    for v in target or [v for v in versions if vstate(v) in EDITABLE][:1]:
        safe("版本細節", show_version_detail, asc, v)
        check(v["attributes"].get("copyright"), "版權字樣（copyright）", v["attributes"].get("copyright") or "空")
    check(safe("價格", show_price, asc, app), "價格", "")
    check(safe("上架地區", show_availability, asc, app), "上架地區", "")
    safe("送審單", show_submissions, asc, app)
    safe("素材庫", show_asset_library, asc, app)
    safe("豆鍵", show_reference, asc)

    head(f"{VERSION} 送審前檢查（只看 API 讀得到的；App 隱私問卷 API 讀不到，要到網站看）")
    for ok, item, note in CHECK:
        print(f"  [{'OK' if ok else '缺'}] {item}{'：' + note if note else ''}")
    print(f"\n  {sum(ok for ok, _, _ in CHECK)}/{len(CHECK)} 項 OK。這支只讀，什麼都沒改。")


if __name__ == "__main__":
    main()
