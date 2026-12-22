import 'package:calorie_app/language.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;

import 'models.dart';

/// 後端網址。模擬器預設 10.0.2.2（= 電腦的 localhost），實體手機或雲端用
/// flutter run --dart-define=API_BASE=http://192.168.x.x:8000
const apiBase = String.fromEnvironment('API_BASE', defaultValue: 'http://10.0.2.2:8000');

class ApiError implements Exception {
  ApiError(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

/// 所有後端呼叫。App 不做任何熱量計算，數字都來自這裡。
class Api {
  Api._();
  static final Api instance = Api._();

  final _storage = const FlutterSecureStorage();
  String? _token;
  void Function()? onUnauthorized;

  Future<bool> loadToken() async {
    _token = await _storage.read(key: 'token');
    return _token != null;
  }

  Future<void> _saveToken(String token) async {
    _token = token;
    await _storage.write(key: 'token', value: token);
  }

  /// 目前登入帳號的 ID（從 JWT 的 sub 取出，改帳號名稱也不會變）。沒登入或解析失敗回傳 null。
  String? get userId {
    final parts = _token?.split('.');
    if (parts == null || parts.length != 3) return null;
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      return payload is Map ? payload['sub']?.toString() : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> logout() async {
    _token = null;
    _avatarCache = null;
    await _storage.delete(key: 'token');
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Future<dynamic> _send(String method, String path,
      {Object? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 40)}) async {
    final uri = Uri.parse('$apiBase$path').replace(queryParameters: query);
    final req = http.Request(method, uri)..headers.addAll(_headers);
    if (body != null) req.body = jsonEncode(body);
    try {
      final res = await http.Response.fromStream(await req.send().timeout(timeout));
      return _decode(res);
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError(tr.msgCannotReachTheServer);
    }
  }

  Future<void> warmUp() async {
    var expired = false;
    Future<void> probe() async {
      for (var attempt = 0; ; attempt++) {
        try {
          final res = await http.get(Uri.parse('$apiBase/health'));
          final data = _decode(res);
          if (data is Map && data['ok'] == true) return;
          throw ApiError(tr.unavailable);
        } on ApiError catch (e) {
          if (attempt > 0 || !const [502, 503, 504].contains(e.status)) rethrow;
        } on http.ClientException {
          if (attempt > 0) rethrow;
        }
        if (expired) return;
        await Future<void>.delayed(const Duration(seconds: 2));
        if (expired) return;
      }
    }

    try {
      await probe().timeout(const Duration(seconds: 90), onTimeout: () {
        expired = true;
        throw ApiError(tr.unavailable);
      });
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError(tr.msgCannotReachTheServer);
    }
  }

  dynamic _decode(http.Response res) {
    if (res.headers['cf-mitigated'] == 'challenge') throw ApiError(tr.challenge);
    if (res.statusCode == 429) throw ApiError(tr.rateLimit, 429);
    if (res.statusCode >= 500 || (res.headers['content-type'] ?? '').contains('text/html')) {
      throw ApiError(tr.unavailable, res.statusCode);
    }
    final text = utf8.decode(res.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);
    if (res.statusCode >= 200 && res.statusCode < 300) return data;
    if (res.statusCode == 401 && _token != null) onUnauthorized?.call();
    throw ApiError(_errorMessage(data), res.statusCode);
  }

  String _errorMessage(dynamic data) {
    final detail = data is Map ? data['detail'] : null;
    if (detail is String) return detail;
    if (detail is List && detail.isNotEmpty && detail.first is Map) {
      final msg = (detail.first as Map)['msg']?.toString() ?? '';
      return msg.replaceFirst('Value error, ', '');
    }
    return tr.msgSomethingWentWrongTry;
  }

  // ---------- 帳號 ----------
  Future<bool> register(String name, String username, String password) async {
    final r = await _send('POST', '/auth/register', body: {'display_name': name, 'username': username, 'password': password});
    await _saveToken(r['token']);
    return r['profile_complete'] as bool;
  }

  Future<bool> login(String username, String password) async {
    final r = await _send('POST', '/auth/login', body: {'username': username, 'password': password});
    await _saveToken(r['token']);
    return r['profile_complete'] as bool;
  }

  Future<Profile> me() async => Profile.fromJson(await _send('GET', '/users/me'));
  Future<Profile> updateMe(Map<String, dynamic> fields) async => Profile.fromJson(await _send('PUT', '/users/me', body: fields));

  // ---------- 帳號設定 ----------
  Future<Profile> changeUsername(String username) async =>
      Profile.fromJson(await _send('PUT', '/users/me/username', body: {'username': username}));

  Future<void> changePassword(String current, String next) =>
      _send('PUT', '/users/me/password', body: {'current_password': current, 'new_password': next});

  Future<Profile> uploadAvatar(Uint8List jpeg) async {
    final req = http.MultipartRequest('PUT', Uri.parse('$apiBase/users/me/avatar'))
      ..headers.addAll({if (_token != null) 'Authorization': 'Bearer $_token'})
      ..files.add(http.MultipartFile.fromBytes('image', jpeg, filename: 'avatar.jpg', contentType: MediaType('image', 'jpeg')));
    try {
      final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 40)));
      _avatarCache = null;
      return Profile.fromJson(_decode(res));
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError(tr.msgUploadFailedCheckYour);
    }
  }

