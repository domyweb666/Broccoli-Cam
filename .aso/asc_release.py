# 河馬相機：送審前最後一段——審查資訊（聯絡人、備註）、審查附件（操作影片）、選 build、送審。
# 改版（1.1 之後）另外寫「此版本的新功能」、描述有改也寫，跟豆鍵的 asc_release.py 一樣。
# 在 GitHub Actions 跑（.github/workflows/asc-release.yml，推 asc-release 分支觸發），金鑰用 repo secrets。
#
# 兩條路，看後台有沒有上架過的版本自動分：
#   1.0 第一次上架（豆鍵的 1.0 是在網站手動做的，這條是新補的）：
#     審查備註＝.aso/審查備註.md 的第一個沒標語言的程式碼區塊（上限 4000 bytes）
#     聯絡人＝repo secrets／參數／--contact-from 另一個 app（都沒有就不動，送審前檢查會擋）
#     App 沒有登入 → demoAccountRequired 設 false；1.0 不能填「此版本的新功能」
#   改版（有上架過的版本）：照豆鍵
#     .aso/<版本>-送審稿.md：第 1 個區塊＝繁中新功能說明、第 2 個＝英文（英國）、第 3 個＝審查備註最前面要加的段落
#     審查備註＝這次的段落＋上一個上架版本的備註；聯絡人從上一版帶；缺的語系照上一版補
#     描述（05-素材文案.md、04-英國英文.md）跟後台不一樣才寫，一次改超過 DESCRIPTION_MAX_CHANGED 行就停
# 審查附件：.aso/審查附件/ 裡的檔案（mp4、mov、m4v、png、jpg、pdf），後台沒有同名同大小的才傳。
#   repo 是公開的，放進 repo 的影片任何人都看得到：錄影裡不要有私人畫面，不想公開就到網站上傳。
#
# 預設只讀：讀後台、印出會寫什麼，什麼都不寫。
#   --apply               寫審查資訊、傳附件、（改版）寫新功能說明；有 --build 就選那個 build。不送審
#   --build 31            要用的 build 號（版本號要是 VERSION、處理完成、沒過期、加密問題答過）
#   --submit-for-review   真的送審：要同時有 --apply、--build，送審前檢查全過才送。送出去收不回，只能撤回
#   --withdraw            先撤回審查中的提交單（送出後才發現要改時用），要有 --apply
#   --release-type after-approval   只改發布方式就結束（after-approval＝審過自動上架、manual＝自己按發布），
#                         等審查、審查中也能用，不撤回、不動別的。要有 --apply 才寫
# 推分支觸發時，旗標寫在 commit 訊息：[asc-apply]、[asc: --build 31]、[asc-submit-for-review]。
#
# 聯絡人不寫死、不印到紀錄（repo 公開），從這三個地方拿（前面的優先）：
#   參數 --contact-first-name／--contact-last-name／--contact-phone／--contact-email（本機用；工作流程裡別用，會出現在紀錄）
#   環境變數 ASC_REVIEW_FIRST_NAME／ASC_REVIEW_LAST_NAME／ASC_REVIEW_PHONE／ASC_REVIEW_EMAIL（工作流程從 repo secrets 帶）
#   --contact-from org.domyweb.bigkeyboard：照那個 app 最新一版的審查聯絡人（同一個團隊，金鑰讀得到）
import argparse
import difflib
import hashlib
import os
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from asc_api import (  # noqa: E402
    AGE_RATING_QUESTIONS, ASC, ASCError, BUNDLE_ID, EDITABLE, HERE, LIVE, LOCALES, NOTES_MAX_BYTES, PRIMARY,
    FIRST_RELEASE, RENAME_FROM, SCREENSHOT_SIZES, VERSION, stop_if_pending_release, CopyMissing, editable_app_info, find_app, have_credentials, info_locs,
    ios_versions, load_copy, md_blocks, parse_known, rel_id, review_detail, version_locs, vstate,
)

sys.stdout.reconfigure(encoding="utf-8")

# ── 改版才用到的設定（照豆鍵）──
# 後台如果還留著這些版本號的草稿，直接改名成 VERSION
# RENAME_FROM 在 asc_api.py
# 上一版的審查備註最前面如果是這些版本加的段落，先拿掉再加這次的（上限 4000 bytes，每版都往前加會放不下）
DROP_NOTES_FROM = ()
# 描述一次最多改幾行（新舊各算一行）
DESCRIPTION_MAX_CHANGED = 4
# 發布方式（跟 asc_push.py 一樣；那支在審查中不寫，所以送審後要改從這裡）
RELEASE_TYPES = {"manual": "MANUAL", "after-approval": "AFTER_APPROVAL"}
# 新語系要從上一版帶過來的欄位
COPY_FIELDS = ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl")

