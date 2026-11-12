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
