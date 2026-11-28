"""食べ物写真マップ（Streamlit in Snowflake）

地図上の地点を選ぶと、その場所で撮った料理の写真（原寸）と撮影日時・カテゴリを表示する。
カテゴリと期間で絞り込める。
店名は自動で付け（理由つきで表示）、ユーザーが OK または選び直したものだけを「確定」とする。
写真は回転でき、回した向きは保存されて次からもその向きで表示される。
"""
import io
import json
import math

import pandas as pd
import pydeck as pdk
import streamlit as st
from PIL import Image

STAGE = "@FOOD_PHOTO_MAP.CORE.PHOTOS"
SAME_PLACE_M = 50  # 選んだ地点から何 m 以内を「同じ場所」とみなすか


def get_session():
    try:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()
    except Exception:  # ローカル実行時は ~/.snowflake/connections.toml の接続を使う
        from snowflake.snowpark import Session
        import os
        return Session.builder.config("connection_name", os.environ.get("SNOWFLAKE_CONNECTION", "default")).create()


session = get_session()


@st.cache_data(ttl=3600)
def load_photos() -> pd.DataFrame:
    df = session.sql("""
        SELECT photo_id, taken_at_jst, latitude, longitude, labels_ja, store_name, store_method, confirmed_at,
               auto_store_name, auto_method, auto_distance_m, auto_overture_id, auto_google_place_id,
               auto_n_visited, auto_n_eateries, search_radius_m, display_path, thumb_path
        FROM FOOD_PHOTO_MAP.APP.FOOD_PHOTOS
    """).to_pandas()
    df.columns = [c.lower() for c in df.columns]
    df["labels_ja"] = df["labels_ja"].apply(lambda s: json.loads(s) if isinstance(s, str) else list(s))
    df["taken_at_jst"] = pd.to_datetime(df["taken_at_jst"])
    df["date"] = df["taken_at_jst"].dt.date
    df["label_text"] = df["labels_ja"].apply(" / ".join)
    df["taken_text"] = df["taken_at_jst"].dt.strftime("%Y-%m-%d %H:%M")
    df["store_text"] = df.apply(store_tooltip, axis=1)
    return df


CONFIRMED = ("confirmed", "confirmed_none")


def store_tooltip(r) -> str:
    if r["store_method"] in CONFIRMED:
        return f"{r['store_name']}（確定）" if pd.notna(r["store_name"]) else "店名なし（確定）"
    return f"{r['store_name']}（自動）" if pd.notna(r["store_name"]) else ""


def auto_reason(r) -> str:
    """自動で店名を付けた（付けなかった）理由。"""
    m, d, radius = r["auto_method"], r["auto_distance_m"], r["search_radius_m"]
    dist = f"写真から {d:.0f}m" if pd.notna(d) else ""
    if m == "auto_visited_geo":
        return f"自動: 写真の {radius:.0f}m 以内にある「行った」の店はこの 1 軒だけ（{dist}）"
    if m == "auto_visited_name":
        return f"自動: 写真の {radius:.0f}m 以内にある Overture の店の名前が「行った」と一致（{dist}）"
    if m == "visited_ambiguous":
        return (f"自動（仮）: 写真の {radius:.0f}m 以内に「行った」の店が {int(r['auto_n_visited'])} 軒あり、"
                f"一番近い店を表示（{dist}）")
    if m == "single_nearby":
        return f"自動（推定）: 写真の {radius:.0f}m 以内にある飲食店（Overture）はこの 1 軒だけ（{dist}）"
    return f"自動: 写真の {radius:.0f}m 以内に「行った」の店も、1 軒に絞れる飲食店もない"


def store_reason(r) -> str:
    if r["store_method"] in CONFIRMED:
        when = f"（{pd.to_datetime(r['confirmed_at']):%Y/%m/%d}）" if pd.notna(r.get("confirmed_at")) else ""
        return f"確定: あなたが選んだ店{when}" if r["store_method"] == "confirmed" else f"確定: 該当なしとして確定{when}"
    return auto_reason(r)


NONE_CHOICE = "（該当なし）"
SAME_MEAL_HOURS = 3  # 同じ場所（50m 以内）で撮影時刻が前後この時間以内の写真は、同じ食事とみなしてまとめて確定する


@st.cache_data(ttl=3600, show_spinner=False)
def load_choices(photo_id: str) -> pd.DataFrame:
    df = session.sql("""
        SELECT source, overture_id, google_place_id, place_name, basic_category, distance_m
        FROM FOOD_PHOTO_MAP.APP.STORE_CHOICES WHERE photo_id = ? ORDER BY source_rank, distance_m
    """, params=[photo_id]).to_pandas()
    df.columns = [c.lower() for c in df.columns]
    return df


