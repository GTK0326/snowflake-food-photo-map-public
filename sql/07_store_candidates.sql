-- 食べ物写真ごとに、200m 以内の Overture の場所をすべて候補として集める
USE WAREHOUSE FOOD_MAP_WH;
CREATE OR REPLACE TABLE FOOD_PHOTO_MAP.CORE.STORE_CANDIDATES AS
SELECT f.photo_id,
       f.gps_h_error_m,
       p.id AS overture_id,
       p.names:primary::STRING AS place_name,
       p.basic_category,
       p.taxonomy:primary::STRING AS taxonomy_primary,
       p.confidence,
       ST_DISTANCE(p.geometry, ST_MAKEPOINT(f.longitude, f.latitude)) AS distance_m
FROM FOOD_PHOTO_MAP.CORE.FOOD_PHOTOS_BASE f
JOIN OVERTURE_MAPS_PLACES.CARTO.PLACE p
  ON ST_DWITHIN(p.geometry, ST_MAKEPOINT(f.longitude, f.latitude), 200);
