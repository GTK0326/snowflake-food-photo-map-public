-- 店名推定の部品（名前の正規化・照合 UDF、候補の正規化）
-- 写真ごとの店名の決め方は sql/11_photo_store.sql を参照
USE WAREHOUSE FOOD_MAP_WH;

-- 店名の表記ゆれを吸収する（全角半角の統一・小文字化・空白と記号の除去）
CREATE OR REPLACE FUNCTION FOOD_PHOTO_MAP.CORE.NORMALIZE_NAME(s STRING)
RETURNS STRING
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'normalize'
AS $$
import re
import unicodedata

def normalize(s):
    if s is None:
        return None
    s = unicodedata.normalize("NFKC", s).lower()
    return re.sub(r"[\s・\-‐－―ー〜~'’\"“”.,、。()（）\[\]【】「」]", "", s)
$$;

-- Overture の店（overture）が「行った」の店（visited）と同じ店を指すか。引数は NORMALIZE_NAME 済みの名前。
--   「行った」には「さくら食堂 駅前店」のように支店まで入っているため、
--   Overture 側の名前が「行った」と同じか、より詳しい場合だけ同じ店とみなす。
--   - 完全一致
--   - Overture の名前が「行った」の名前で始まる（「さくら食堂」→「さくら食堂本店」）。「行った」側が 3 文字以上（英字だけなら 6 文字以上）
--   - Overture の名前が「行った」の名前で終わる（「みどり亭駅前店」→「和食処みどり亭駅前店」）。6 文字以上
--   - Overture の名前が「〜店」で終わる 6 文字以上の支店名で、「行った」の名前の末尾に一致する
--     （「ビストロあおい中央店」→「ワインと料理 ビストロあおい中央店」）
--   - 「さくら食堂」のようなチェーン名だけの Overture の店は、別の支店の可能性があるため一致させない
--   - 「居酒屋」「フードコート」のような一般名詞だけの名前は部分一致に使わない
CREATE OR REPLACE FUNCTION FOOD_PHOTO_MAP.CORE.SAME_STORE_NAME(overture STRING, visited STRING)
RETURNS BOOLEAN
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'same'
AS $$
import re
import unicodedata

def _norm(s):
    s = unicodedata.normalize("NFKC", s).lower()
    return re.sub(r"[\s・\-‐－―ー〜~'’\"“”.,、。()（）\[\]【】「」]", "", s)

GENERIC = {_norm(w) for w in ["居酒屋", "フードコート", "食堂", "レストラン", "カフェ", "ラーメン", "らーめん",
                              "寿司", "焼肉", "バー", "喫茶", "cafe", "restaurant", "bar", "kitchen",
                              "foodcourt", "bistro", "diner"]}

def same(overture, visited):
    if not overture or not visited:
        return False
    if overture == visited:
        return True
    if overture in GENERIC or visited in GENERIC:
        return False
    min_prefix = 6 if visited.isascii() else 3
    if len(visited) >= min_prefix and overture.startswith(visited):
        return True
    if len(visited) >= 6 and overture.endswith(visited):
        return True
    if len(overture) >= 6 and overture.endswith("店") and visited.endswith(overture):
        return True
    return False
$$;

CREATE OR REPLACE TABLE FOOD_PHOTO_MAP.CORE.VISITED_NORM AS
SELECT name, feature_id, FOOD_PHOTO_MAP.CORE.NORMALIZE_NAME(name) AS norm_name
FROM FOOD_PHOTO_MAP.CORE.VISITED_PLACES;

CREATE OR REPLACE TABLE FOOD_PHOTO_MAP.CORE.STORE_CANDIDATES_NORM AS
SELECT c.*,
       FOOD_PHOTO_MAP.CORE.NORMALIZE_NAME(c.place_name) AS norm_name,
       c.basic_category IN ('restaurant', 'bar', 'cafe', 'casual_eatery', 'coffee_shop', 'fast_food_restaurant',
                            'food_and_drink', 'smoothie_juice_bar', 'food_truck_stand', 'brewery', 'food_service',
                            'food_court', 'winery') AS is_eatery,
       GREATEST(30, LEAST(COALESCE(c.gps_h_error_m, 50), 100)) AS single_radius_m
FROM FOOD_PHOTO_MAP.CORE.STORE_CANDIDATES c;

-- 写真ごとの店名（PHOTO_STORE）は、「行った」の位置（sql/10）ができてから sql/11_photo_store.sql で作る