  Future<Profile> deleteAvatar() async {
    _avatarCache = null;
    return Profile.fromJson(await _send('DELETE', '/users/me/avatar'));
  }

  (int, Uint8List)? _avatarCache; // (版本, 圖片)，避免每次進設定頁都重新下載

  Uint8List? cachedAvatar(int? version) => _avatarCache != null && _avatarCache!.$1 == version ? _avatarCache!.$2 : null;

  /// 下載頭像；version 和快取相同就直接用快取。
  Future<Uint8List?> avatar(int? version) async {
    if (version == null) return null;
    final cached = _avatarCache;
    if (cached != null && cached.$1 == version) return cached.$2;
    final res = await http.get(Uri.parse('$apiBase/users/me/avatar'), headers: _headers).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return null;
    _avatarCache = (version, res.bodyBytes);
    return res.bodyBytes;
  }

  // ---------- 首頁與明細 ----------
  Future<Summary> today() async => Summary.fromJson(await _send('GET', '/summary/today'));

  Future<void> addFood(Map<String, dynamic> food) => _send('POST', '/foods', body: food);
  Future<void> updateFood(int id, String name, double kcal) => _send('PUT', '/foods/$id', body: {'name': name, 'kcal': kcal});
  Future<void> addBurn(String name, double kcal) => _send('POST', '/burns', body: {'name': name, 'kcal': kcal});
  Future<void> updateBurn(int id, String name, double kcal) => _send('PUT', '/burns/$id', body: {'name': name, 'kcal': kcal});

  Future<void> deleteEntry(Entry e) {
    final path = switch (e.kind) { 'food' => '/foods', 'burn' => '/burns', _ => '/activities' };
    return _send('DELETE', '$path/${e.id}');
  }

  Future<void> putSteps(int steps) => _send('PUT', '/steps/today', body: {'steps': steps});

  Future<History> history(String unit, DateTime on) async {
    final d = '${on.year}-${on.month.toString().padLeft(2, '0')}-${on.day.toString().padLeft(2, '0')}';
    return History.fromJson(await _send('GET', '/history', query: {'unit': unit, 'on': d}));
  }

  // 飲食建議：後端要呼叫 AI，給久一點的逾時（後端預算約 50 秒）
  Future<DietAdviceResult> dietAdvice() async =>
      DietAdviceResult.fromJson(await _send('GET', '/advice/diet', timeout: const Duration(seconds: 65)));

  Future<List<Formula>> formulas() async =>
      (await _send('GET', '/formulas') as List).map((e) => Formula.fromJson(e)).toList();

  // ---------- 拍照辨識 ----------
  Future<Recognition> recognize(Uint8List image, {Map<String, String> hints = const {}, bool refine = false}) async {
    final uri = Uri.parse('$apiBase/foods/recognize${refine ? '/refine' : ''}');
    final req = http.MultipartRequest('POST', uri)
      ..headers.addAll({if (_token != null) 'Authorization': 'Bearer $_token'})
      ..fields.addAll({for (final e in hints.entries) if (e.value.trim().isNotEmpty) e.key: e.value.trim()})
      ..files.add(http.MultipartFile.fromBytes('image', image, filename: 'food.jpg', contentType: MediaType('image', 'jpeg')));
    try {
      final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 60)));
      return Recognition.fromJson(_decode(res));
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError(tr.msgRecognitionTimedOutPlease);
    }
  }

  // ---------- 運動（跑步、騎車、游泳）----------
  /// 開始一次運動。[type] 為 run／cycle／swim；游泳開始時就帶入 [intensity]。
  Future<Activity> startActivity({String type = 'run', String? intensity}) async =>
      Activity.fromJson(await _send('POST', '/activities', body: {'type': type, if (intensity != null) 'intensity': intensity}));
  Future<Activity> addPoints(int id, List<Map<String, dynamic>> points) async =>
      Activity.fromJson(await _send('POST', '/activities/$id/points', body: {'points': points}));
  /// 跑步／騎車結束。[durationS] 是碼表時間（已扣暫停），後端用它當運動時間；GPS 點的時間差在站著不動時會少算。
  Future<Activity> finishRun(int id, List<Map<String, dynamic>> points, int stepsDuring, double durationS) async =>
      Activity.fromJson(await _send('POST', '/activities/$id/finish',
          body: {'points': points, 'steps_during': stepsDuring, 'duration_s': durationS}));
  /// 游泳結束。[durationS] 碼表時間、[distanceM] 選填總距離（null 代表不填）。
  Future<Activity> finishSwim(int id, double durationS, double? distanceM) async =>
      Activity.fromJson(await _send('POST', '/activities/$id/finish',
          body: {'duration_s': durationS, if (distanceM != null) 'distance_m': distanceM}));
  Future<List<Activity>> runs() async => (await _send('GET', '/activities') as List).map((e) => Activity.fromJson(e)).toList();
  Future<Activity> run(int id) async => Activity.fromJson(await _send('GET', '/activities/$id'));
}
