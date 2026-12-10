# 部署到雲端（Render）

部署後後端會有固定的 https 網址，手機用任何網路都連得到，APK 只要打包一次。

## 第一次部署（約 15 分鐘，一個人做一次就好）

1. **把 `render.yaml` 合併進 `main`**。Render 只看 `main` branch。
2. 到 <https://render.com> 用 GitHub 帳號登入，授權它讀取 `project-group36/calories` 這個 repo。
   - 如果 repo 在 GitHub organization 底下，要由 org 管理員同意授權。
3. Render 後台 → **New → Blueprint** → 選 `calories` repo。Render 會讀 `render.yaml`，建立兩樣東西：
   - `calories-api`：後端（免費方案）
   - `calories-db`：PostgreSQL 資料庫（免費方案）
4. Render 會要你填 **`GEMINI_API_KEY`**，貼上 Gemini 的 API Key。其他設定都已經寫在 `render.yaml` 裡，`JWT_SECRET` 會自動產生。
5. 按 **Apply**，等 3–5 分鐘。部署紀錄（Logs）出現 `已匯入 1439 筆` 和 `Application startup complete` 就是成功了。
6. 在 `calories-api` 頁面左上角複製網址，例如 `https://calories-api-xxxx.onrender.com`。
   - 打開 `網址/docs` 看得到 API 文件就代表正常。
7. （選做）灌 Demo 資料到雲端：到 Render 的 `calories-db` 頁面 → **Connect → External** 複製網址，然後在自己電腦執行：
   ```powershell
   $env:DATABASE_URL = "貼上 External Database URL"
   backend\.venv\Scripts\python tools\seed_demo.py --reset
   Remove-Item Env:DATABASE_URL
   ```

## 用三把 Gemini 金鑰分攤辨識流量

1. 在 Google AI Studio 建立金鑰，三把金鑰各用一個 Google Cloud 專案，並確認各專案有辨識模型的配額。
2. 到 Render 的 **calories-api → Environment**，保留 `GEMINI_API_KEY`，並填入 `GEMINI_API_KEY_SECONDARY` 和 `GEMINI_API_KEY_TERTIARY`。有設定 `GEMINI_API_KEYS` 時，後端會優先使用該清單。
3. 部署後用不同的食物照片測試，再到 AI Studio 的 **Usage** 依專案查看使用量。

## 打包 APK

```powershell
cd mobile
flutter build apk --release --dart-define=API_BASE=https://calories-api-xxxx.onrender.com
```
打包好的 APK 在 `mobile\build\app\outputs\flutter-apk\app-release.apk`，傳給大家安裝即可。網址不變，之後只有改 App 程式才需要重新打包。

## 之後改程式

| 改了什麼 | 要做什麼 |
|---|---|
| 後端（`backend/`） | 合併進 `main`，Render 自動重新部署（2–3 分鐘），**手機不用重裝** |
| 校園食物 CSV | 合併進 `main`，重新部署時自動整批更新 |
| App（`mobile/`） | 重新打包 APK、重新安裝（舊資料都還在） |
| 在**已存在的資料表加欄位** | 程式不會自動改雲端的資料表。要用 `ALTER TABLE` 手動加欄位，或清空資料庫重建（Render → `calories-db` → 刪除再重新 Apply Blueprint） |

建議在自己的 branch 改，本機測試沒問題後再合併到 `main`。

## 免費方案的限制

- **閒置 15 分鐘會休眠**：休眠後第一次連線要等 30–60 秒。Demo 前先用瀏覽器打開 `網址/health` 把它叫醒。
- **免費資料庫有使用期限**（建立後約 30 天，以 Render 後台顯示為準）。到期前可以改用 [Neon](https://neon.tech) 的免費 PostgreSQL：在 Render 的 `calories-api` → Environment 把 `DATABASE_URL` 換成 Neon 的網址就好，程式不用改。
- 要看錯誤訊息：Render → `calories-api` → **Logs**。
