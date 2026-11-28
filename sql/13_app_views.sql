-- 店名の手動確定と、アプリ用ビュー
--   店名の優先順:
--     1. アプリでユーザーが手動確定した店（「該当なし」も含む）。「確定」はこれだけ
--     2. 自動で付けた店（sql/11 の結果。理由つきで表示し、アプリで OK・選び直しができる）
--   店名の表（CORE.PHOTO_STORE）は sql/11_photo_store.sql、★候補の表（CORE.VISITED_CHOICES）は sql/12 で作る
USE WAREHOUSE FOOD_MAP_WH;

-- アプリで確定した店。store_name が NULL の行は「該当なし」と確定したもの
-- 「行った」の店を選んだときは google_place_id、Overture の店を選んだときは overture_id が入る
CREATE TABLE IF NOT EXISTS FOOD_PHOTO_MAP.CORE.PHOTO_STORE_CONFIRMED (
  photo_id        STRING PRIMARY KEY,
  overture_id     STRING,
  store_name      STRING,
  confirmed_at    TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  google_place_id STRING
);
ALTER TABLE FOOD_PHOTO_MAP.CORE.PHOTO_STORE_CONFIRMED ADD COLUMN IF NOT EXISTS google_place_id STRING;

-- アプリで選ぶ候補: 写真から 200m 以内の「行った」の店（sql/12 で保存した一覧）と Overture の飲食店
--   並び順は「行った」が先、その中で近い順（アプリ側で source_rank, distance_m の順に並べる）
CREATE OR REPLACE VIEW FOOD_PHOTO_MAP.APP.STORE_CHOICES AS
SELECT photo_id, 'visited' AS source, 0 AS source_rank, NULL AS overture_id, google_place_id,
       place_name, '行った' AS basic_category, distance_m
FROM FOOD_PHOTO_MAP.CORE.VISITED_CHOICES
UNION ALL
SELECT photo_id, 'overture', 1, overture_id, NULL, place_name, basic_category, distance_m
FROM FOOD_PHOTO_MAP.CORE.STORE_CANDIDATES_NORM
WHERE is_eatery AND place_name IS NOT NULL;

-- 写真 + 店名。store_method は次のどれか
--   confirmed / confirmed_none : ユーザーが手動で確定（最優先）
--   auto_visited_geo           : 自動。範囲内に「行った」の店が 1 軒だけ（Google の位置で結び付け）
--   auto_visited_name          : 自動。範囲内の Overture の店名が「行った」と一致
--   visited_ambiguous          : 自動。範囲内に「行った」の店が複数あり、一番近い店を仮に表示
--   single_nearby              : 自動。範囲内の Overture の飲食店が 1 軒だけ（推定）
--   none                       : 候補なし
--   auto_* 列は自動で付けた結果（手動で確定した後も、理由の表示と「この店で OK」に使う）
CREATE OR REPLACE VIEW FOOD_PHOTO_MAP.APP.FOOD_PHOTOS AS
SELECT b.*,
       IFF(cf.photo_id IS NOT NULL, cf.store_name, st.store_name) AS store_name,
       CASE WHEN cf.photo_id IS NOT NULL THEN IFF(cf.store_name IS NULL, 'confirmed_none', 'confirmed')
            WHEN st.method = 'visited_list' THEN IFF(st.visited_source = 'google_places', 'auto_visited_geo', 'auto_visited_name')
            ELSE st.method END AS store_method,
       cf.confirmed_at,
       st.store_name AS auto_store_name,
       CASE WHEN st.method = 'visited_list' THEN IFF(st.visited_source = 'google_places', 'auto_visited_geo', 'auto_visited_name')
            ELSE st.method END AS auto_method,
       st.distance_m AS auto_distance_m,
       st.overture_id AS auto_overture_id,
       st.google_place_id AS auto_google_place_id,
       st.n_visited_in_range AS auto_n_visited,
       st.n_eateries_in_radius AS auto_n_eateries,
       GREATEST(30, LEAST(COALESCE(b.gps_h_error_m, 50), 100)) AS search_radius_m
FROM FOOD_PHOTO_MAP.CORE.FOOD_PHOTOS_BASE b
LEFT JOIN FOOD_PHOTO_MAP.CORE.PHOTO_STORE st ON st.photo_id = b.photo_id
LEFT JOIN FOOD_PHOTO_MAP.CORE.PHOTO_STORE_CONFIRMED cf ON cf.photo_id = b.photo_id;