def _refresh_overrides(photo_ids: list[str]) -> None:
    """保存後の店名をビューから読み直し、このセッションの表示用に持っておく。
    地図のデータ（キャッシュ）は読み直さないので、地図の選択はそのまま残る。"""
    rows = session.sql(f"""
        SELECT photo_id, store_name, store_method, confirmed_at FROM FOOD_PHOTO_MAP.APP.FOOD_PHOTOS
        WHERE photo_id IN ({",".join("?" * len(photo_ids))})
    """, params=photo_ids).collect()
    overrides = st.session_state.setdefault("store_overrides", {})
    for r in rows:
        overrides[r["PHOTO_ID"]] = (r["STORE_NAME"], r["STORE_METHOD"], r["CONFIRMED_AT"])
    load_photos.clear()  # 次に全体を読み直したとき（絞り込みの変更・ページの再読み込み）に地図にも反映する


def save_store(photo_ids: list[str], overture_id, google_place_id, store_name) -> None:
    for pid in photo_ids:
        session.sql("""
            MERGE INTO FOOD_PHOTO_MAP.CORE.PHOTO_STORE_CONFIRMED t
            USING (SELECT ? AS photo_id, ? AS overture_id, ? AS google_place_id, ? AS store_name) s
              ON t.photo_id = s.photo_id
            WHEN MATCHED THEN UPDATE SET overture_id = s.overture_id, google_place_id = s.google_place_id,
                                         store_name = s.store_name, confirmed_at = CURRENT_TIMESTAMP()
            WHEN NOT MATCHED THEN INSERT (photo_id, overture_id, google_place_id, store_name)
                                  VALUES (s.photo_id, s.overture_id, s.google_place_id, s.store_name)
        """, params=[pid, overture_id, google_place_id, store_name]).collect()
    _refresh_overrides(photo_ids)


def clear_store(photo_ids: list[str]) -> None:
    for pid in photo_ids:
        session.sql("DELETE FROM FOOD_PHOTO_MAP.CORE.PHOTO_STORE_CONFIRMED WHERE photo_id = ?", params=[pid]).collect()
    _refresh_overrides(photo_ids)


def apply_overrides(df: pd.DataFrame) -> pd.DataFrame:
    overrides = st.session_state.get("store_overrides", {})
    if not overrides:
        return df
    df = df.copy()
    for pid, (name, method, confirmed_at) in overrides.items():
        df.loc[df["photo_id"] == pid, ["store_name", "store_method", "confirmed_at"]] = [name, method, confirmed_at]
    df["store_text"] = df.apply(store_tooltip, axis=1)
    return df


