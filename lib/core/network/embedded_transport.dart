import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'proxy_config.dart';

class TransportServer {
  final String id;
  final String name;
  final String link;

  const TransportServer({
    required this.id,
    required this.name,
    required this.link,
  });

  factory TransportServer.fromJson(Map<String, dynamic> json) {
    return TransportServer(
      id: (json['id'] ?? '').toString().trim(),
      name: (json['name'] ?? json['id'] ?? '').toString().trim(),
      link: (json['link'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'link': link,
      };
}

enum TransportNetworkMode { wifi, whitelist }
/// Локальный транспорт (libv2ray / xray-core через MethodChannel).
/// Поднимает SOCKS5 на 127.0.0.1:10808 и HTTP на 127.0.0.1:10809 только для трафика приложения.
class EmbeddedTransport extends ChangeNotifier {
  EmbeddedTransport._();
  static final EmbeddedTransport instance = EmbeddedTransport._();

  static const int localSocksPort = 10808;
  static const int localHttpPort = 10809;
  static const MethodChannel _channel = MethodChannel('musicmatch/embedded_transport');

  /// Нативный транспорт (libv2ray/xray) есть только на Android.
  /// На Web/Windows/iOS/desktop MethodChannel отсутствует.
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const String _kLink = 'mm_embedded_vless_link';
  static const String _kRemoteUrl = 'mm_embedded_remote_url';
  static const String _kEnabled = 'mm_embedded_enabled';
  static const String _kConfigVersion = 'mm_embedded_cfg_version';
  static const String _kServersJson = 'mm_embedded_servers_json';
  static const String _kActiveServerId = 'mm_embedded_active_server_id';
  static const String _kNetworkMode = 'mm_embedded_network_mode';

  String _configLink = '';
  String _remoteConfigUrl = '';
  bool _enabled = false;
  bool _running = false;
  int _configVersion = 0;
  List<TransportServer> _servers = const [];
  String _activeServerId = '';
  TransportNetworkMode _networkMode = TransportNetworkMode.wifi;

  String get configLink => _configLink;
  String get remoteConfigUrl => _remoteConfigUrl;
  bool get enabled => _enabled;
  bool get isRunning => _running;
  int get configVersion => _configVersion;
  List<TransportServer> get servers => List.unmodifiable(_servers);
  String get activeServerId => _activeServerId;
  TransportNetworkMode get networkMode => _networkMode;

  bool isWhitelistServer(TransportServer s) {
    final lower = s.name.toLowerCase();
    return lower.contains('[wl]') ||
        lower.contains('белые') ||
        lower.contains('whitelist') ||
        lower.contains('lte');
  }

  List<TransportServer> get filteredServers {
    final list = _servers.where((s) {
      final isWl = isWhitelistServer(s);
      return _networkMode == TransportNetworkMode.whitelist ? isWl : !isWl;
    }).toList();
    return list.isNotEmpty ? list : _servers;
  }

  TransportServer? get activeServer {
    if (_servers.isEmpty) return null;
    for (final s in _servers) {
      if (s.id == _activeServerId) return s;
    }
    return _servers.first;
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _configLink = prefs.getString(_kLink) ?? '';
    _remoteConfigUrl = prefs.getString(_kRemoteUrl) ?? '';
    // Ядро после холодного старта не запущено — прокси не активен до start().
    _enabled = false;
    _running = false;
    _configVersion = prefs.getInt(_kConfigVersion) ?? 0;
    _activeServerId = prefs.getString(_kActiveServerId) ?? '';
    final rawMode = prefs.getString(_kNetworkMode);
    _networkMode = rawMode == 'whitelist' ? TransportNetworkMode.whitelist : TransportNetworkMode.wifi;

    final rawServers = prefs.getString(_kServersJson) ?? '';
    if (rawServers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawServers);
        if (decoded is List) {
          _servers = decoded
              .whereType<Map>()
              .map((m) => TransportServer.fromJson(Map<String, dynamic>.from(m)))
              .where((s) => s.link.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }

    if (_configLink.isEmpty && activeServer != null) {
      _configLink = activeServer!.link;
    }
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

  Future<void> setNetworkMode(TransportNetworkMode mode, {bool restartIfRunning = true}) async {
    if (_networkMode == mode) return;
    _networkMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kNetworkMode,
      mode == TransportNetworkMode.whitelist ? 'whitelist' : 'wifi',
    );
    final next = _pickServerForMode(_servers);
    if (next != null) {
      _activeServerId = next.id;
      _configLink = next.link;
      await prefs.setString(_kActiveServerId, _activeServerId);
      await prefs.setString(_kLink, _configLink);
    }
    notifyListeners();
    if (!restartIfRunning) return;
    if (mode == TransportNetworkMode.whitelist) {
      if (_configLink.isNotEmpty) {
        if (_running) await stop();
        await start();
      }
    } else if (_running) {
      // Wi-Fi = обычный прямой режим без локального прокси.
      await stop();
    }
  }

  Future<void> selectServer(String serverId, {bool restartIfRunning = true}) async {
    final match = _servers.where((s) => s.id == serverId).toList();
    if (match.isEmpty) return;
    _activeServerId = match.first.id;
    _configLink = match.first.link;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActiveServerId, _activeServerId);
    await prefs.setString(_kLink, _configLink);
    notifyListeners();

    if (!restartIfRunning) return;
    if (_networkMode == TransportNetworkMode.whitelist && _configLink.isNotEmpty) {
      if (_running) await stop();
      await start();
    } else if (_running) {
      await stop();
    }
  }

  TransportServer? _pickServerForMode(List<TransportServer> list) {
    if (list.isEmpty) return null;
    final wantWhitelist = _networkMode == TransportNetworkMode.whitelist;
    for (final s in list) {
      if (isWhitelistServer(s) == wantWhitelist) return s;
    }
    return list.first;
  }

  /// Подтягивает единый конфиг серверов с бэкенда: GET /transport/config
  Future<bool> syncFromBackend(String apiBaseUrl, {bool autoApply = true}) async {
    final base = apiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return false;
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
      ));
      final resp = await dio.get('$base/transport/config');
      final data = resp.data;
      if (data is! Map) return false;

      final int version = data['version'] is num ? (data['version'] as num).toInt() : 0;
      final bool serverEnabled = data['enabled'] == true;
      final rawList = data['servers'];
      final List<TransportServer> parsed = [];
      if (rawList is List) {
        for (final item in rawList) {
          if (item is Map) {
            final srv = TransportServer.fromJson(Map<String, dynamic>.from(item));
            if (srv.link.isNotEmpty) parsed.add(srv);
          }
        }
      }

      // Пустой ответ не должен затирать уже сохранённый список серверов.
      if (parsed.isEmpty) return false;

      final newServersJson = jsonEncode(parsed.map((e) => e.toJson()).toList());
      final currentServersJson = jsonEncode(_servers.map((e) => e.toJson()).toList());
      if (version == _configVersion && newServersJson == currentServersJson) {
        return true;
      }

      _configVersion = version;
      _servers = parsed;

      // Сохраняем текущий выбранный сервер, если он ещё есть в списке,
      // иначе выбираем сервер, подходящий под текущий режим сети.
      final currentId = _activeServerId;
      TransportServer? next;
      for (final s in parsed) {
        if (s.id == currentId && currentId.isNotEmpty) {
          next = s;
          break;
        }
      }
      next ??= _pickServerForMode(parsed);
      _activeServerId = next?.id ?? '';
      _configLink = next?.link ?? '';

      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kConfigVersion, _configVersion);
      await prefs.setString(_kServersJson, newServersJson);
      await prefs.setString(_kActiveServerId, _activeServerId);
      await prefs.setString(_kLink, _configLink);
      notifyListeners();

      if (autoApply) {
        if (serverEnabled &&
            _networkMode == TransportNetworkMode.whitelist &&
            _configLink.isNotEmpty) {
          if (_running) await stop();
          await start();
        } else if (_running) {
          await stop();
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Совместимость со старым способом: { "link": "vless://..." }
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

  /// Запуск локального ядра и переключение ProxyConfig на 127.0.0.1:10809.
  /// Успехом считается только реальный ответ нативного канала на Android.
  Future<bool> start() async {
    if (!isSupported || _configLink.isEmpty) {
      _enabled = false;
      return false;
    }
    try {
      await _channel.invokeMethod('start', {
        'link': _configLink,
        'socksPort': localSocksPort,
        'httpPort': localHttpPort,
      });
    } on MissingPluginException {
      // Платформа без нативного транспорта — не включаем прокси.
      _running = false;
      _enabled = false;
      notifyListeners();
      return false;
    } catch (_) {
      _running = false;
      _enabled = false;
      notifyListeners();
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
    if (isSupported) {
      try {
        await _channel.invokeMethod('stop');
      } catch (_) {}
    }
    _running = false;
    _enabled = false;
    // Сбрасываем прокси, иначе Dio-клиенты остаются с PROXY 127.0.0.1:10809.
    await ProxyConfig.instance.save(
      mode: ProxyMode.direct,
      hostPort: '',
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, false);
    notifyListeners();
  }
}