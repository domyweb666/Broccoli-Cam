# 河馬相機：把 .aso/hippo/截圖/out 的上架圖換進 App Store Connect（繁中；英國英文有自己的截圖組才一起換）。
# 在 GitHub Actions 跑（.github/workflows/asc-screenshots.yml，推 asc-screenshots 分支觸發）。
#
# 資料夾 → 截圖組（screenshotDisplayType，2026-12 對過 Apple 現行 API 文件）：
#   .aso/hippo/截圖/out/6.9/ → APP_IPHONE_67：iPhone 6.9 吋，1320×2868（也收 1290×2796、1260×2736）
#   .aso/hippo/截圖/out/6.3/ → APP_IPHONE_61：iPhone 6.3 吋，1206×2622（也收 1179×2556），有這個資料夾才傳
#   列舉裡沒有 APP_IPHONE_69，6.9 吋就是 APP_IPHONE_67 那格（豆鍵 2026-11 也這樣傳）。
#   Apple 規格頁（2026-12）寫送審必備的是 6.3 吋（動態島中型）那格；只傳 6.9 吋會不會被擋，送審前看後台。
# 這組 API（appScreenshotSets／appScreenshots）Apple 已標成 deprecated，新的是 App Asset Library
# （6.9 吋在那邊叫 IPHONE_DYNAMIC_ISLAND_LARGE_PROFILE）。舊的還能用就先用（豆鍵實測過），
# 哪天被關掉再改成 appAssetLibraryImages＋appAssetLibraryPlacements。
#
# 每個資料夾放 1～10 張 png 或 jpg，照檔名排順序（01.png、02.png⋯），不能有透明通道。
# 預設只讀：檢查本機圖檔、讀後台現在的截圖組，印出會怎麼換。加 --apply 才換：
#   清空那一組（一組最多 10 張）→ 傳新的 → 等 Apple 處理完成 → 排順序 → 讀回來比對。重跑是安全的。
# 不動文字、不選 build、不送審。推分支觸發時，commit 訊息帶 [asc-apply] 才會真的換。
import argparse
import hashlib
import struct
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from asc_api import (  # noqa: E402
    ASC, BUNDLE_ID, EDITABLE, HERE, PRIMARY, SCREENSHOT_SIZES, VERSION, find_app, have_credentials,
    ios_versions, parse_known, version_locs, vstate,
)

sys.stdout.reconfigure(encoding="utf-8")
OUT = HERE / "hippo" / "截圖" / "out"


def image_info(path):
    """(寬, 高, 有沒有透明通道)。只認 png、jpg，不靠 Pillow"""
    data = path.read_bytes()
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        w, h, _, color = struct.unpack(">IIBB", data[16:26])
        alpha = color in (4, 6)
        pos = 8
        while pos + 8 <= len(data):
            length, kind = struct.unpack(">I4s", data[pos:pos + 8])
            if kind == b"tRNS":
                alpha = True
            if kind in (b"IDAT", b"IEND"):
                break
            pos += 12 + length
        return w, h, alpha
    if data[:2] == b"\xff\xd8":
        pos = 2
        while pos + 4 <= len(data):
            if data[pos] != 0xFF:
                pos += 1
                continue
            marker = data[pos + 1]
            if marker in (0xD8, 0x01) or 0xD0 <= marker <= 0xD7 or marker == 0xFF:
                pos += 1 if marker == 0xFF else 2
                continue
            length = struct.unpack(">H", data[pos + 2:pos + 4])[0]
            if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
                h, w = struct.unpack(">HH", data[pos + 5:pos + 9])
                return w, h, False
            pos += 2 + length
    raise ValueError("不是 png 或 jpg")


def local_sets():
    """{screenshotDisplayType: [Path]}，順便檢查尺寸；有問題回傳在第二個值"""
    sets, problems = {}, []
    for label, (stype, sizes) in SCREENSHOT_SIZES.items():
        folder = OUT / label
        if not folder.is_dir():
            continue
        files = sorted(p for p in folder.iterdir() if p.suffix.lower() in (".png", ".jpg", ".jpeg"))
        if not 1 <= len(files) <= 10:
            problems.append(f"{folder.relative_to(HERE)} 要 1～10 張，現在 {len(files)} 張")
        for f in files:
            try:
                w, h, alpha = image_info(f)
            except Exception as e:
                problems.append(f"{f.name}：讀不出尺寸（{e}）")
                continue
            note = []
            if (w, h) not in sizes:
                note.append(f"尺寸 {w}×{h} 不對，{label} 吋要 {' 或 '.join(f'{a}×{b}' for a, b in sorted(sizes, reverse=True))}")
            if alpha:
                note.append("有透明通道（Apple 不收），存成不透明的 png 或 jpg")
            print(f"  {label} 吋｜{f.name}｜{w}×{h}｜{f.stat().st_size // 1024} KB{'｜' + '；'.join(note) if note else ''}")
            problems += [f"{f.name}：{n}" for n in note]
        sets[stype] = files
    return sets, problems


