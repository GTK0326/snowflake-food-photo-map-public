-- アプリ用のスキーマ・カテゴリ表・表示用ビュー
USE WAREHOUSE FOOD_MAP_WH;
CREATE SCHEMA IF NOT EXISTS FOOD_PHOTO_MAP.APP;

CREATE OR REPLACE TABLE FOOD_PHOTO_MAP.APP.CATEGORIES (sort_order INT, label STRING, label_ja STRING) AS
SELECT * FROM VALUES
  (0, 'ramen', 'ラーメン・つけ麺'),
  (1, 'japanese noodles', 'うどん・そば'),
  (2, 'sushi and sashimi', '寿司・刺身・海鮮丼'),
  (3, 'rice bowl', '丼もの'),
  (4, 'japanese home-style meal', '和定食・和食'),
  (5, 'fried food', '揚げ物'),
  (6, 'yakitori and skewers', '焼き鳥・串焼き'),
  (7, 'grilled meat and steak', '焼肉・ステーキ'),
  (8, 'hot pot', '鍋・おでん'),
  (9, 'okonomiyaki and teppanyaki', 'お好み焼き・たこ焼き・鉄板焼き'),
  (10, 'curry', 'カレー'),
  (11, 'chinese food', '中華料理'),
  (12, 'korean food', '韓国料理'),
  (13, 'other asian and world food', 'エスニック・各国料理'),
  (14, 'italian food', 'イタリアン・パスタ・ピザ'),
  (15, 'western dishes', '洋食・フレンチ'),
  (16, 'bread, burgers and sandwiches', 'パン・バーガー・サンド'),
  (17, 'sweets and desserts', 'スイーツ・デザート'),
  (18, 'drinks', 'ドリンク'),
  (19, 'other food', 'その他の料理'),
  (20, 'not food', '食べ物以外');

-- 食べ物写真1枚1行（店名なし）。labels_ja は「食べ物以外」を除いた日本語カテゴリの配列
-- 店名の推定（sql/07, 08）はこのビューを入力にする
CREATE OR REPLACE VIEW FOOD_PHOTO_MAP.CORE.FOOD_PHOTOS_BASE AS
WITH lab AS (
  SELECT l.photo_id, f.value::STRING AS label
  FROM FOOD_PHOTO_MAP.CORE.PHOTO_LABELS l, LATERAL FLATTEN(l.labels) f
  WHERE l.run_name = 'stage2' AND f.value::STRING <> 'not food'
)
SELECT m.photo_id,
       CONVERT_TIMEZONE('UTC', 'Asia/Tokyo', m.taken_at_utc)::TIMESTAMP_NTZ AS taken_at_jst,
       m.latitude, m.longitude, m.gps_h_error_m, m.device_type, m.camera_model, m.width, m.height,
       ARRAY_AGG(c.label_ja) WITHIN GROUP (ORDER BY c.sort_order) AS labels_ja,
       'display/' || m.photo_id || '.jpg' AS display_path,
       'classify/' || m.photo_id || '.jpg' AS thumb_path
FROM FOOD_PHOTO_MAP.CORE.PHOTOS_META m
JOIN lab ON lab.photo_id = m.photo_id
JOIN FOOD_PHOTO_MAP.APP.CATEGORIES c ON c.label = lab.label
GROUP BY ALL;

-- アプリ用ビュー APP.FOOD_PHOTOS（写真 + 店名）は、店名の表ができてから sql/13_app_views.sql で作る
