"""保存リスト「行った」の Takeout CSV を、Snowflake に取り込む形に整える。

  - 店名から Google マップの混雑表示（「混んでいません」など）を除く
  - URL の data=!...!1s0x<16進>:0x<16進> から Google の feature id を取り出す

使い方: python prepare_visited.py <saved_takeout.zip> <out.csv>
"""
import csv
import io
import re
import sys
import urllib.parse
import zipfile

MEMBER = "Takeout/保存済み/行った.csv"
STATUS_SUFFIX = re.compile(r"\s*(混んでいません|やや混んでいます|混んでいます|非常に混んでいます|いつもより混んでいます)\s*$")


def main():
    zpath, out = sys.argv[1], sys.argv[2]
    text = zipfile.ZipFile(zpath).read(MEMBER).decode("utf-8-sig")
    rows = [r for r in csv.DictReader(io.StringIO(text)) if r["タイトル"].strip()]
    with open(out, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["title", "name", "feature_id", "url", "note"])
        for r in rows:
            name = STATUS_SUFFIX.sub("", r["タイトル"].strip())
            m = re.search(r"!1s(0x[0-9a-f]+:0x[0-9a-f]+)", urllib.parse.unquote(r["URL"]))
            w.writerow([r["タイトル"], name, m.group(1) if m else "", r["URL"], r["メモ"]])
    print(f"{len(rows)} places -> {out}")


if __name__ == "__main__":
    main()
