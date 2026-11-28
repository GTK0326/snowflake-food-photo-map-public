-- Places API の緯度経度・店名・住所を消し、結び付けた結果と候補だけ残す
--   Places API のポリシー: place ID はずっと保存してよいが、緯度経度は最大 30 日の一時保存のみ。
--   https://developers.google.com/maps/documentation/places/web-service/policies
--   写真と店の対応（CORE.PHOTO_STORE）と確定画面の★候補（CORE.VISITED_CHOICES）を作り終えたら、このファイルを実行する。
--   写真を追加したときは sql/10 で取り直す → sql/11 で対応を作る → このファイルで消す、の順に実行する。
USE WAREHOUSE FOOD_MAP_WH;

-- 確定画面の★候補: 近くに「行った」の店が複数あって決められない写真（visited_ambiguous）だけ、
--   写真から 200m 以内の「行った」の店を残す（place ID・「行った」の店名・距離だけ）。それ以外の写真には★候補を出さない
CREATE OR REPLACE TABLE FOOD_PHOTO_MAP.CORE.VISITED_CHOICES AS
SELECT f.photo_id, g.place_id AS google_place_id, g.name AS place_name,
       ST_DISTANCE(ST_MAKEPOINT(g.longitude, g.latitude), ST_MAKEPOINT(f.longitude, f.latitude)) AS distance_m
FROM FOOD_PHOTO_MAP.CORE.FOOD_PHOTOS_BASE f
JOIN FOOD_PHOTO_MAP.CORE.PHOTO_STORE ps ON ps.photo_id = f.photo_id AND ps.method = 'visited_ambiguous'
JOIN FOOD_PHOTO_MAP.CORE.VISITED_GEO g
  ON g.cid_match AND g.latitude IS NOT NULL
 AND ST_DWITHIN(ST_MAKEPOINT(g.longitude, g.latitude), ST_MAKEPOINT(f.longitude, f.latitude), 200);

-- Google の緯度経度・店名・住所を消す（place ID・CID・「行った」の店名は残す）
UPDATE FOOD_PHOTO_MAP.CORE.VISITED_GEO
SET latitude = NULL, longitude = NULL, display_name = NULL, address = NULL;
