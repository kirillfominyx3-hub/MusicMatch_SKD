import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Управление списком зеркал API и автоматическим переключением в Dio.
class NetworkTransport extends ChangeNotifier {
  NetworkTransport._();
  static final NetworkTransport instance = NetworkTransport._();

  static const String _prefCustomUrl = 'mm_custom_api_url';
  static const String _prefActiveUrl = 'mm_active_api_url';
  static const String _prefMirrorsList = 'mm_cached_mirrors_list';

  /// Внешний JSON со списком зеркал (например, GitHub Raw / Pages).
  /// Формат JSON: { "mirrors": ["https://api1.example.com", "https://api2.example.com"] }
  String remoteMirrorsConfigUrl = '';

  List<String> _defaultMirrors = const [];
  List<String> _remoteMirrors = const [];
  String _customUrl = '';
  String _activeUrl = '';
  bool _initialized = false;

  String get customUrl => _customUrl;
  String get activeUrl => _activeUrl;

  /// Итоговый приоритетный список зеркал без дублей.
  List<String> get mirrors {
    final result = <String>[];
    void addClean(String raw) {
      final cleaned = _normalizeUrl(raw);
      if (cleaned.isNotEmpty && !result.contains(cleaned)) {
        result.add(cleaned);
      }
    }

    if (_customUrl.isNotEmpty) addClean(_customUrl);
    for (final u in _remoteMirrors) {
      addClean(u);
    }
    for (final u in _defaultMirrors) {
      addClean(u);
    }
    return result;
  }

  /// Инициализация транспорта перед первым запросом.
  Future<void> init({
    required List<String> defaultMirrors,
    String? remoteConfigUrl,
  }) async {
    if (_initialized && defaultMirrors.isEmpty) return;
    _defaultMirrors = defaultMirrors.map(_normalizeUrl).where((e) => e.isNotEmpty).toList();
    if (remoteConfigUrl != null && remoteConfigUrl.trim().isNotEmpty) {
      remoteMirrorsConfigUrl = remoteConfigUrl.trim();
    }

    final prefs = await SharedPreferences.getInstance();
    _customUrl = _normalizeUrl(prefs.getString(_prefCustomUrl) ?? '');
    _remoteMirrors = (prefs.getStringList(_prefMirrorsList) ?? const [])
        .map(_normalizeUrl)
        .where((e) => e.isNotEmpty)
        .toList();

    final savedActive = _normalizeUrl(prefs.getString(_prefActiveUrl) ?? '');
    if (savedActive.isNotEmpty && mirrors.contains(savedActive)) {
      _activeUrl = savedActive;
    } else if (mirrors.isNotEmpty) {
      _activeUrl = mirrors.first;
    }

    _initialized = true;
    notifyListeners();
  }

  Future<void> setCustomUrl(String rawUrl) async {
    final cleaned = _normalizeUrl(rawUrl);
    _customUrl = cleaned;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefCustomUrl, cleaned);
    if (cleaned.isNotEmpty) {
      _activeUrl = cleaned;
      await prefs.setString(_prefActiveUrl, cleaned);
    } else if (mirrors.isNotEmpty) {
      _activeUrl = mirrors.first;
      await prefs.setString(_prefActiveUrl, _activeUrl);
    }
    notifyListeners();
  }

  Future<void> setActiveUrl(String rawUrl) async {
    final cleaned = _normalizeUrl(rawUrl);
    if (cleaned.isEmpty) return;
    _activeUrl = cleaned;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefActiveUrl, cleaned);
    notifyListeners();
  }

  /// Возвращает следующее зеркало после [currentUrl], если оно есть.
  String? nextMirrorAfter(String currentUrl) {
    final list = mirrors;
    if (list.length <= 1) return null;
    final norm = _normalizeUrl(currentUrl);
    final idx = list.indexOf(norm);
    if (idx == -1) return list.first;
    final nextIdx = idx + 1;
    if (nextIdx >= list.length) return null;
    return list[nextIdx];
  }

  /// Подтягивает актуальный список зеркал из внешнего JSON без пересборки APK.
  Future<bool> refreshRemoteMirrors() async {
    if (remoteMirrorsConfigUrl.isEmpty) return false;
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 4),
      ));
      final resp = await dio.get(remoteMirrorsConfigUrl);
      final data = resp.data;
      List<dynamic>? rawList;
      if (data is Map && data['mirrors'] is List) {
        rawList = data['mirrors'] as List;
      } else if (data is List) {
        rawList = data;
      }
      if (rawList == null || rawList.isEmpty) return false;

      final parsed = rawList
          .map((e) => _normalizeUrl(e.toString()))
          .where((e) => e.isNotEmpty)
          .toList();
      if (parsed.isEmpty) return false;

      _remoteMirrors = parsed;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefMirrorsList, _remoteMirrors);
      if (_activeUrl.isEmpty && mirrors.isNotEmpty) {
        _activeUrl = mirrors.first;
        await prefs.setString(_prefActiveUrl, _activeUrl);
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Проверяет доступность конкретного зеркала через GET /health.
  Future<Duration?> checkHealth(String url) async {
    final cleaned = _normalizeUrl(url);
    if (cleaned.isEmpty) return null;
    final sw = Stopwatch()..start();
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 4),
      ));
      final resp = await dio.get('$cleaned/health');
      sw.stop();
      if (resp.statusCode != null && resp.statusCode! >= 200 && resp.statusCode! < 400) {
        return sw.elapsed;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _normalizeUrl(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return '';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'https://$u';
    }
    return u;
  }
}

/// Интерцептор для Dio: при сетевой ошибке / таймауте переключает baseUrl на следующее зеркало.
class MirrorFallbackInterceptor extends Interceptor {
  MirrorFallbackInterceptor({
    required this.dio,
    NetworkTransport? transport,
  }) : _transport = transport ?? NetworkTransport.instance;

  final Dio dio;
  final NetworkTransport _transport;

  static const _retryKey = '__mm_mirror_retried__';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (_transport.activeUrl.isNotEmpty && !options.path.startsWith('http')) {
      options.baseUrl = _transport.activeUrl;
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final shouldFallback = err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.sendTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        err.type == DioExceptionType.connectionError;

    if (!shouldFallback || err.requestOptions.path.startsWith('http')) {
      handler.next(err);
      return;
    }

    final attempted = (err.requestOptions.extra[_retryKey] as Set<String>?) ?? <String>{};
    final currentBase = err.requestOptions.baseUrl;
    attempted.add(currentBase);

    String? nextBase = _transport.nextMirrorAfter(currentBase);
    while (nextBase != null && attempted.contains(nextBase)) {
      nextBase = _transport.nextMirrorAfter(nextBase);
    }

    if (nextBase == null) {
      handler.next(err);
      return;
    }

    await _transport.setActiveUrl(nextBase);
    dio.options.baseUrl = nextBase;

    final req = err.requestOptions;
    req.baseUrl = nextBase;
    req.extra[_retryKey] = attempted;

    try {
      final response = await dio.fetch(req);
      handler.resolve(response);
    } on DioException catch (retryErr) {
      handler.next(retryErr);
    }
  }
}