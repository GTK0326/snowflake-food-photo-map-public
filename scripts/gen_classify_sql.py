"""taxonomy/ のカテゴリ定義から AI_CLASSIFY を実行する SQL を生成する。

使い方: python gen_classify_sql.py <run_name> [where 句] [カテゴリ定義ファイル名] [画像フォルダ] > sql/04_classify_stage1.sql など
カテゴリ定義ファイル名の既定は categories.json（21分類）、画像フォルダの既定は classify。
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def q(s: str) -> str:
    return "'" + s.replace("'", "''") + "'"


def main():
    run_name = sys.argv[1]
    where = sys.argv[2] if len(sys.argv) > 2 else "TRUE"
    cfg_name = sys.argv[3] if len(sys.argv) > 3 else "categories.json"
    folder = sys.argv[4] if len(sys.argv) > 4 else "classify"
    cfg = json.loads((ROOT / "taxonomy" / cfg_name).read_text(encoding="utf-8"))
    cats = ",\n    ".join(
        f"OBJECT_CONSTRUCT('label', {q(c['label'])}, 'description', {q(c['description'])})"
        for c in cfg["categories"])
    print(f"""USE WAREHOUSE FOOD_MAP_WH;
INSERT INTO FOOD_PHOTO_MAP.CORE.PHOTO_LABELS (photo_id, labels, raw_result, error, run_name)
WITH r AS (
  SELECT m.photo_id,
         AI_CLASSIFY(
           TO_FILE('@FOOD_PHOTO_MAP.CORE.PHOTOS', '{folder}/' || m.photo_id || '.jpg'),
           ARRAY_CONSTRUCT(
    {cats}
           ),
           OBJECT_CONSTRUCT('task_description', {q(cfg['task_description'])}, 'output_mode', {q(cfg['output_mode'])}),
           TRUE
         ) AS res
  FROM FOOD_PHOTO_MAP.CORE.PHOTOS_META m
  WHERE {where}
)
SELECT photo_id, res:value:labels::ARRAY, res::VARIANT, res:error::STRING, {q(run_name)} FROM r;""")


if __name__ == "__main__":
    main()