def store_editor(r: pd.Series, here: pd.DataFrame) -> None:
    """店を確定する。自動で付いた店をそのまま OK するか、近くの店から選び直す。"""
    choices = load_choices(r["photo_id"])
    has_auto = pd.notna(r["auto_store_name"])
    if has_auto and not (choices["place_name"] == r["auto_store_name"]).any():
        # 自動で付いた店（「行った」の店など）が候補にないときは先頭に足す
        auto_row = pd.DataFrame([{"source": "auto", "overture_id": r["auto_overture_id"],
                                  "google_place_id": r["auto_google_place_id"], "place_name": r["auto_store_name"],
                                  "basic_category": "自動で付いた店", "distance_m": r["auto_distance_m"]}])
        choices = pd.concat([auto_row, choices], ignore_index=True)
    labels = [NONE_CHOICE] + [
        f"◎ {c.place_name}（自動で付いた店・{c.distance_m:.0f}m）" if c.source == "auto"
        else f"★ {c.place_name}（行った・{c.distance_m:.0f}m）" if c.source == "visited"
        else f"{c.place_name}（{c.basic_category}・{c.distance_m:.0f}m）"
        for c in choices.itertuples()]
    shown = r["store_name"] if pd.notna(r["store_name"]) else None
    hit = [i for i, c in enumerate(choices.itertuples(), 1) if shown and c.place_name == shown]
    current = hit[0] if hit else 0

    # 同じ食事: この場所（50m 以内）で、撮影時刻が前後 SAME_MEAL_HOURS 時間以内の、まだ確定していない写真
    gap = (here["taken_at_jst"] - r["taken_at_jst"]).abs()
    same_meal = here[(gap <= pd.Timedelta(hours=SAME_MEAL_HOURS)) & ~here["store_method"].isin(CONFIRMED)]["photo_id"].tolist()
    if r["photo_id"] not in same_meal:
        same_meal.append(r["photo_id"])
    all_key = f"all_{r['photo_id']}"

    def targets() -> list[str]:
        return same_meal if st.session_state.get(all_key, True) and len(same_meal) > 1 else [r["photo_id"]]

    confirmed = r["store_method"] in CONFIRMED
    if len(same_meal) > 1:
        st.checkbox(f"前後 {SAME_MEAL_HOURS} 時間にこの場所で撮った未確定の写真（{len(same_meal)} 枚）にまとめて適用",
                    value=True, key=all_key)
    if not confirmed and has_auto:
        n = len(targets())
        if st.button(f"この店で OK（{n} 枚）" if n > 1 else "この店で OK", key=f"ok_{r['photo_id']}", type="primary"):
            save_store(targets(), r["auto_overture_id"], r["auto_google_place_id"], r["auto_store_name"])
            st.rerun(scope="fragment")
    with st.expander("確定した店を変更する" if confirmed else "店を選び直す"):
        n_visited = int((choices["source"] == "visited").sum())
        n_auto = int((choices["source"] == "auto").sum())
        head = "◎自動で付いた店 → " if n_auto else ""
        star = f"★「行った」{n_visited} 件 → " if n_visited else ""
        pick = st.selectbox(f"200m 以内の店（{head}{star}飲食店 {len(choices) - n_visited - n_auto} 件・それぞれ近い順）",
                            labels, index=current, key=f"pick_{r['photo_id']}")
        b1, b2 = st.columns(2)
        n = len(targets())
        if b1.button(f"この店で確定（{n} 枚）" if n > 1 else "この店で確定", key=f"save_{r['photo_id']}"):
            if pick == NONE_CHOICE:
                save_store(targets(), None, None, None)
            else:
                c = choices.iloc[labels.index(pick) - 1]
                save_store(targets(), c["overture_id"], c["google_place_id"], c["place_name"])
            st.rerun(scope="fragment")
        if confirmed and b2.button("確定を取り消す", key=f"clear_{r['photo_id']}"):
            clear_store([r["photo_id"]])
            st.rerun(scope="fragment")


@st.cache_data(ttl=3600)
def load_categories() -> list[str]:
    rows = session.sql("""
        SELECT label_ja FROM FOOD_PHOTO_MAP.APP.CATEGORIES
        WHERE label <> 'not food' ORDER BY sort_order
    """).collect()
    return [r[0] for r in rows]


@st.cache_data(ttl=3600, max_entries=200, show_spinner=False)
def load_image(path: str) -> bytes:
    return session.file.get_stream(f"{STAGE}/{path}").read()


@st.cache_data(ttl=3600, max_entries=200, show_spinner=False)
def load_display(path: str, rotate_cw: int) -> bytes:
    """表示用の画像。rotate_cw 度だけ時計回りに回す（stage の画像は書き換えない）。"""
    raw = load_image(path)
    if rotate_cw % 360 == 0:
        return raw
    buf = io.BytesIO()
    Image.open(io.BytesIO(raw)).rotate(-rotate_cw, expand=True).save(buf, format="JPEG", quality=92)
    return buf.getvalue()


def load_rotations(photo_ids: list[str]) -> dict:
    """保存されている向き。回すたびに変わるのでキャッシュしない（対象は選んだ場所の写真だけなので軽い）。"""
    rows = session.sql(f"""
        SELECT photo_id, rotate_cw FROM FOOD_PHOTO_MAP.CORE.PHOTO_ROTATION
        WHERE photo_id IN ({",".join("?" * len(photo_ids))})
    """, params=photo_ids).collect()
    return {r["PHOTO_ID"]: int(r["ROTATE_CW"]) for r in rows}


def save_rotation(photo_id: str, rotate_cw: int) -> None:
    session.sql("""
        MERGE INTO FOOD_PHOTO_MAP.CORE.PHOTO_ROTATION t
        USING (SELECT ? AS photo_id, ? AS rotate_cw) s ON t.photo_id = s.photo_id
        WHEN MATCHED THEN UPDATE SET rotate_cw = s.rotate_cw, updated_at = CURRENT_TIMESTAMP()
        WHEN NOT MATCHED THEN INSERT (photo_id, rotate_cw) VALUES (s.photo_id, s.rotate_cw)
    """, params=[photo_id, rotate_cw % 360]).collect()


def distance_m(lat1, lon1, lat2, lon2) -> float:
    r = 6_371_000
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


