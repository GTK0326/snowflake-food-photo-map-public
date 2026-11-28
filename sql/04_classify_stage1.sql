-- 1段目: すべての写真を「食べ物 / 食べ物以外」の2択で分類する
--   scripts/gen_classify_sql.py で taxonomy/stage1_food_filter.json から生成したもの
USE WAREHOUSE FOOD_MAP_WH;
INSERT INTO FOOD_PHOTO_MAP.CORE.PHOTO_LABELS (photo_id, labels, raw_result, error, run_name)
WITH r AS (
  SELECT m.photo_id,
         AI_CLASSIFY(
           TO_FILE('@FOOD_PHOTO_MAP.CORE.PHOTOS', 'classify/' || m.photo_id || '.jpg'),
           ARRAY_CONSTRUCT(
    OBJECT_CONSTRUCT('label', 'food', 'description', 'Real food or drink served or eaten in front of the photographer is a main subject.'),
    OBJECT_CONSTRUCT('label', 'not food', 'description', 'No real food is a main subject, or food only appears on a screen, monitor, poster or printed image.')
           ),
           OBJECT_CONSTRUCT('task_description', 'Decide whether a phone photo shows real food or drink as a main subject.', 'output_mode', 'single'),
           TRUE
         ) AS res
  FROM FOOD_PHOTO_MAP.CORE.PHOTOS_META m
  WHERE TRUE
)
SELECT photo_id, res:value:labels::ARRAY, res::VARIANT, res:error::STRING, 'stage1' FROM r;