CONTACT_FIELDS = ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")
CONTACT_ENV = {"contactFirstName": "ASC_REVIEW_FIRST_NAME", "contactLastName": "ASC_REVIEW_LAST_NAME",
               "contactPhone": "ASC_REVIEW_PHONE", "contactEmail": "ASC_REVIEW_EMAIL"}
ATTACH_DIR = HERE / "審查附件"
ATTACH_EXT = (".mp4", ".mov", ".m4v", ".png", ".jpg", ".jpeg", ".pdf")


def parse_args():
    p = argparse.ArgumentParser(description="河馬相機：審查資訊、附件、選 build、送審")
    p.add_argument("--apply", action="store_true", help="真的寫入（不加就只讀）")
    p.add_argument("--dry-run", action="store_true", help="只讀（預設就是）")
    p.add_argument("--build", help="要用的 build 號")
    p.add_argument("--submit-for-review", action="store_true", help="真的送審（要有 --apply 和 --build）")
    p.add_argument("--withdraw", action="store_true", help="先撤回審查中的提交單（要有 --apply）")
    p.add_argument("--release-type", choices=sorted(RELEASE_TYPES), help="只改發布方式就結束，審查中也能用")
    p.add_argument("--contact-from", metavar="BUNDLE_ID", help="照這個 app 最新一版的審查聯絡人")
    for k in ("first-name", "last-name", "phone", "email"):
        p.add_argument(f"--contact-{k}")
    a = parse_known(p, tokens={"[asc-submit-for-review]": "--submit-for-review"})
    if a.apply and a.dry_run:
        p.error("--apply 跟 --dry-run 只能選一個")
    if a.submit_for_review and not (a.apply and a.build):
        p.error("--submit-for-review 要同時有 --apply 和 --build")
    if a.withdraw and not a.apply:
        p.error("--withdraw 要有 --apply")
    if a.release_type and (a.build or a.submit_for_review or a.withdraw):
        p.error("--release-type 要單獨跑，不能跟 --build、--submit-for-review、--withdraw 一起用")
    return a


def blocks(name):
    return [b for _, b in md_blocks(name)]


def load_first_notes():
    found = md_blocks("審查備註.md")
    if not found:
        raise CopyMissing(".aso/審查備註.md 裡沒有沒標語言的程式碼區塊")
    head, notes = found[0]
    if len(found) > 1:
        print(f"  （審查備註.md 有 {len(found)} 個區塊，用第一個〈{head}〉）")
    return head, notes


def use_full_copy():
    """第一次上架，或這一版沒有 {VERSION}-送審稿.md：備註用整份 審查備註.md，文案和新功能說明由 asc_push.py 寫。"""
    return FIRST_RELEASE or not Path(__file__).with_name(f"{VERSION}-送審稿.md").exists()


def load_update_text():
    b = blocks(f"{VERSION}-送審稿.md")
    if len(b) < 3:
        raise CopyMissing(f".aso/{VERSION}-送審稿.md 要有 3 個程式碼區塊（繁中新功能、英文新功能、審查備註段落）")
    return {"zh-Hant": b[0], "en-GB": b[1]}, b[2]


def contact_inputs(args):
    cli = {"contactFirstName": args.contact_first_name, "contactLastName": args.contact_last_name,
           "contactPhone": args.contact_phone, "contactEmail": args.contact_email}
    out = {}
    for k in CONTACT_FIELDS:
        v = cli[k] or os.environ.get(CONTACT_ENV[k])
        if v and v.strip():
            out[k] = v.strip()
    return out


def contact_from_app(asc, bundle_id):
    ref = find_app(asc, bundle_id)
    for v in ios_versions(asc, ref["id"]):
        a = (review_detail(asc, v["id"]) or {}).get("attributes") or {}
        got = {k: a[k] for k in CONTACT_FIELDS if a.get(k)}
        if len(got) == len(CONTACT_FIELDS):
            return got, f"{ref['attributes']['name']} {v['attributes']['versionString']}"
    return {}, None


