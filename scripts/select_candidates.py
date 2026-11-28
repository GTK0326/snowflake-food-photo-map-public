"""inventory.csv から AI 分類にかける候補写真を選ぶ（AI を使わない無料の絞り込み）。

残す条件（すべて満たすもの）:
  1. ゴミ箱フォルダではない
  2. スマホのカメラで撮った写真である（端末ごとに判定）
     - iPhone（deviceType = IOS_PHONE）: EXIF の Make = Apple かつ LensModel に "back" を含む。
       スクショ・保存画像・受け取った画像は LensModel が無いので落ちる。自撮り（front）も落とす。
     - Android（deviceType = ANDROID_PHONE）: Android 機は LensModel を書かないため、
       Make があり、露出時間と F 値が記録されていることで判定する。
       ファイル名に Screenshot を含むもの、LINE・Twitter などアプリのフォルダから来たものは落とす。
  3. 撮影位置がある（Takeout JSON の geoData が 0,0 以外）

使い方: python select_candidates.py <inventory.csv> <out.csv>
"""
import csv
import sys


def is_ios_camera(r):
    return (r["device_type"] == "IOS_PHONE" and r.get("make") == "Apple"
            and "back" in (r.get("lens_model") or ""))


def is_android_camera(r):
    return (r["device_type"] == "ANDROID_PHONE" and bool(r.get("make"))
            and bool(r.get("exposure_time")) and bool(r.get("f_number"))
            and "screenshot" not in r["member"].lower() and not r.get("local_folder"))


RULES = [
    ("ゴミ箱を除外", lambda r: r["folder"] != "ゴミ箱"),
    ("スマホのカメラで撮影（スクショ・保存画像・自撮りを除外）",
     lambda r: is_ios_camera(r) or is_android_camera(r)),
    ("撮影位置あり", lambda r: r["geo_lat"] not in ("", None) and float(r["geo_lat"]) != 0.0),
]


def main():
    src, out = sys.argv[1], sys.argv[2]
    rows = list(csv.DictReader(open(src, encoding="utf-8")))
    print(f"{len(rows):6d}  Takeout 内の画像")
    for name, rule in RULES:
        rows = [r for r in rows if rule(r)]
        print(f"{len(rows):6d}  {name}")
    ios = sum(r["device_type"] == "IOS_PHONE" for r in rows)
    print(f"        内訳: iPhone {ios} / Android {len(rows) - ios}")
    with open(out, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=rows[0].keys())
        w.writeheader()
        w.writerows(rows)


if __name__ == "__main__":
    main()
