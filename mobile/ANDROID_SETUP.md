# Android 開發環境

`android/` 已用 `flutter create --platforms=android --org tw.group36` 產生，並加好權限（網路、計步、定位與前景服務、通知、相機）。

## 第一次設定（每台電腦做一次）

1. 安裝 Flutter（stable），把 `flutter\bin` 加進 PATH。
2. 安裝 Android Studio，第一次開啟選 **Standard** 設定，讓它下載 Android SDK。
3. 終端機執行 `flutter doctor --android-licenses`，全部輸入 `y` 接受授權。
4. Android Studio → Device Manager → 建立一台模擬器（Pixel 系列、最新 Android 版本）。
5. `flutter doctor` 的 Android toolchain 顯示 √ 就完成了。

> Windows 若開著「智慧型應用程式控制」，Flutter 的 Dart 程式會被擋掉，要先關閉（Windows 安全性 → 應用程式與瀏覽器控制）。

## 執行

```powershell
cd mobile
flutter pub get
# 模擬器（後端在同一台電腦，用 10.0.2.2 連到電腦的 localhost）
flutter run
# 實體手機（同一個 Wi-Fi，後端用 --host 0.0.0.0 啟動）
flutter run --dart-define=API_BASE=http://電腦區網IP:8000
# 打包 APK（連雲端後端）
flutter build apk --release --dart-define=API_BASE=https://你們的網址
```

步數與 GPS 一定要用實體 Android 手機測，模擬器沒有計步器。模擬器的 GPS 可以在 Extended controls → Location 匯入 GPX 路線。

## 步數來源（Health Connect）

今日步數會同時讀兩個地方，取比較大的那個（程式在 `lib/steps.dart`）：

- **Health Connect**：全天步數，App 沒開的時候走的也算。Android 14 以上內建（設定 → 安全性與隱私權 → 隱私權 → 健康資料同步）；Android 13 以下要從 Play 商店安裝「Health Connect」。
- **手機計步感測器**：即時，但只從當天第一次打開 App 開始算。手機沒有 Health Connect 或使用者不允許時，就只用這個。

實體手機測試步驟：

1. 第一次進首頁會先問「體能活動」權限，接著跳出 Health Connect 的授權畫面，勾選「步數」→ 允許。
2. 打開 Health Connect 確認裡面有今天的步數資料（要有手機本身、手錶或 Samsung Health 等 App 寫入步數）。
3. 首頁「今日步數」應接近 Health Connect 顯示的今日步數（Health Connect 可能晚幾分鐘才更新）。
4. 在授權畫面按「不允許」：之後開 App 不會再跳，首頁仍會用感測器算步數；想改回來，到 Health Connect → App 權限 → 熱量收支 打開「步數」，重開 App 即可。
5. 用沒裝 Health Connect 的 Android 9～13 手機：進首頁（第一次會在新手教學結束後）跳出「安裝 Health Connect？」。
   - 按「去安裝」→ 打開 Play 商店；裝好回到 App 會跳 Health Connect 授權畫面，允許後步數改讀 Health Connect。
   - 按「先不要」→ 之後開 App 不再自動提醒，步數用手機計步器；點首頁「今日步數」卡片可以再打開提醒。
