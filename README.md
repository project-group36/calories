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

1. 政府資料開放平臺下載最新年版「全臺灣 20 公尺網格數值地形模型 DTM」，放在 `tools/dem/raw/`（不進 git）。
2. `backend\.venv\Scripts\python tools\dem\build_campus_dem.py tools\dem\raw\檔名.tif`
3. 產生 `backend/data/campus_dem.npz`。沒有這個檔時，後端自動改用 Open-Meteo 高度 API。

## App

見 [mobile/ANDROID_SETUP.md](mobile/ANDROID_SETUP.md)。只支援 Android。

## Python 比例

```powershell
cloc backend tools mobile/lib --exclude-dir=.venv
```
`.gitattributes` 已把 Flutter 自動產生的 `mobile/android/` 排除在 GitHub 語言統計外。
