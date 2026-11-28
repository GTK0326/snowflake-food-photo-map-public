# snowflake-food-photo-map

スマホで撮った外食の写真を Snowflake に取り込み、AI で料理を分類し、店名を付けて地図で振り返る Streamlit in Snowflake のアプリです。

写真を stage に置いてからは、画像の縮小、AI_CLASSIFY による分類、Google Places API の呼び出し、地図アプリでの表示と手直しまで、すべて Snowflake の中で動きます。
手元で行うのは、Google Takeout の zip から写真を取り出して JPEG に変え、stage に上げるところまでです。

このリポジトリには、作者の写真やデータは含めていません。
自分の Google フォトと Google マップのデータで動かします。

## できること

- 写真の位置を地図に点で表示し、点を選ぶとその場所で撮った写真を表示する
- 料理のカテゴリ（21分類）と期間で絞り込む
- 店名を自動で付け、その理由を表示する
- 自動で付いた店名を、アプリ上で確定したり近くの店から選び直したりする
- 同じ場所で前後3時間以内に撮った写真を、同じ食事としてまとめて確定する
- 横向きの写真を回転し、その向きを保存する

## 構成

```mermaid
flowchart LR
  subgraph EXT[外部]
    PC[手元の PC<br>Google Takeout]
    GP[Google Places API]
    MP[(Snowflake Marketplace<br>Overture Maps)]
  end
  subgraph SF[Snowflake]
    ST[[stage<br>原寸画像 / 縮小画像]]
    SP1[ストアドプロシージャ<br>Python で縮小]
    AIC[AI_CLASSIFY]
    VIS[(「行った」リスト)]
    SP2[ストアドプロシージャ<br>Places API を呼ぶ]
    JDG[店名の判定 SQL]
    VW[(表示用ビュー)]
    APP[Streamlit in Snowflake]
    CNF[(確定した店)]
  end
  PC -->|PUT| ST
  PC -->|PUT| VIS
  ST <--> SP1
  ST -->|縮小画像| AIC --> JDG
  VIS --> SP2
  SP2 <-->|店名で検索| GP
  SP2 --> JDG
  MP -->|共有データ| JDG
  JDG --> VW --> APP
  ST -->|原寸画像| APP
  APP -->|確定・選び直し| CNF --> VW
```

## 必要なもの

- **Google フォトにバックアップした写真**
  Google Takeout で書き出します。位置情報付きの写真だけが地図に載ります。
- **Google マップの保存リスト「行った」**
  Google Takeout で書き出します。店名を付けるときに使います。
- **Snowflake のアカウント**
  AI_CLASSIFY と外部アクセス統合が使えるアカウントです。作者は Standard エディションで動かしました。
  外部アクセス統合の作成には ACCOUNTADMIN（または CREATE INTEGRATION の権限）が必要です。
- **Snowflake CLI**
  手元のファイルを PUT するのと、アプリをデプロイするのに使います。
- **Google Places API（New）のキー**
  Google Cloud のプロジェクトで Places API (New) を有効にして作ります。キーは Places API (New) だけに使えるよう制限してください。
- **Marketplace の Overture Maps（Places）**
  Snowflake Marketplace で Overture Maps の Places データを取得し、データベース名を `OVERTURE_MAPS_PLACES` にします。SQL は `OVERTURE_MAPS_PLACES.CARTO.PLACE` を参照します。
- **Python 3.10 以降**
  前処理のスクリプトで使います。

```powershell
pip install pillow pillow-heif exifread
```

## 手順

### 1. Google Takeout で書き出す

