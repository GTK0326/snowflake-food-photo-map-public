-- AI_CLASSIFY に渡す縮小画像を Snowflake 内で作る
--   stage の原寸画像（display/<id>.jpg）を読み、長辺 384px・JPEG 品質 85 に縮小して <出力フォルダ>/<id>.jpg に書き出す。
--   手元で縮小する scripts/prepare_images.py と同じ条件。縮小版を手元で作って PUT した場合は、このファイルは不要
--   作者の環境では 20 枚で動作を確かめた（XS ウェアハウスで 15.4 秒）。全件を一度に流すと時間がかかるため、LIMIT で分けて実行してもよい
USE WAREHOUSE FOOD_MAP_WH;

CREATE OR REPLACE PROCEDURE FOOD_PHOTO_MAP.CORE.RESIZE_FOR_CLASSIFY(PHOTO_IDS ARRAY, OUT_FOLDER STRING)
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python', 'pillow')
HANDLER = 'run'
AS $$
import io
from PIL import Image, ImageOps

STAGE = "@FOOD_PHOTO_MAP.CORE.PHOTOS"
LONG_SIDE = 384

def run(session, photo_ids, out_folder):
    done = []
    for pid in photo_ids:
        with session.file.get_stream(f"{STAGE}/display/{pid}.jpg") as f:
            im = ImageOps.exif_transpose(Image.open(f)).convert("RGB")
        im.thumbnail((LONG_SIDE, LONG_SIDE))
        buf = io.BytesIO()
        im.save(buf, format="JPEG", quality=85)
        buf.seek(0)
        session.file.put_stream(buf, f"{STAGE}/{out_folder}/{pid}.jpg", auto_compress=False, overwrite=True)
        done.append({"photo_id": pid, "width": im.width, "height": im.height})
    return done
$$;

-- まだ縮小版がない写真をすべて縮小する
CALL FOOD_PHOTO_MAP.CORE.RESIZE_FOR_CLASSIFY(
  (SELECT ARRAY_AGG(m.photo_id) FROM FOOD_PHOTO_MAP.CORE.PHOTOS_META m
   WHERE NOT EXISTS (SELECT 1 FROM DIRECTORY(@FOOD_PHOTO_MAP.CORE.PHOTOS) d
                     WHERE d.relative_path = 'classify/' || m.photo_id || '.jpg')),
  'classify');

ALTER STAGE FOOD_PHOTO_MAP.CORE.PHOTOS REFRESH;
