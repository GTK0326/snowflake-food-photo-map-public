-- アプリで回した写真の向き
--   rotate_cw: 表示するときに時計回りに回す角度（0 / 90 / 180 / 270）。stage の画像そのものは書き換えない
USE WAREHOUSE FOOD_MAP_WH;
CREATE TABLE IF NOT EXISTS FOOD_PHOTO_MAP.CORE.PHOTO_ROTATION (
  photo_id   STRING PRIMARY KEY,
  rotate_cw  INT,
  updated_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
);
