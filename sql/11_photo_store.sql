-- 写真ごとの店名
--   1. Google マップの「行った」の店（Places API で位置を取得、店 ID 一致のもの）が写真の位置誤差（30〜100m）の範囲内にあれば、最も近い店
--   2. なければ、範囲内の Overture の場所のうち名前が「行った」と一致する店（sql/08 の照合ルール）
--   3. なければ、範囲内の飲食店（Overture）が 1 件だけならその店（推定）
--   4. それ以外は店名なし
--   1 で範囲内に「行った」の店が 2 件以上ある写真は、一番近い店を仮に付け、method を visited_ambiguous にする（アプリで選び直せる）
--   アプリで手動確定した店は sql/13 のビューで、ここで付けた店より優先して表示する
-- 注意: 1 は Places API の緯度経度（CORE.VISITED_GEO）を使う。緯度経度は sql/12 で消しているため、
--       作り直すときは先に sql/10 で取り直し、作り終えたら sql/12 で消すこと（取り直さずに実行すると 1 が 0 件になる）
USE WAREHOUSE FOOD_MAP_WH;

CREATE OR REPLACE TABLE FOOD_PHOTO_MAP.CORE.PHOTO_STORE AS
WITH
-- 1. Places API で位置が取れた「行った」の店（店 ID が一致したものだけ）のうち、写真の位置誤差（30〜100m）の範囲内で最も近い店
geo_hit AS (
  SELECT f.photo_id, g.name AS visited_name, g.place_id,
         ST_DISTANCE(ST_MAKEPOINT(g.longitude, g.latitude), ST_MAKEPOINT(f.longitude, f.latitude)) AS distance_m,
         ROW_NUMBER() OVER (PARTITION BY f.photo_id ORDER BY distance_m) AS rn,
         COUNT(*) OVER (PARTITION BY f.photo_id) AS n_visited_in_range
  FROM FOOD_PHOTO_MAP.CORE.FOOD_PHOTOS_BASE f
  JOIN FOOD_PHOTO_MAP.CORE.VISITED_GEO g
    ON g.cid_match
   AND ST_DWITHIN(ST_MAKEPOINT(g.longitude, g.latitude), ST_MAKEPOINT(f.longitude, f.latitude),
                  GREATEST(30, LEAST(COALESCE(f.gps_h_error_m, 50), 100)))
  QUALIFY rn = 1
),
-- 2. 写真の近くの Overture の店と「行った」の名前の照合
visited_match AS (
  SELECT c.photo_id, c.overture_id, c.place_name, c.distance_m, c.single_radius_m, v.name AS visited_name
  FROM FOOD_PHOTO_MAP.CORE.STORE_CANDIDATES_NORM c
  JOIN FOOD_PHOTO_MAP.CORE.VISITED_NORM v
    ON c.norm_name = v.norm_name
    OR (c.is_eatery AND FOOD_PHOTO_MAP.CORE.SAME_STORE_NAME(c.norm_name, v.norm_name))
),
-- 「行った」1件は1店舗のはず。複数の Overture の店に一致するもの（支店名のないチェーン名など）は、どの店か決められないので使わない
visited_unique AS (
  SELECT visited_name FROM visited_match GROUP BY visited_name HAVING COUNT(DISTINCT overture_id) = 1
),
visited_hit AS (
  SELECT m.*, ROW_NUMBER() OVER (PARTITION BY m.photo_id ORDER BY m.distance_m) AS rn
  FROM visited_match m
  JOIN visited_unique u ON u.visited_name = m.visited_name
  WHERE m.distance_m <= m.single_radius_m  -- 写真の位置誤差（30〜100m）の範囲内だけ
),
single_hit AS (
  SELECT photo_id, COUNT(*) AS n_eateries,
         ANY_VALUE(overture_id) AS overture_id, ANY_VALUE(place_name) AS place_name, ANY_VALUE(distance_m) AS distance_m
  FROM FOOD_PHOTO_MAP.CORE.STORE_CANDIDATES_NORM
  WHERE is_eatery AND distance_m <= single_radius_m
  GROUP BY photo_id
)
SELECT f.photo_id,
       CASE WHEN gh.photo_id IS NOT NULL THEN gh.visited_name
            WHEN vh.photo_id IS NOT NULL THEN vh.place_name
            WHEN sh.n_eateries = 1 THEN sh.place_name END AS store_name,
       CASE WHEN gh.n_visited_in_range > 1 THEN 'visited_ambiguous'
            WHEN gh.photo_id IS NOT NULL OR vh.photo_id IS NOT NULL THEN 'visited_list'
            WHEN sh.n_eateries = 1 THEN 'single_nearby'
            ELSE 'none' END AS method,
       CASE WHEN gh.photo_id IS NOT NULL THEN gh.distance_m
            WHEN vh.photo_id IS NOT NULL THEN vh.distance_m
            WHEN sh.n_eateries = 1 THEN sh.distance_m END AS distance_m,
       CASE WHEN gh.photo_id IS NOT NULL THEN NULL
            WHEN vh.photo_id IS NOT NULL THEN vh.overture_id
            WHEN sh.n_eateries = 1 THEN sh.overture_id END AS overture_id,
       COALESCE(gh.visited_name, vh.visited_name) AS visited_name,
       CASE WHEN gh.photo_id IS NOT NULL THEN 'google_places'
            WHEN vh.photo_id IS NOT NULL THEN 'overture_name' END AS visited_source,
       gh.place_id AS google_place_id,
       COALESCE(gh.n_visited_in_range, 0) AS n_visited_in_range,
       COALESCE(sh.n_eateries, 0) AS n_eateries_in_radius
FROM FOOD_PHOTO_MAP.CORE.FOOD_PHOTOS_BASE f
LEFT JOIN geo_hit gh ON gh.photo_id = f.photo_id
LEFT JOIN visited_hit vh ON vh.photo_id = f.photo_id AND vh.rn = 1
LEFT JOIN single_hit sh ON sh.photo_id = f.photo_id;
