import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'proxy_config.dart';

/// Каркас встроенного локального транспорта (sing-box / xray-core через gomobile).
/// Поднимает локальный SOCKS5 на 127.0.0.1:10808 только для трафика приложения.
class EmbeddedTransport extends ChangeNotifier {
  EmbeddedTransport._();
  static final EmbeddedTransport instance = EmbeddedTransport._();

  static const int localSocksPort = 10808;
  static const String _kLink = 'mm_embedded_vless_link';
  static const String _kEnabled = 'mm_embedded_enabled';

  String _configLink = '';
  bool _enabled = false;
  bool _running = false;

  String get configLink => _configLink;
  bool get enabled => _enabled;
  bool get isRunning => _running;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _configLink = prefs.getString(_kLink) ?? '';
    _enabled = prefs.getBool(_kEnabled) ?? false;
    notifyListeners();
  }

  Future<void> setConfigLink(String link) async {
    _configLink = link.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLink, _configLink);
    notifyListeners();
  }

  /// Запуск локального ядра и переключение ProxyConfig на 127.0.0.1:10808.
  Future<bool> start() async {
    if (kIsWeb || _configLink.isEmpty) return false;
    // TODO: вызов MethodChannel / FFI для старта sing-box или xray-core с _configLink.
    _running = true;
    _enabled = true;
    await ProxyConfig.instance.save(
      mode: ProxyMode.socks5,
      hostPort: '127.0.0.1:$localSocksPort',
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, true);
    notifyListeners();
    return true;
  }

  Future<void> stop() async {
    // TODO: остановка локального ядра.
    _running = false;
    _enabled = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, false);
    notifyListeners();
  }
}