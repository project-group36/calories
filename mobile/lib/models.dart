import 'package:calorie_app/language.dart';
// 後端回傳資料的簡單對應。欄位名稱與後端 /docs 一致。

double _d(dynamic v) => (v as num?)?.toDouble() ?? 0;
DateTime _t(dynamic v) => DateTime.parse(v as String).toLocal();
DateTime _utc(dynamic v) => DateTime.parse('${v as String}Z').toLocal(); // 後端存 UTC、不帶時區

class Profile {
  Profile.fromJson(Map<String, dynamic> j)
      : username = j['username'],
        displayName = j['display_name'],
        gender = j['gender'],
        birthday = j['birthday'] == null ? null : DateTime.parse(j['birthday']),
        heightCm = (j['height_cm'] as num?)?.toDouble(),
        weightKg = (j['weight_kg'] as num?)?.toDouble(),
        bmi = (j['bmi'] as num?)?.toDouble(),
        bmiCategory = j['bmi_category'],
        bmr = (j['bmr'] as num?)?.toDouble(),
        complete = j['profile_complete'],
        avatarVersion = j['avatar_version'];
  final String username, displayName;
  final int? avatarVersion; // null = 沒有頭像
  final String? gender, bmiCategory;
  final DateTime? birthday;
  final double? heightCm, weightKg, bmi, bmr;
  final bool complete;
}

class Entry {
  Entry.fromJson(Map<String, dynamic> j)
      : kind = j['kind'],
        id = j['id'],
        name = j['name'],
        kcal = _d(j['kcal']),
        time = _t(j['time']),
        editable = j['editable'],
        deletable = j['deletable'],
        subtitle = null;

  /// 不是使用者記錄的項目（基礎代謝、步數），只在歷史明細顯示，不能改也不能刪。
  Entry.computed({required this.kind, required this.name, required this.kcal, required this.time, required this.subtitle})
      : id = 0,
        editable = false,
        deletable = false;
  final String kind; // food | burn | run | bmr | steps
  final int id;
  final String name;
  final double kcal; // 攝取為正、消耗為負
  final DateTime time;
  final bool editable, deletable;
  final String? subtitle; // 有值時取代時間顯示
}

class Summary {
  Summary.fromJson(Map<String, dynamic> j)
      : date = j['date'] as String?,
        intake = _d(j['intake']),
        burn = _d(j['burn']),
        net = _d(j['net']),
        bmr = _d(j['bmr']),
        steps = j['steps'],
        walkingSteps = j['walking_steps'] ?? j['steps'],
        stepsKcal = _d(j['steps_kcal']),
        equivalentRunKm = _d(j['equivalent_run_km']),
        equivalentCycleKm = _d(j['equivalent_cycle_km']),
        equivalentSwimMin =
            (j['equivalent_swim_min'] as Map?)?.map((k, v) => MapEntry(k as String, _d(v))) ?? const {},
        profileComplete = j['profile_complete'],
        entries = (j['entries'] as List).map((e) => Entry.fromJson(e)).toList();
  final String? date; // 後端的台北日期 YYYY-MM-DD
  final double intake, burn, net, bmr, stepsKcal, equivalentRunKm;
  final double equivalentCycleKm; // 換算成騎車要幾公里
  final Map<String, double> equivalentSwimMin; // 換算成游泳各強度要幾分鐘
  final int steps; // 全天步數（含跑步）
  final int walkingSteps; // 不含跑步期間的步數，步數熱量依此計算
  final bool profileComplete;
  final List<Entry> entries;
}

class HistoryDay {
  HistoryDay.fromJson(Map<String, dynamic> j)
      : date = DateTime.parse(j['date']),
        intake = (j['intake'] as num?)?.toDouble(),
        burn = (j['burn'] as num?)?.toDouble(),
        net = (j['net'] as num?)?.toDouble(),
        future = j['future'],
        beforeSignup = j['before_signup'] ?? false;
  final DateTime date;
  final double? intake, burn, net;
  final bool future;
  final bool beforeSignup; // 建立帳號以前的日子：沒有資料，畫面上留白

  /// 有數字可以顯示（不是未來、也不是建立帳號以前）。
  bool get hasData => !future && !beforeSignup;
}

