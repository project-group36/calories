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

  Future<void> logout() async {
    _token = null;
    await _storage.delete(key: 'token');
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Future<dynamic> _send(String method, String path, {Object? body, Map<String, String>? query}) async {
    final uri = Uri.parse('$apiBase$path').replace(queryParameters: query);
    final req = http.Request(method, uri)..headers.addAll(_headers);
    if (body != null) req.body = jsonEncode(body);
    try {
      final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 40)));
      return _decode(res);
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError('連不到伺服器，請確認網路（第一次連線可能要等伺服器啟動約 30 秒）');
    }
  }

  dynamic _decode(http.Response res) {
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
    return '發生錯誤，請稍後再試';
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
      throw ApiError('辨識逾時或網路中斷，請再試一次');
    }
  }

  // ---------- 跑步 ----------
  Future<Activity> startRun() async => Activity.fromJson(await _send('POST', '/activities'));
  Future<Activity> addPoints(int id, List<Map<String, dynamic>> points) async =>
      Activity.fromJson(await _send('POST', '/activities/$id/points', body: {'points': points}));
  Future<Activity> finishRun(int id, List<Map<String, dynamic>> points, int stepsDuring) async =>
      Activity.fromJson(await _send('POST', '/activities/$id/finish', body: {'points': points, 'steps_during': stepsDuring}));
  Future<List<Activity>> runs() async => (await _send('GET', '/activities') as List).map((e) => Activity.fromJson(e)).toList();
  Future<Activity> run(int id) async => Activity.fromJson(await _send('GET', '/activities/$id'));
}
