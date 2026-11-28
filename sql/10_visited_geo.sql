-- 「行った」リストの店の位置を Google Places API (New) の Text Search で取得する
-- 取得した緯度経度・店名・住所は、対応を作り終えたら sql/12 で消す（Places API のポリシーで緯度経度は最大 30 日の一時保存のみ）
-- 前提: sql/09_places_access.sql 実行済み（シークレット FOOD_PHOTO_MAP.CORE.GOOGLE_PLACES_KEY を作成済み）
--
-- 同じ店かどうかの判定:
--   「行った」の URL にある feature_id（0x...:0x...）の後半は、Google マップの店 ID（CID）を 16 進数で表したもの。
--   Places API が返す googleMapsUri の ?cid= の値（10 進数）と一致すれば、同じ店と判定する。
--   店名の似ている別の支店を拾わないため、名前ではなく ID で判定する。
USE WAREHOUSE FOOD_MAP_WH;

CREATE TABLE IF NOT EXISTS FOOD_PHOTO_MAP.CORE.VISITED_GEO (
  name          STRING,
  feature_id    STRING,
  visited_cid   STRING,
  place_id      STRING,
  display_name  STRING,
  address       STRING,
  latitude      FLOAT,
  longitude     FLOAT,
  result_cid    STRING,
  cid_match     BOOLEAN,
  n_results     INT,
  error         STRING,
  fetched_at    TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
);

CREATE OR REPLACE PROCEDURE FOOD_PHOTO_MAP.CORE.FETCH_VISITED_GEO(MAX_CALLS INT)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python', 'requests')
EXTERNAL_ACCESS_INTEGRATIONS = (GOOGLE_PLACES_ACCESS)
SECRETS = ('key' = FOOD_PHOTO_MAP.CORE.GOOGLE_PLACES_KEY)
HANDLER = 'run'
AS $$
import re
import _snowflake
import requests

URL = "https://places.googleapis.com/v1/places:searchText"
FIELDS = "places.id,places.displayName,places.formattedAddress,places.location,places.googleMapsUri"


def cid_of(feature_id):
    m = re.match(r"0x[0-9a-f]+:0x([0-9a-f]+)$", feature_id or "")
    return str(int(m.group(1), 16)) if m else None


def run(session, max_calls):
    key = _snowflake.get_generic_secret_string("key")
    todo = session.sql("""
        SELECT v.name, v.feature_id FROM FOOD_PHOTO_MAP.CORE.VISITED_PLACES v
        WHERE NOT EXISTS (SELECT 1 FROM FOOD_PHOTO_MAP.CORE.VISITED_GEO g
                          WHERE g.feature_id = v.feature_id AND g.error IS NULL)
        ORDER BY v.name LIMIT ?""", params=[max_calls]).collect()
    rows = []
    for t in todo:
        name, fid = t["NAME"], t["FEATURE_ID"]
        vcid = cid_of(fid)
        rec = dict(name=name, feature_id=fid, visited_cid=vcid, place_id=None, display_name=None, address=None,
                   latitude=None, longitude=None, result_cid=None, cid_match=False, n_results=0, error=None)
        try:
            r = requests.post(URL, timeout=30, json={"textQuery": name, "languageCode": "ja", "pageSize": 5},
                              headers={"X-Goog-Api-Key": key, "X-Goog-FieldMask": FIELDS})
            r.raise_for_status()
            places = r.json().get("places", [])
            rec["n_results"] = len(places)
            # CID が一致する結果を優先し、なければ先頭（一致しなかったことは cid_match = FALSE で残す）
            def pcid(p):
                m = re.search(r"[?&]cid=(\d+)", p.get("googleMapsUri", ""))
                return m.group(1) if m else None
            hit = next((p for p in places if vcid and pcid(p) == vcid), places[0] if places else None)
            if hit:
                rec.update(place_id=hit.get("id"), display_name=(hit.get("displayName") or {}).get("text"),
                           address=hit.get("formattedAddress"), latitude=hit["location"]["latitude"],
                           longitude=hit["location"]["longitude"], result_cid=pcid(hit))
                rec["cid_match"] = bool(vcid) and rec["result_cid"] == vcid
        except Exception as e:  # 失敗した店は error 付きで残し、次回の実行で再取得する
            rec["error"] = str(e)[:500]
        rows.append(rec)
    if rows:
        session.sql("DELETE FROM FOOD_PHOTO_MAP.CORE.VISITED_GEO WHERE feature_id IN ("
                    + ",".join("?" * len(rows)) + ")", params=[r["feature_id"] for r in rows]).collect()
        cols = list(rows[0].keys())
        session.create_dataframe([[r[c] for c in cols] for r in rows], schema=[c.upper() for c in cols]) \
               .write.mode("append").save_as_table("FOOD_PHOTO_MAP.CORE.VISITED_GEO", column_order="name")
    return {"called": len(rows), "cid_match": sum(r["cid_match"] for r in rows),
            "errors": sum(r["error"] is not None for r in rows)}
$$;

-- まず 5 件で試し、結果を確認してから残りを取得する
-- CALL FOOD_PHOTO_MAP.CORE.FETCH_VISITED_GEO(5);
-- CALL FOOD_PHOTO_MAP.CORE.FETCH_VISITED_GEO(400);
