-- 食べ物写真マップ: Snowflake オブジェクトの作成
CREATE WAREHOUSE IF NOT EXISTS FOOD_MAP_WH
  WAREHOUSE_SIZE = 'XSMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;

CREATE DATABASE IF NOT EXISTS FOOD_PHOTO_MAP;
CREATE SCHEMA IF NOT EXISTS FOOD_PHOTO_MAP.CORE;

-- 写真置き場。AI_CLASSIFY はサーバー側暗号化の stage が必要
CREATE STAGE IF NOT EXISTS FOOD_PHOTO_MAP.CORE.PHOTOS
  ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
  DIRECTORY = (ENABLE = TRUE);

-- 写真のメタデータ（scripts/prepare_images.py の photos.csv）
CREATE TABLE IF NOT EXISTS FOOD_PHOTO_MAP.CORE.PHOTOS_META (
  photo_id        STRING PRIMARY KEY,
  source_member   STRING,
  device_type     STRING,
  camera_model    STRING,
  taken_at_utc    TIMESTAMP_NTZ,
  latitude        FLOAT,
  longitude       FLOAT,
  gps_h_error_m   FLOAT,
  width           INT,
  height          INT
);

-- AI_CLASSIFY の結果
CREATE TABLE IF NOT EXISTS FOOD_PHOTO_MAP.CORE.PHOTO_LABELS (
  photo_id      STRING,
  labels        ARRAY,
  raw_result    VARIANT,
  error         STRING,
  classified_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  run_name      STRING
);