@st.fragment
def show_place(here: pd.DataFrame) -> None:
    """選んだ地点の写真欄。店の確定・取り消しで再実行されるのはこの欄だけなので、地図の選択は外れない。"""
    here = apply_overrides(here)
    st.subheader(f"この場所の写真（{len(here)} 枚）")
    rotations = load_rotations(here["photo_id"].tolist())
    for _, r in here.iterrows():
        left, right = st.columns([3, 2])
        cw = rotations.get(r["photo_id"], 0)
        with left:
            with st.spinner("写真を読み込み中…"):
                st.image(load_display(r["display_path"], cw), use_container_width=True)
            b1, b2, _ = st.columns([1, 1, 2])
            if b1.button("↺ 左へ", key=f"rotl_{r['photo_id']}"):
                save_rotation(r["photo_id"], cw - 90)
                st.rerun(scope="fragment")
            if b2.button("↻ 右へ", key=f"rotr_{r['photo_id']}"):
                save_rotation(r["photo_id"], cw + 90)
                st.rerun(scope="fragment")
        with right:
            st.markdown(f"### {r['store_name']}" if pd.notna(r["store_name"]) else "### 店名なし")
            st.caption(store_reason(r))
            if r["store_method"] in CONFIRMED and r["auto_method"] != "none":
                ref = f"：{r['auto_store_name']}" if pd.notna(r["auto_store_name"]) else ""
                st.caption(f"（参考）{auto_reason(r)}{ref}")
            store_editor(r, here)
            st.markdown(f"**{r['taken_at_jst']:%Y年%m月%d日 %H:%M}**")
            st.markdown("　".join(f"`{l}`" for l in r["labels_ja"]))
            st.caption(f"緯度 {r['latitude']:.5f} / 経度 {r['longitude']:.5f}")


st.set_page_config(page_title="食べ物写真マップ", layout="wide")
st.title("食べ物写真マップ")

photos = apply_overrides(load_photos())
categories = load_categories()

# ---- 絞り込み ----
with st.sidebar:
    st.header("絞り込み")
    picked = st.multiselect("カテゴリ", categories, placeholder="すべて")
    dmin, dmax = photos["date"].min(), photos["date"].max()
    period = st.date_input("期間", value=(dmin, dmax), min_value=dmin, max_value=dmax)
    area = st.radio("表示範囲", ["日本", "世界"], horizontal=True)

view = photos
if picked:
    view = view[view["labels_ja"].apply(lambda ls: any(l in picked for l in ls))]
if isinstance(period, tuple) and len(period) == 2:
    view = view[(view["date"] >= period[0]) & (view["date"] <= period[1])]

c1, c2, c3 = st.columns(3)
c1.metric("写真", f"{len(view):,} 枚")
c2.metric("場所（約50m単位）", f"{view[['latitude', 'longitude']].round(3).drop_duplicates().shape[0]:,} か所")
c3.metric("期間", f"{view['date'].min():%Y/%m/%d} 〜 {view['date'].max():%Y/%m/%d}" if len(view) else "-")

# ---- 地図 ----
initial = (pdk.ViewState(latitude=36.2, longitude=138.0, zoom=4.3) if area == "日本"
           else pdk.ViewState(latitude=25.0, longitude=135.0, zoom=1.3))
layer = pdk.Layer(
    "ScatterplotLayer",
    id="photos",
    data=view[["photo_id", "latitude", "longitude", "taken_text", "label_text", "store_text"]],
    get_position="[longitude, latitude]",
    get_radius=60,
    radius_min_pixels=4,
    radius_max_pixels=14,
    get_fill_color=[214, 69, 65, 190],
    get_line_color=[255, 255, 255],
    line_width_min_pixels=1,
    stroked=True,
    pickable=True,
)
deck = pdk.Deck(
    layers=[layer],
    initial_view_state=initial,
    tooltip={"text": "{store_text}\n{taken_text}\n{label_text}"},
)
event = st.pydeck_chart(deck, on_select="rerun", selection_mode="single-object", key="map", height=560)

# ---- 選んだ地点の写真 ----
selected = (event.selection or {}).get("objects", {}).get("photos", []) if event else []
if not selected:
    st.info("地図の点を選ぶと、その場所で撮った写真が表示されます。")
else:
    s = selected[0]
    here = view[view.apply(lambda r: distance_m(s["latitude"], s["longitude"], r["latitude"], r["longitude"]) <= SAME_PLACE_M,
                           axis=1)].sort_values("taken_at_jst")
    show_place(here)
