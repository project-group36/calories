# Android 專案設定（產生 android/ 資料夾後做一次）

`mobile/` 目前只有我們自己寫的 `lib/` 和 `pubspec.yaml`。Android 專案外殼要用 Flutter 產生：

```powershell
cd mobile
flutter create --platforms=android --org tw.group36 --project-name calorie_app .
flutter pub get
```

`flutter create .` 不會覆蓋已存在的 `lib/main.dart`；若有被改掉，用 `git checkout mobile/lib` 還原。

## 1. 權限：`android/app/src/main/AndroidManifest.xml`

在 `<manifest>` 裡、`<application>` 之前加入：

```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.ACTIVITY_RECOGNITION"/>
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
<uses-permission android:name="android.permission.WAKE_LOCK"/>
<uses-permission android:name="android.permission.CAMERA"/>
```

開發期連本機 http 後端，在 `<application ...>` 標籤加上 `android:usesCleartextTraffic="true"`（部署到 https 後可以拿掉）。

## 2. 最低版本：`android/app/build.gradle(.kts)`

`defaultConfig` 裡設定 `minSdk = 23`（flutter_secure_storage、geolocator 需要）。

## 3. 執行

```powershell
# 模擬器（後端在同一台電腦）
flutter run
# 實體手機（同一個 Wi-Fi，後端用 --host 0.0.0.0 啟動）
flutter run --dart-define=API_BASE=http://電腦區網IP:8000
# 雲端
flutter build apk --release --dart-define=API_BASE=https://你們的網址
```

步數與 GPS 一定要用實體 Android 手機測，模擬器沒有計步器。