def local_attachments():
    if not ATTACH_DIR.is_dir():
        return []
    return sorted(p for p in ATTACH_DIR.iterdir() if p.suffix.lower() in ATTACH_EXT)


def previous_version(vs):
    for v in vs:  # 已經照建立時間新到舊排好
        if v["attributes"]["versionString"] != VERSION and vstate(v) in LIVE:
            return v
    return None


def changed_lines(current, target):
    return [line for line in difflib.unified_diff(current.splitlines(), target.splitlines(), lineterm="", n=0)
            if line[:1] in "+-" and line[:3] not in ("+++", "---")]


def find_build(asc, app_id, number):
    j = asc.call("GET", f"/v1/builds?filter[app]={app_id}&filter[version]={number}&include=preReleaseVersion&limit=20")
    pre = {x["id"]: x["attributes"].get("version") for x in j.get("included") or [] if x["type"] == "preReleaseVersions"}
    for b in j.get("data") or []:
        if pre.get(rel_id(b, "preReleaseVersion")) == VERSION:
            return b, None
    return None, sorted(set(pre.values()))


def build_problems(b):
    a = b["attributes"]
    out = []
    if a.get("processingState") != "VALID":
        out.append(f"還在處理（{a.get('processingState')}），等 Apple 處理完再跑")
    if a.get("expired"):
        out.append("已經過期")
    if a.get("usesNonExemptEncryption") is None:
        out.append("加密問題還沒答（Info.plist 有 ITSAppUsesNonExemptEncryption 就不會這樣）")
    return out


