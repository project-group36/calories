# 熱量收支 App（Group 36）

清大、交大學生用的熱量收支 App：拍照估算攝取熱量、GPS 記錄跑步（含校園坡度修正），把攝取和消耗合併在同一個首頁。

```
mobile/   Flutter（Dart）  只負責畫面、讀感測器（步數、GPS、相機），不做任何計算
backend/  FastAPI（Python）所有公式、GPS 處理、坡度、Gemini 辨識、帳號、收支與歷史統計
tools/    Python 工具     DTM 裁切、校園食物匯入、GPS 模擬、Demo 資料
```

## 後端

```powershell
cd backend
py -3 -m venv .venv
.venv\Scripts\pip install -r requirements.txt
copy .env.example .env          # 填入 GEMINI_API_KEY、JWT_SECRET
.venv\Scripts\python -m pytest  # 測試
.venv\Scripts\uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

- API 文件：http://localhost:8000/docs
- Demo 資料：`backend\.venv\Scripts\python tools\seed_demo.py --reset`（帳號 demo／demo1234）
- 若 Windows 開了「智慧型應用程式控制」導致 SQLAlchemy 載入失敗，改用純 Python 版：
  `set DISABLE_SQLALCHEMY_CEXT=1` 後 `pip install --no-binary sqlalchemy --force-reinstall sqlalchemy`

## 部署到雲端

見 [DEPLOY.md](DEPLOY.md)（Render，設定檔是 `render.yaml`）。

## 坡度資料（內政部 20m DTM）

後端依序查：全台 20m 圖塊（`backend/data/taiwan_dem/`，已在 git，約 60 MB、432 塊）→ 校園 20m 檔（`backend/data/campus_dem.npz`）→ Open-Meteo 高度 API（約 90m，國外等沒有資料的地方）。

資料來源：內政部「2025年版全臺灣20公尺網格數值地形模型DTM資料」（[data.gov.tw/dataset/176927](https://data.gov.tw/dataset/176927)），政府資料開放授權條款－第1版。

重新產生全台圖塊（例如有新年版時）：
1. 下載「不分幅_台灣20MDEM」zip，解壓到 `tools/dem/raw/`（不進 git）。
2. `backend\.venv\Scripts\pip install tifffile`（只有這個工具需要）
3. `backend\.venv\Scripts\python tools\dem\build_taiwan_dem.py tools\dem\raw\taiwan_2025\DEM_tawiwan_V2025.tif`

校園檔由 `tools\dem\build_campus_dem.py` 產生，用法見該檔說明。

檢查與實測：
- [tools/dem/ELEVATION_CHECK.md](tools/dem/ELEVATION_CHECK.md)：全台 DTM 和 Open-Meteo 在 5 條校內外路線、5 座山頂的比較（由 `tools\dem\compare_elevation.py --report` 產生）。
- [tools/dem/FIELD_TEST.md](tools/dem/FIELD_TEST.md)：拿手機到校外實測的步驟與記錄表。
- 校外測試路線在 `tools/test_routes/`（台北、台中、高雄），由 `tools\test_routes\make_route.py` 沿 OpenStreetMap 道路產生，可在模擬器播放，或用 `tools\gps_simulator.py` 比較熱量。

## App

見 [mobile/ANDROID_SETUP.md](mobile/ANDROID_SETUP.md)。只支援 Android。

## Python 比例

```powershell
cloc backend tools mobile/lib --exclude-dir=.venv
```
`.gitattributes` 已把 Flutter 自動產生的 `mobile/android/` 排除在 GitHub 語言統計外。
