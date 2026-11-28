"""候補写真から、Snowflake に上げる2種類の画像とメタデータ CSV を作る。

  - display/<photo_id>.jpg : 原寸の JPEG（Streamlit 表示用。向きは EXIF に従って補正）
  - classify/<photo_id>.jpg: 長辺 CLASSIFY_LONG_SIDE px の JPEG（AI_CLASSIFY 用）
  - photos.csv             : photo_id と撮影日時・位置などのメタデータ

使い方: python prepare_images.py <takeout.zip> <candidates.csv> <out_dir> [件数] [seed]
件数を省略すると全件。
"""
import csv
import datetime
import hashlib
import io
import random
import sys
import zipfile
from pathlib import Path

import pillow_heif
from PIL import Image, ImageOps

pillow_heif.register_heif_opener()
CLASSIFY_LONG_SIDE = 384


def photo_id(member: str) -> str:
    return hashlib.sha1(member.encode("utf-8")).hexdigest()[:16]


def h_error(raw: str):
    """exifread の分数表記（例 '171210/41749'）を m に直す。"""
    if not raw:
        return None
    if "/" in raw:
        a, b = raw.split("/")
        return round(float(a) / float(b), 1)
    return float(raw)


def main():
    zpath, cand_csv, out_dir = sys.argv[1:4]
    n = int(sys.argv[4]) if len(sys.argv) > 4 else None
    seed = int(sys.argv[5]) if len(sys.argv) > 5 else 0
    rows = list(csv.DictReader(open(cand_csv, encoding="utf-8")))
    if n:
        rows = random.Random(seed).sample(rows, n)
    out = Path(out_dir)
    (out / "display").mkdir(parents=True, exist_ok=True)
    (out / "classify").mkdir(parents=True, exist_ok=True)
    zf = zipfile.ZipFile(zpath)
    meta = []
    for k, r in enumerate(rows, 1):
        pid = photo_id(r["member"])
        disp, cls = out / "display" / f"{pid}.jpg", out / "classify" / f"{pid}.jpg"
        if disp.exists() and cls.exists():  # 途中から再開したときは作成済みを使う
            im = Image.open(disp)
        else:
            im = ImageOps.exif_transpose(Image.open(io.BytesIO(zf.read(r["member"])))).convert("RGB")
            im.save(disp, quality=92)
            small = im.copy()
            small.thumbnail((CLASSIFY_LONG_SIDE, CLASSIFY_LONG_SIDE))
            small.save(cls, quality=85)
        taken = datetime.datetime.fromtimestamp(int(r["taken_ts"]), datetime.timezone.utc)
        meta.append({
            "photo_id": pid, "source_member": r["member"], "device_type": r["device_type"],
            "camera_model": r.get("model", ""), "taken_at_utc": taken.strftime("%Y-%m-%d %H:%M:%S"),
            "latitude": r["geo_lat"], "longitude": r["geo_lng"], "gps_h_error_m": h_error(r.get("gps_h_error", "")),
            "width": im.width, "height": im.height,
        })
        if k % 50 == 0:
            print(f"{k}/{len(rows)}", flush=True)
    with open(out / "photos.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=meta[0].keys())
        w.writeheader()
        w.writerows(meta)
    print(f"done: {len(meta)} photos -> {out}")


if __name__ == "__main__":
    main()