class History {
  History.fromJson(Map<String, dynamic> j)
      : unit = j['unit'],
        start = DateTime.parse(j['start']),
        end = DateTime.parse(j['end']),
        signupDate = DateTime.parse(j['signup_date'] ?? '1970-01-01'),
        days = (j['days'] as List).map((e) => HistoryDay.fromJson(e)).toList(),
        totalNet = _d(j['total_net']),
        avgNet = _d(j['avg_net']),
        dayDetail = j['day_detail'] == null ? null : Summary.fromJson(j['day_detail']);
  final String unit;
  final DateTime start, end;
  final DateTime signupDate; // 建立帳號那天；整段期間都在這天以前就不能再往前翻
  final List<HistoryDay> days;

  /// 還能不能往前翻：這段期間的第一天比建立帳號那天晚才可以。
  bool get canGoBack => start.isAfter(signupDate);
  final double totalNet, avgNet;
  final Summary? dayDetail;
}

class Formula {
  Formula.fromJson(Map<String, dynamic> j)
      : title = j['title'],
        formula = j['formula'],
        note = j['note'];
  final String title, formula, note;
}

class RecognizedItem {
  RecognizedItem.fromJson(Map<String, dynamic> j)
      : name = j['name'],
        kcal = _d(j['kcal']),
        portion = j['portion'] ?? '',
        isDrink = j['is_drink'] ?? false,
        store = j['store'],
        sweetness = j['sweetness'],
        ice = j['ice'],
        source = j['source'] ?? 'ai';
  final String name, portion, source;
  final double kcal;
  final bool isDrink;
  final String? store, sweetness, ice;
}

class Recognition {
  Recognition.fromJson(Map<String, dynamic> j)
      : isFood = j['is_food'],
        items = (j['items'] as List).map((e) => RecognizedItem.fromJson(e)).toList(),
        totalKcal = _d(j['total_kcal']),
        message = j['message'];
  final bool isFood;
  final List<RecognizedItem> items;
  final double totalKcal;
  final String? message;
}

class DietAdviceResult {
  DietAdviceResult.fromJson(Map<String, dynamic> j)
      : hasData = j['has_data'] ?? false,
        message = j['message'],
        overview = j['advice']?['overview'] ?? '',
        suggestions = ((j['advice']?['suggestions'] as List?) ?? const []).cast<String>(),
        cautions = ((j['advice']?['cautions'] as List?) ?? const []).cast<String>(),
        loggedDays = j['stats']?['logged_days'] ?? 0,
        avgIntake = (j['stats']?['avg_intake'] as num?)?.round() ?? 0,
        avgBurn = (j['stats']?['avg_burn'] as num?)?.round() ?? 0,
        avgNet = (j['stats']?['avg_net'] as num?)?.round() ?? 0,
        topFoods = ((j['stats']?['top_foods'] as List?) ?? const []).cast<String>();
  final bool hasData;
  final String? message; // 沒有資料時的提示
  final String overview;
  final List<String> suggestions, cautions, topFoods;
  final int loggedDays, avgIntake, avgBurn, avgNet;
}

class Activity {
  Activity.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        type = j['type'] ?? 'run',
        intensity = j['intensity'],
        startedAt = _utc(j['started_at']),
        durationS = _d(j['duration_s']),
        distanceKm = _d(j['distance_km']),
        elevationGainM = _d(j['elevation_gain_m']),
        kcal = _d(j['kcal']),
        route = (j['route'] as List? ?? [])
            .map((seg) => (seg as List).map((p) => [for (final v in p as List) _d(v)]).toList())
            .toList();
  final int id;
  final String type; // run | cycle | swim
  final String? intensity; // 僅游泳：light | moderate | vigorous
  final DateTime startedAt;
  final double durationS, distanceKm, elevationGainM, kcal;
  final List<List<List<double>>> route; // 每段 [[lat, lng, t], ...]，t＝UNIX 秒（舊格式可能沒有）

  bool get hasMap => type != 'swim'; // 跑步、騎車有地圖；游泳沒有

  String get typeName => switch (type) { 'cycle' => tr.msgCycling, 'swim' => tr.msgSwimming, _ => tr.msgRunning };

  static Map<String, String> get intensityNames => {'light': tr.msgLight, 'moderate': tr.msgModerate, 'vigorous': tr.msgVigorous};
  String? get intensityName => intensityNames[intensity];
}
