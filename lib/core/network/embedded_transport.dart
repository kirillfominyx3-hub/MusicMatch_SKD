import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'proxy_config.dart';

/// Локальный транспорт (sing-box / xray-core через MethodChannel).
/// Поднимает SOCKS5 на 127.0.0.1:10808 только для трафика приложения.
class EmbeddedTransport extends ChangeNotifier {
  EmbeddedTransport._();
  static final EmbeddedTransport instance = EmbeddedTransport._();

  static const int localSocksPort = 10808;
  static const int localHttpPort = 10809;
  static const MethodChannel _channel = MethodChannel('musicmatch/embedded_transport');
  static const String _kLink = 'mm_embedded_vless_link';
  static const String _kRemoteUrl = 'mm_embedded_remote_url';
  static const String _kEnabled = 'mm_embedded_enabled';

  String _configLink = '';
  String _remoteConfigUrl = '';
  bool _enabled = false;
  bool _running = false;

  String get configLink => _configLink;
  String get remoteConfigUrl => _remoteConfigUrl;
  bool get enabled => _enabled;
  bool get isRunning => _running;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _configLink = prefs.getString(_kLink) ?? '';
    _remoteConfigUrl = prefs.getString(_kRemoteUrl) ?? '';
    _enabled = prefs.getBool(_kEnabled) ?? false;
    notifyListeners();
  }

  Future<void> setConfigLink(String link) async {
    _configLink = link.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLink, _configLink);
    notifyListeners();
  }

  Future<void> setRemoteConfigUrl(String url) async {
    _remoteConfigUrl = url.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRemoteUrl, _remoteConfigUrl);
    notifyListeners();
  }

  /// Подтягивает актуальную ссылку из внешнего JSON: { "link": "vless://..." }
  Future<bool> refreshRemoteLink() async {
    if (_remoteConfigUrl.isEmpty) return false;
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ));
      final resp = await dio.get(_remoteConfigUrl);
      final data = resp.data;
      String? newLink;
      if (data is Map && data['link'] is String) {
        newLink = (data['link'] as String).trim();
      } else if (data is String && data.trim().isNotEmpty) {
        newLink = data.trim();
      }
      if (newLink == null || newLink.isEmpty) return false;
      await setConfigLink(newLink);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Запуск локального ядра и переключение ProxyConfig на 127.0.0.1:10808.
  Future<bool> start() async {
    if (kIsWeb || _configLink.isEmpty) return false;
    try {
      await _channel.invokeMethod('start', {
        'link': _configLink,
        'socksPort': localSocksPort,
        'httpPort': localHttpPort,
      });
    } on MissingPluginException {
      // Нативное ядро ещё не подключено — работаем как каркас/переключатель порта.
    } catch (_) {
      return false;
    }
    _running = true;
    _enabled = true;
    await ProxyConfig.instance.save(
      mode: ProxyMode.http,
      hostPort: '127.0.0.1:$localHttpPort',
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, true);
    notifyListeners();
    return true;
  }

  Future<void> stop() async {
    if (!kIsWeb) {
      try {
        await _channel.invokeMethod('stop');
      } catch (_) {}
    }
    _running = false;
    _enabled = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, false);
    notifyListeners();
  }
}