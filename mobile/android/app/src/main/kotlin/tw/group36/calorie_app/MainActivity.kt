package tw.group36.calorie_app

import io.flutter.embedding.android.FlutterFragmentActivity

// 用 FlutterFragmentActivity（不是 FlutterActivity）：
// Health Connect 的授權畫面要靠 registerForActivityResult 打開，只有 FragmentActivity 有這個功能。
class MainActivity : FlutterFragmentActivity()
