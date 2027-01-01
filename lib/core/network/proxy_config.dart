import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ProxyMode { direct, http, socks5 }

/// Настройки кастомного прокси (HTTP / SOCKS5) для Dio.
class ProxyConfig extends ChangeNotifier {
  ProxyConfig._();
  static final ProxyConfig instance = ProxyConfig._();

  static const _kMode = 'mm_proxy_mode';
  static const _kHost = 'mm_proxy_host';
  static const _kPort = 'mm_proxy_port';

  ProxyMode _mode = ProxyMode.direct;
  String _host = '';
  int _port = 0;

  ProxyMode get mode => _mode;
  String get host => _host;
  int get port => _port;
  bool get isEnabled => _mode != ProxyMode.direct && _host.isNotEmpty && _port > 0;

  String get addressString => (_host.isNotEmpty && _port > 0) ? '$_host:$_port' : '';

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final modeIdx = prefs.getInt(_kMode) ?? 0;
    _mode = ProxyMode.values[modeIdx.clamp(0, ProxyMode.values.length - 1)];
    _host = prefs.getString(_kHost) ?? '';
    _port = prefs.getInt(_kPort) ?? 0;
    notifyListeners();
  }

  Future<void> save({
    required ProxyMode mode,
    required String hostPort,
  }) async {
    _mode = mode;
    final clean = hostPort.trim();
    if (clean.contains(':')) {
      final parts = clean.split(':');
      _host = parts.first.trim();
      _port = int.tryParse(parts.last.trim()) ?? 0;
    } else {
      _host = clean;
      _port = 0;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kMode, _mode.index);
    await prefs.setString(_kHost, _host);
    await prefs.setInt(_kPort, _port);
    notifyListeners();
  }

  /// Прокидывает текущий прокси в Dio (только на нативных платформах, не Web).
  void applyToDio(Dio dio) {
    if (kIsWeb) return;
    if (!isEnabled) {
      dio.httpClientAdapter = IOHttpClientAdapter();
      return;
    }
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.findProxy = (_) {
          if (!isEnabled || _mode != ProxyMode.http || _port <= 0) {
            return 'DIRECT';
          }
          return 'PROXY $_host:$_port';
        };
        client.badCertificateCallback = (_, __, ___) => false;
        return client;
      },
    );
  }
}