def sync_attachments(asc, detail_id, files, apply):
    remote = []
    if detail_id:
        remote, _ = asc.get_all(f"/v1/appStoreReviewDetails/{detail_id}/appStoreReviewAttachments?limit=50")
    by_name = {x["attributes"].get("fileName"): x for x in remote}
    for f in files:
        size = f.stat().st_size
        r = by_name.get(f.name)
        state = ((r or {}).get("attributes") or {}).get("assetDeliveryState") or {}
        if r and r["attributes"].get("fileSize") == size and state.get("state") == "COMPLETE":
            print(f"  附件 {f.name}：後台已經有同一個，不傳")
            continue
        print(f"  附件 {f.name}（{size // 1024} KB）：{'換掉後台那個' if r else '要傳'}")
        if not apply:
            continue
        if r:
            asc.call("DELETE", f"/v1/appStoreReviewAttachments/{r['id']}")
        data = f.read_bytes()
        res = asc.call("POST", "/v1/appStoreReviewAttachments", {"data": {
            "type": "appStoreReviewAttachments", "attributes": {"fileName": f.name, "fileSize": len(data)},
            "relationships": {"appStoreReviewDetail": {"data": {"type": "appStoreReviewDetails", "id": detail_id}}}}})["data"]
        asc.upload_parts(res["attributes"]["uploadOperations"], data)
        asc.call("PATCH", f"/v1/appStoreReviewAttachments/{res['id']}", {"data": {
            "type": "appStoreReviewAttachments", "id": res["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
        for _ in range(120):
            st = (asc.call("GET", f"/v1/appStoreReviewAttachments/{res['id']}")["data"]["attributes"]
                  .get("assetDeliveryState") or {})
            if st.get("state") in ("COMPLETE", "FAILED"):
                break
            time.sleep(5)
        if st.get("state") != "COMPLETE":
            sys.exit(f"!! 附件 {f.name} 沒處理成功：{st}")
        print(f"  附件 {f.name}：傳好了")
    extra = sorted(set(by_name) - {f.name for f in files})
    if extra:
        print(f"  後台另外還有附件（沒動）：{'、'.join(extra)}")


def write_review(asc, version_id, attrs, apply):
    """建或改審查資訊。聯絡人只印「哪幾欄要改」，不印內容"""
    d = review_detail(asc, version_id)
    secret = set(CONTACT_FIELDS)
    if d:
        diff = {k: v for k, v in attrs.items() if d["attributes"].get(k) != v}
        names = [("聯絡人 " + k) if k in secret else k for k in diff]
        print(f"  審查資訊：{'要改 ' + '、'.join(names) if diff else '已經一樣'}")
        if diff and apply:
            asc.call("PATCH", f"/v1/appStoreReviewDetails/{d['id']}", {"data": {
                "type": "appStoreReviewDetails", "id": d["id"], "attributes": diff}})
        return d["id"]
    print(f"  審查資訊：後台還沒有，要建（{len([k for k in attrs if k in secret])} 欄聯絡人、備註 {len(attrs.get('notes') or '')} 字）")
    if not apply:
        return None
    return asc.call("POST", "/v1/appStoreReviewDetails", {"data": {
        "type": "appStoreReviewDetails", "attributes": attrs,
        "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}})["data"]["id"]


def preflight(asc, app, version, build_id):
    """送審前檢查（只讀）。回傳缺的東西"""
    miss = []
    if not app["attributes"].get("contentRightsDeclaration"):
        miss.append("第三方內容宣告（asc_push.py --content-rights）")
    if not version["attributes"].get("copyright"):
        miss.append("版權字樣（asc_push.py --copyright）")
    vloc = version_locs(asc, version["id"])
    info, _ = editable_app_info(asc, app["id"])
    iloc = info_locs(asc, info["id"]) if info else {}
    for loc in LOCALES:
        va = (vloc.get(loc) or {}).get("attributes") or {}
        ia = (iloc.get(loc) or {}).get("attributes") or {}
        for k in ("description", "keywords", "supportUrl"):
            if not va.get(k):
                miss.append(f"{loc} {k}")
        for k in ("name", "privacyPolicyUrl"):
            if not ia.get(k):
                miss.append(f"{loc} {k}")
    if info:
        if not rel_id(info, "primaryCategory"):
            miss.append("主要類別")
        age = (asc.call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration", allow_404=True) or {}).get("data")
        if not age or any((age.get("attributes") or {}).get(k) is None for k in AGE_RATING_QUESTIONS):
            miss.append("年齡分級問卷沒答完")
    else:
        miss.append("可以編輯的 App 資訊")
    d = review_detail(asc, version["id"])
    a = (d or {}).get("attributes") or {}
    if not all(a.get(k) for k in CONTACT_FIELDS):
        miss.append("審查聯絡人")
    if not a.get("notes"):
        miss.append("審查備註")
    shots = 0
    want = {t for t, _ in SCREENSHOT_SIZES.values()}
    if PRIMARY in vloc:
        for s in asc.call("GET", f"/v1/appStoreVersionLocalizations/{vloc[PRIMARY]['id']}/appScreenshotSets?limit=50")["data"]:
            if s["attributes"]["screenshotDisplayType"] in want:
                shots += len(asc.call("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots?limit=50")["data"])
    if not shots:
        miss.append("繁中 iPhone 截圖")
    sched = (asc.call("GET", f"/v1/apps/{app['id']}/appPriceSchedule", allow_404=True) or {}).get("data")
    try:
        priced = bool(sched) and bool(asc.call("GET", f"/v1/appPriceSchedules/{sched['id']}/manualPrices?limit=1")["data"])
    except ASCError:
        priced = False
    if not priced:
        miss.append("價格（asc_push.py --price-free 或網站）")
    if not (asc.call("GET", f"/v1/apps/{app['id']}/appAvailabilityV2", allow_404=True) or {}).get("data"):
        miss.append("上架地區（asc_push.py --territories-from 或網站）")
    sel = (asc.call("GET", f"/v1/appStoreVersions/{version['id']}/build", allow_404=True) or {}).get("data")
    if not sel or sel["id"] != build_id:
        miss.append("版本上選的 build")
    return miss


def submit(asc, app_id, version_id):
    """送審。送審前檢查全過才會走到這裡。送出去收不回，只能撤回"""
    opened = asc.call("GET", f"/v1/reviewSubmissions?filter[app]={app_id}&filter[platform]=IOS"
                             "&filter[state]=READY_FOR_REVIEW")["data"]
    if opened:
        sid = opened[0]["id"]
        print("  沿用後台還沒送出的提交單")
    else:
        sid = asc.call("POST", "/v1/reviewSubmissions", {"data": {
            "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]["id"]
    items = asc.call("GET", f"/v1/reviewSubmissions/{sid}/items")["data"]
    if not items:
        asc.call("POST", "/v1/reviewSubmissionItems", {"data": {
            "type": "reviewSubmissionItems",
            "relationships": {
                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sid}},
                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}})
    asc.call("PATCH", f"/v1/reviewSubmissions/{sid}", {"data": {
        "type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
    return asc.call("GET", f"/v1/reviewSubmissions/{sid}")["data"]["attributes"].get("state")


def withdraw(asc, app_id):
    """撤回審查中的提交單，等版本變回可以改（豆鍵的做法）"""
    subs = asc.call("GET", f"/v1/reviewSubmissions?filter[app]={app_id}&filter[platform]=IOS"
                           "&filter[state]=WAITING_FOR_REVIEW,IN_REVIEW")["data"]
    if not subs:
        print("  沒有審查中的提交單，不用撤回")
    for sub in subs:
        asc.call("PATCH", f"/v1/reviewSubmissions/{sub['id']}", {"data": {
            "type": "reviewSubmissions", "id": sub["id"], "attributes": {"canceled": True}}})
        print(f"  已撤回提交單（原本是 {sub['attributes'].get('state')}）")
    for _ in range(30):
        mine = [v for v in ios_versions(asc, app_id) if v["attributes"]["versionString"] == VERSION]
        pending = asc.call("GET", f"/v1/reviewSubmissions?filter[app]={app_id}&filter[platform]=IOS"
                                  "&filter[state]=CANCELING,IN_REVIEW,WAITING_FOR_REVIEW")["data"]
        if mine and vstate(mine[0]) in EDITABLE and not pending:
            print(f"  {VERSION} 現在是 {vstate(mine[0])}，可以改了")
            return
        time.sleep(10)
    sys.exit(f"撤回後等了 5 分鐘，{VERSION} 還不能改。停，到後台看狀態。")


def set_release_type(asc, vs, want, apply):
    """只改 VERSION 的發布方式，改完重讀。已經上架或等著發布的不改"""
    mine = [v for v in vs if v["attributes"]["versionString"] == VERSION]
    if not mine or vstate(mine[0]) not in EDITABLE | {"WAITING_FOR_REVIEW", "IN_REVIEW"}:
        sys.exit(f"{VERSION} 現在是 {vstate(mine[0]) if mine else '沒有這一版'}，不改發布方式。停。")
    v = mine[0]
    print(f"  發布方式：{v['attributes'].get('releaseType')} → {want}")
    if not apply:
        print("\n只讀模式，沒寫任何東西。")
        return
    if v["attributes"].get("releaseType") != want:
        asc.call("PATCH", f"/v1/appStoreVersions/{v['id']}", {"data": {
            "type": "appStoreVersions", "id": v["id"], "attributes": {"releaseType": want}}})
    now = asc.call("GET", f"/v1/appStoreVersions/{v['id']}")["data"]
    print(f"  重讀：{VERSION} 狀態 {vstate(now)}｜發布方式 {now['attributes'].get('releaseType')}")
    if now["attributes"].get("releaseType") != want:
        sys.exit("發布方式沒改成功")


def main():
    args = parse_args()
    files = local_attachments()
    print(f"── 本機：審查附件 {len(files)} 個（.aso/審查附件/）")
    for f in files:
        print(f"  {f.name}（{f.stat().st_size // 1024} KB）")
    if not have_credentials():
        try:
            head, notes = load_first_notes() if use_full_copy() else ("", load_update_text()[1])
            print(f"── 審查備註（{len(notes)} 字、{len(notes.encode('utf-8'))} bytes）\n{notes}")
        except CopyMissing as e:
            print(f"  {e}")
        print("\n沒有金鑰環境變數，只看本機，沒連 Apple。")
        return

    asc = ASC(write=args.apply, submit=args.apply and (args.submit_for_review or args.withdraw))
    app = find_app(asc, BUNDLE_ID)
    print(f"\nApp：{app['attributes']['name']}（{app['id']}）｜模式：{'寫入' if args.apply else '只讀（加 --apply 才寫）'}")
    vs = ios_versions(asc, app["id"])
    for v in vs:
        print(f"  版本 {v['attributes']['versionString']}：{vstate(v)}")
    if args.release_type:
        set_release_type(asc, vs, RELEASE_TYPES[args.release_type], args.apply)
        return
    if args.withdraw:
        withdraw(asc, app["id"])
        vs = ios_versions(asc, app["id"])
    stop_if_pending_release(vs)
    prev = previous_version(vs)
    first = prev is None
    print(f"  {'第一次上架（後台沒有上架過的版本）' if first else '改版，上一版是 ' + prev['attributes']['versionString']}")

    mine = [v for v in vs if v["attributes"]["versionString"] == VERSION]
    if mine and vstate(mine[0]) not in EDITABLE:
        sys.exit(f"{VERSION} 現在是 {vstate(mine[0])}，不能改。停。")
    if not mine:
        editing = [v for v in vs if vstate(v) in EDITABLE]
        if first:
            sys.exit(f"後台沒有 {VERSION}。先跑 asc_push.py。停。")
        if editing and editing[0]["attributes"]["versionString"] not in RENAME_FROM:
            sys.exit(f"後台已經有準備中的版本 {editing[0]['attributes']['versionString']}，不是 {VERSION}。停，請多米確認。")
        if not args.apply:
            print(f"  後台沒有 {VERSION}，--apply 時會{'把 ' + editing[0]['attributes']['versionString'] + ' 改名成' if editing else '建'} {VERSION}。後面先跳過。")
            return
        if editing:
            old = editing[0]
            asc.call("PATCH", f"/v1/appStoreVersions/{old['id']}", {"data": {
                "type": "appStoreVersions", "id": old["id"], "attributes": {"versionString": VERSION}}})
            print(f"  把 {old['attributes']['versionString']} 改名成 {VERSION}")
            mine = [old]
        else:
            mine = [asc.call("POST", "/v1/appStoreVersions", {"data": {
                "type": "appStoreVersions", "attributes": {"platform": "IOS", "versionString": VERSION},
                "relationships": {"app": {"data": {"type": "apps", "id": app["id"]}}}}})["data"]]
            print(f"  建了 {VERSION} 草稿")
    version = mine[0]

    # ── 文案（改版才有：新功能說明、描述）──
    if not (first or use_full_copy()):
        whats_new, paragraph = load_update_text()
        copy, _, _ = load_copy(VERSION)
        prev_loc = version_locs(asc, prev["id"])
        loc = version_locs(asc, version["id"])
        for lc in LOCALES:
            if lc not in loc:
                src = (prev_loc.get(lc) or {}).get("attributes") or {}
                print(f"  {lc}：版本缺這個語系，{'照上一版補' if args.apply else '--apply 時會照上一版補'}")
                if args.apply:
                    asc.call("POST", "/v1/appStoreVersionLocalizations", {"data": {
                        "type": "appStoreVersionLocalizations",
                        "attributes": {"locale": lc, **{k: src[k] for k in COPY_FIELDS if src.get(k)}},
                        "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version["id"]}}}}})
        loc = version_locs(asc, version["id"])
        for lc, text in whats_new.items():
            cur = loc.get(lc)
            same = cur and cur["attributes"].get("whatsNew") == text
            print(f"  {lc} 新功能說明：{'已經一樣' if same else '要寫'}（{len(text)} 字）")
            if cur and not same and args.apply:
                asc.call("PATCH", f"/v1/appStoreVersionLocalizations/{cur['id']}", {"data": {
                    "type": "appStoreVersionLocalizations", "id": cur["id"], "attributes": {"whatsNew": text}}})
            desc = copy.get(lc, {}).get("description")
            if cur and desc:
                diff = changed_lines(cur["attributes"].get("description") or "", desc)
                for line in diff:
                    print(f"    {line[:160]}")
                if len(diff) > DESCRIPTION_MAX_CHANGED:
                    sys.exit(f"{lc} 描述跟後台差了 {len(diff)} 行，超過 {DESCRIPTION_MAX_CHANGED} 行。停，先查為什麼差這麼多。")
                if diff and args.apply:
                    asc.call("PATCH", f"/v1/appStoreVersionLocalizations/{cur['id']}", {"data": {
                        "type": "appStoreVersionLocalizations", "id": cur["id"], "attributes": {"description": desc}}})
                print(f"  {lc} 描述：{'改 ' + str(len(diff)) + ' 行' if diff else '已經一樣'}")

    # ── 審查備註 ──
    notes = None
    try:
        if first or use_full_copy():
            head, notes = load_first_notes()
            print(f"\n── 審查備註（.aso/審查備註.md〈{head}〉）")
        else:
            _, paragraph = load_update_text()
            old = ((review_detail(asc, prev["id"]) or {}).get("attributes") or {}).get("notes") or ""
            for dropped in DROP_NOTES_FROM:
                para = blocks(f"{dropped}-送審稿.md")[2]
                if old.startswith(para):
                    old = old[len(para):].lstrip()
                    print(f"  審查備註：拿掉 {dropped} 加的那段")
            notes = old if old.startswith(paragraph) else (paragraph + "\n\n" + old).strip()
            print("\n── 審查備註（這次的段落＋上一個上架版本的備註）")
    except CopyMissing as e:
        if args.apply:
            sys.exit(f"{e}。審查資訊不寫。")
        print(f"\n── 審查備註：{e}，先跳過")
    if notes is not None:
        size = len(notes.encode("utf-8"))
        print(f"  {len(notes)} 字、{size} bytes（上限 {NOTES_MAX_BYTES} bytes）")
        if not args.apply:
            print("  " + notes.replace("\n", "\n  "))
        if size > NOTES_MAX_BYTES:
            sys.exit(f"審查備註超過 {NOTES_MAX_BYTES} bytes，多了 {size - NOTES_MAX_BYTES}。寫短再跑。")

    # ── 聯絡人（不印內容）──
    contact, where = contact_inputs(args), "參數或 repo secrets"
    if len(contact) < len(CONTACT_FIELDS) and args.contact_from:
        got, where2 = contact_from_app(asc, args.contact_from)
        contact = {**got, **contact}
        where = f"{where2}（缺的欄位）" if got else where
    if len(contact) < len(CONTACT_FIELDS) and not first:
        a = (review_detail(asc, prev["id"]) or {}).get("attributes") or {}
        contact = {**{k: a[k] for k in CONTACT_FIELDS if a.get(k)}, **contact}
        where = "上一版（缺的欄位）"
    print(f"\n── 審查聯絡人：{len(contact)}/{len(CONTACT_FIELDS)} 欄有值（來源：{where if contact else '沒有'}；內容不印）")
    attrs = {**({"notes": notes} if notes is not None else {}), **contact}
    if first:
        attrs["demoAccountRequired"] = False  # App 沒有登入，不用示範帳號
    detail_id = write_review(asc, version["id"], attrs, args.apply)

    # ── 審查附件 ──
    print("\n── 審查附件")
    if not files:
        print("  .aso/審查附件/ 沒有檔案，不傳")
    sync_attachments(asc, detail_id, files, args.apply)

    # ── build ──
    build_id = None
    if args.build:
        print(f"\n── build {args.build}")
        b, other = find_build(asc, app["id"], args.build)
        if not b:
            sys.exit(f"找不到版本 {VERSION} 的 build {args.build}（這個 build 號的版本是 {other or '沒有'}）。停。")
        probs = build_problems(b)
        if probs:
            sys.exit(f"build {args.build} 不能用：{'；'.join(probs)}")
        build_id = b["id"]
        sel = (asc.call("GET", f"/v1/appStoreVersions/{version['id']}/build", allow_404=True) or {}).get("data")
        if sel and sel["id"] == build_id:
            print("  版本上已經選了這個 build")
        else:
            print(f"  {'選上去' if args.apply else '--apply 時會選上去'}")
            if args.apply:
                asc.call("PATCH", f"/v1/appStoreVersions/{version['id']}/relationships/build",
                         {"data": {"type": "builds", "id": build_id}})

    if not args.apply:
        print("\n只讀模式，沒寫任何東西，也沒送審。")
        return

    # ── 重讀比對 ──
    print("\n寫完，重新讀一次比對：")
    d = (review_detail(asc, version["id"]) or {}).get("attributes") or {}
    bad = 0
    ok = d.get("notes") == notes
    bad += not ok
    print(f"  {'OK ' if ok else '不符'} 審查備註（{len(notes)} 字）")
    ok = all(d.get(k) == v for k, v in contact.items())
    bad += not ok
    print(f"  {'OK ' if ok else '不符'} 審查聯絡人 {len(contact)} 欄（內容不印）")
    if bad:
        sys.exit(f"{bad} 項對不上")
    if not args.submit_for_review:
        print(f"\n{VERSION} 審查資訊寫好了{'、build ' + args.build + ' 選上去了' if build_id else ''}。還沒送審。")
        return

    print("\n── 送審前檢查")
    miss = preflight(asc, app, version, build_id)
    if miss:
        sys.exit("還缺：" + "、".join(miss) + "。不送審。")
    print("  全過，送審")
    state = submit(asc, app["id"], version["id"])
    print(f"\n{VERSION}（build {args.build}）已提交審查，提交單狀態：{state}。送出去收不回，要改只能 --withdraw 撤回。")


if __name__ == "__main__":
    main()