[Google Takeout](https://takeout.google.com/) で、次の2つを選んで書き出します。

- **Google フォト**
  写真と、撮影日時・位置が入った JSON が書き出されます。
- **保存済み**
  Google マップの保存リストが CSV で書き出されます。「行った」リストは `Takeout/保存済み/行った.csv` に入ります。

スクリプトは、Takeout を日本語で書き出したときのフォルダ名（`保存済み`、`ゴミ箱` など）を前提にしています。
別の言語で書き出した場合は、`scripts/prepare_visited.py` の `MEMBER` と `scripts/select_candidates.py` のフォルダ名を書き換えてください。

### 2. 手元で写真を選び、JPEG にする

```powershell
python scripts/build_inventory.py takeout-photos.zip out/inventory.csv
```

```powershell
python scripts/select_candidates.py out/inventory.csv out/candidates.csv
```

```powershell
python scripts/prepare_images.py takeout-photos.zip out/candidates.csv out/images
```

```powershell
python scripts/prepare_visited.py takeout-saved.zip out/visited.csv
```

それぞれ次のことをします。

1. **build_inventory.py**
   zip を展開せずに、全画像の撮影日時・位置・EXIF を一覧にします。
2. **select_candidates.py**
   AI に渡す写真を AI を使わずに絞り込みます。スマホのカメラで撮った写真（iPhone は EXIF のレンズ情報で背面カメラかどうかを判定）で、位置情報があるものだけを残します。スクリーンショットや保存画像はここで外れます。
3. **prepare_images.py**
   選んだ写真を JPEG にし、`display/`（原寸）、`classify/`（長辺384pxの縮小版）、`photos.csv`（メタデータ）を作ります。HEIC もここで JPEG に変わります。
4. **prepare_visited.py**
   「行った」リストから店名と Google マップの ID を取り出します。

### 3. Snowflake に取り込んで分類する

`sql/` のファイルを番号順に実行します。
`sql/02_load.sql` は `<OUT_DIR>` と `<VISITED_CSV>` を自分のパスに置き換えてから、Snowflake CLI で実行します。

```powershell
snow sql -c <接続名> -f sql/01_setup.sql
```

```powershell
snow sql -c <接続名> -f sql/02_load.sql
```

1. **01_setup.sql**
   ウェアハウス・データベース・stage・表を作ります。AI_CLASSIFY で使うため、stage は `SNOWFLAKE_SSE` で暗号化します。
2. **02_load.sql**
   原寸画像・メタデータ・「行った」リストを取り込みます。
3. **03_resize_in_snowflake.sql**
   AI_CLASSIFY に渡す縮小版を、Python のストアドプロシージャで Snowflake の中で作ります。
   縮小版を手元で作って PUT した場合（`02_load.sql` のコメントを外した場合）は不要です。
4. **04_classify_stage1.sql**
   すべての写真を「食べ物 / 食べ物以外」の2択で分類します。
5. **05_classify_stage2.sql**
   食べ物と判定した写真だけを21分類にかけます。
6. **06_app_base.sql**
   カテゴリ表と、食べ物の写真1枚1行のビューを作ります。

AI_CLASSIFY の SQL は、`taxonomy/` のカテゴリ定義から `scripts/gen_classify_sql.py` で作り直せます。

### 4. 店名を付ける

1. **07_store_candidates.sql**
   写真から200m 以内にある Overture の場所を集めます。
2. **08_store_name_udfs.sql**
   店名を比べるための関数を作ります。
3. **09_places_access.sql**
   ネットワークルール・シークレット・外部アクセス統合を作ります。シークレットの行は、`<API キー>` を自分のキーに置き換えて実行してください。
4. **10_visited_geo.sql**
   「行った」の店名で Places API を検索し、Google マップの ID（CID）が一致した結果だけを採用します。まず少ない件数で試してから、残りを取得します。

```sql
CALL FOOD_PHOTO_MAP.CORE.FETCH_VISITED_GEO(5);
CALL FOOD_PHOTO_MAP.CORE.FETCH_VISITED_GEO(1000);
```

5. **11_photo_store.sql**
   写真ごとに店名を付けます。範囲内に「行った」の店が1軒だけ → Overture の店名が「行った」と一致 → 範囲内の飲食店が1軒だけ、の順に判定し、決められなければ店名なしにします。
6. **12_visited_choices_and_cleanup.sql**
   アプリで使う候補を残してから、Places API で取得した緯度経度・店名・住所を消します（下の「Places API の保存制限」を参照）。
7. **13_app_views.sql**
   アプリで確定した店の表と、アプリ用のビューを作ります。
8. **14_photo_rotation.sql**
   写真の向きを保存する表を作ります。

### 5. アプリをデプロイする

```powershell
cd app
```

```powershell
snow streamlit deploy --replace -c <接続名>
```

`app/snowflake.yml` で、ウェアハウスで動くランタイム（`SYSTEM$WAREHOUSE_RUNTIME`）を指定しています。

手元で動かすときは、`~/.snowflake/connections.toml` の接続名を環境変数 `SNOWFLAKE_CONNECTION` に入れてから起動します（既定は `default`）。

```powershell
streamlit run app/streamlit_app.py
```

## Places API の保存制限

[Places API のポリシー](https://developers.google.com/maps/documentation/places/web-service/policies)では、place ID は期限なく保存できますが、緯度経度は30日までの一時保存に限られています。

そのため、`12_visited_choices_and_cleanup.sql` で、写真と店を結び付けた結果と、アプリで選び直すときの候補を残してから、取得した緯度経度・店名・住所を消します。
結び付けた結果は残るので、写真を追加しない限り Places API を呼び直す必要はありません。

写真を追加したときは、次の順に実行します。

1. `10_visited_geo.sql` で位置を取り直す
2. `11_photo_store.sql` で店名を付け直す
3. `12_visited_choices_and_cleanup.sql` で候補を残して、取得した内容を消す

## 料金の目安

作者の環境（写真2,547枚）では、50枚で試した実測から次のように見積もりました。

- **1段目（2択）**
  1枚あたり約0.0014 AI クレジット。
- **2段目（21分類）**
  1枚あたり約0.0031 AI クレジット。1段目で食べ物と判定した写真（作者の場合は約3割）だけにかけます。

Places API の Text Search は、「行った」リストの件数だけ呼び出します。料金は Google Maps Platform の料金表で確認してください。

## 注意

- 写真・撮影位置・「行った」リストは個人の行動履歴です。共有する Snowflake アカウントに入れるときは、権限の設定に気をつけてください。
- カテゴリ（`taxonomy/categories.json`）は簡易的に作ったもので、分類の精度を詰めてはいません。
- `03_resize_in_snowflake.sql` は、作者の環境では20枚で動作を確かめました。全件は手元で縮小したものを使っています。
