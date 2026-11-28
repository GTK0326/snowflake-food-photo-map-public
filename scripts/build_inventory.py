"""Takeout zip を展開せずに、全画像のメタデータ一覧（inventory）を CSV に出力する。

各画像について次を記録する:
  - Takeout JSON: photoTakenTime / geoData / geoDataExif / googlePhotosOrigin
  - EXIF（先頭 1MB だけ読む）: Make / Model / LensModel / ExposureTime / FNumber /
    GPS 有無 / GPSHPositioningError / Software / UserComment / 画像サイズ

使い方: python build_inventory.py <takeout.zip> <out.csv>
"""
import csv
import io
import json
import os
import sys
import zipfile
from collections import defaultdict

import exifread

IMAGE_EXT = {".jpg", ".jpeg", ".heic", ".png", ".webp", ".gif", ".avif"}
HEAD_BYTES = 1024 * 1024
EXIF_TAGS = {
    "Image Make": "make",
    "Image Model": "model",
    "EXIF LensModel": "lens_model",
    "EXIF ExposureTime": "exposure_time",
    "EXIF FNumber": "f_number",
    "Image Software": "software",
    "EXIF UserComment": "user_comment",
    "EXIF ExifImageWidth": "exif_width",
    "EXIF ExifImageLength": "exif_height",
    "GPS GPSLatitude": "exif_gps_lat",
    "GPS Tag 0x001F": "gps_h_error",  # GPSHPositioningError（exifread は名前を持たず番号で返す）
}


def sidecar_index(zf):
    """フォルダごとに title -> json メンバー名 の対応を作る。"""
    idx = defaultdict(dict)
    for i in zf.infolist():
        if not i.filename.endswith(".json"):
            continue
        folder = os.path.dirname(i.filename)
        try:
            d = json.loads(zf.read(i))
        except Exception:
            continue
        if isinstance(d, dict) and "title" in d and "photoTakenTime" in d:
            idx[folder][d["title"]] = d
    return idx


def find_sidecar(idx, member):
    folder, name = os.path.split(member)
    table = idx.get(folder, {})
    if name in table:
        return table[name], "exact"
    # Takeout は重複名に (1) を付ける・長い名前を切り詰めるため、前方一致で救済する
    stem = os.path.splitext(name)[0].split("(")[0]
    hits = [t for t in table if t.startswith(stem) or stem.startswith(os.path.splitext(t)[0][:40])]
    if len(hits) == 1:
        return table[hits[0]], "prefix"
    return None, "none" if not hits else f"ambiguous:{len(hits)}"


def read_exif(zf, member):
    with zf.open(member) as f:
        head = f.read(HEAD_BYTES)
    try:
        tags = exifread.process_file(io.BytesIO(head), details=False)
    except Exception as e:  # noqa: BLE001
        return {"exif_error": type(e).__name__}
    return {col: str(tags[k]).strip() for k, col in EXIF_TAGS.items() if k in tags}


def main():
    zpath, out = sys.argv[1], sys.argv[2]
    zf = zipfile.ZipFile(zpath)
    idx = sidecar_index(zf)
    cols = ["member", "folder", "ext", "size", "sidecar_match", "taken_ts", "device_type", "local_folder",
            "origin", "geo_lat", "geo_lng", "geoexif_lat", "geoexif_lng", "exif_error", *EXIF_TAGS.values()]
    members = [i for i in zf.infolist()
               if not i.is_dir() and os.path.splitext(i.filename)[1].lower() in IMAGE_EXT]
    with open(out, "w", newline="", encoding="utf-8") as fo:
        w = csv.DictWriter(fo, fieldnames=cols)
        w.writeheader()
        for n, i in enumerate(members, 1):
            sc, how = find_sidecar(idx, i.filename)
            row = {"member": i.filename, "folder": os.path.basename(os.path.dirname(i.filename)),
                   "ext": os.path.splitext(i.filename)[1].lower(), "size": i.file_size, "sidecar_match": how}
            if sc:
                mu = sc.get("googlePhotosOrigin", {}).get("mobileUpload", {})
                row.update(
                    taken_ts=sc.get("photoTakenTime", {}).get("timestamp"),
                    device_type=mu.get("deviceType"),
                    local_folder=mu.get("deviceFolder", {}).get("localFolderName"),
                    origin=",".join(sc.get("googlePhotosOrigin", {}).keys()),
                    geo_lat=sc.get("geoData", {}).get("latitude"),
                    geo_lng=sc.get("geoData", {}).get("longitude"),
                    geoexif_lat=sc.get("geoDataExif", {}).get("latitude"),
                    geoexif_lng=sc.get("geoDataExif", {}).get("longitude"),
                )
            row.update(read_exif(zf, i.filename))
            w.writerow(row)
            if n % 1000 == 0:
                print(f"{n}/{len(members)}", flush=True)
    print(f"done: {len(members)} images -> {out}")


if __name__ == "__main__":
    main()
