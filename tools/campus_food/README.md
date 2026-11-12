# 校園食物資料庫

`campus_foods.csv` 目前只有欄位名稱，資料由林家溱收集（Week 10）。

| 欄位 | 說明 | 範例 |
|---|---|---|
| campus | `NTHU`（清大）或 `NYCU`（交大） | NTHU |
| store | 店家名稱 | 水木餐廳 二樓自助餐 |
| item | 品項名稱 | 雞腿便當 |
| kcal | 一人份熱量 | 850 |
| aliases | 別名，用 `|` 分隔，可留空 | 雞腿飯|炸雞腿便當 |

- 熱量來源要可查證：店家公告、包裝營養標示、衛福部食品營養成分資料庫換算等，來源記在本資料夾的 `sources.md`。
- 檢查：`backend\.venv\Scripts\python tools\campus_food\import_campus_food.py tools\campus_food\campus_foods.csv --check`
- 匯入：同上，拿掉 `--check`。