def upload(asc, set_id, path):
    data = path.read_bytes()
    res = asc.call("POST", "/v1/appScreenshots", {"data": {
        "type": "appScreenshots",
        "attributes": {"fileName": path.name, "fileSize": len(data)},
        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})["data"]
    asc.upload_parts(res["attributes"]["uploadOperations"], data)
    asc.call("PATCH", f"/v1/appScreenshots/{res['id']}", {"data": {
        "type": "appScreenshots", "id": res["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    return res["id"]


def wait_done(asc, ids):
    states = {}
    for _ in range(60):
        for i in ids:
            a = asc.call("GET", f"/v1/appScreenshots/{i}")["data"]["attributes"]
            st = a.get("assetDeliveryState") or {}
            states[i] = st.get("state")
            if st.get("state") == "FAILED":
                print(f"!! Apple 處理失敗：{a.get('fileName')} {st.get('errors')}")
                return False
        if all(s == "COMPLETE" for s in states.values()):
            return True
        time.sleep(5)
    print("!! 等了 5 分鐘還沒處理完", states)
    return False


def replace_set(asc, s, files):
    stype = s["attributes"]["screenshotDisplayType"]
    old = [x["id"] for x in asc.call("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots?limit=50")["data"]]
    print(f"  {stype}：清掉舊的 {len(old)} 張，傳新的 {len(files)} 張")
    for i in old:
        asc.call("DELETE", f"/v1/appScreenshots/{i}")
    new = [upload(asc, s["id"], f) for f in files]
    if not wait_done(asc, new):
        sys.exit("新截圖沒處理成功。這組現在不完整，修好後重跑一次就會清掉重傳。停。")
    asc.call("PATCH", f"/v1/appScreenshotSets/{s['id']}/relationships/appScreenshots",
             {"data": [{"type": "appScreenshots", "id": i} for i in new]})


def main():
    p = argparse.ArgumentParser(description="河馬相機上架截圖換進 App Store Connect")
    p.add_argument("--apply", action="store_true", help="真的換（不加就只讀）")
    p.add_argument("--dry-run", action="store_true", help="只讀（預設就是）")
    args = parse_known(p)
    print("── 本機的圖（.aso/hippo/截圖/out）")
    local, problems = local_sets()
    if not local:
        print("  還沒有 .aso/hippo/截圖/out/6.9 或 6.3 資料夾")
    for pr in problems:
        print(f"  !! {pr}")
    if args.apply and (problems or not local):
        sys.exit("本機的圖還沒準備好，不換。")
    if not have_credentials():
        print("\n沒有金鑰環境變數，只檢查本機的圖，沒連 Apple。")
        return

    asc = ASC(write=args.apply)
    app = find_app(asc, BUNDLE_ID)
    v = [x for x in ios_versions(asc, app["id"]) if x["attributes"]["versionString"] == VERSION]
    if not v:
        sys.exit(f"後台沒有 {VERSION}。先跑 asc_push.py 建版本。停。")
    print(f"\n{VERSION} 狀態：{vstate(v[0])}｜模式：{'寫入' if args.apply else '只讀（加 --apply 才換）'}")
    if vstate(v[0]) not in EDITABLE:
        sys.exit(f"{VERSION} 現在不能改截圖。停。")
    locs = version_locs(asc, v[0]["id"])

    plan = []
    for code, loc in sorted(locs.items()):
        sets = asc.call("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets?limit=50")["data"]
        have = {s["attributes"]["screenshotDisplayType"]: s for s in sets}
        print(f"\n── {code}：截圖組 {sorted(have) or '沒有'}")
        for stype, files in local.items():
            if stype in have:
                n = len(asc.call("GET", f"/v1/appScreenshotSets/{have[stype]['id']}/appScreenshots?limit=50")["data"])
                print(f"  {stype}：後台 {n} 張 → 換成 {len(files)} 張")
                plan.append((code, loc, have[stype], stype, files))
            elif code == PRIMARY:
                print(f"  {stype}：後台沒有這組 → 建一組，傳 {len(files)} 張")
                plan.append((code, loc, None, stype, files))
            else:
                print(f"  {stype}：沒有自己的截圖組，沿用繁中的，不動")
    if not args.apply:
        print("\n只讀模式，沒換任何東西。確認後加 --apply 再跑。")
        return

    for code, loc, s, stype, files in plan:
        print(f"\n── {code}")
        if s is None:
            print(f"  建 {stype} 截圖組")
            s = asc.call("POST", "/v1/appScreenshotSets", {"data": {
                "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": stype},
                "relationships": {"appStoreVersionLocalization": {"data": {
                    "type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]
        replace_set(asc, s, files)

    print("\n讀回來確認：")
    bad = 0
    for code, loc, _, stype, files in plan:
        sets = asc.call("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets?limit=50")["data"]
        s = next((x for x in sets if x["attributes"]["screenshotDisplayType"] == stype), None)
        names = [x["attributes"]["fileName"] for x in
                 asc.call("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots?limit=50")["data"]] if s else []
        ok = names == [f.name for f in files]
        bad += not ok
        print(f"  {'OK ' if ok else '不符'} {code} {stype}：{len(names)} 張 {names}")
    if bad:
        sys.exit(f"{bad} 組順序或張數不對")
    print("\n截圖換好，順序對。文字、build 沒動，也沒送審。")


if __name__ == "__main__":
    main()
