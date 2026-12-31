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
    _enabled = prefs.getBool(_kEnabled) ?? false;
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
              .whereType()
              .map((m) => TransportServer.fromJson(Map<String, dynamic>.from(m)))
              .where((s) => s.link.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }

    if (_configLink.isEmpty && activeServer != null) {
      _configLink = activeServer!.link;
    }
    if (_servers.isEmpty) {
      const fallback = TransportServer(
        id: 'srv-4',
        name: '🇳🇱 Нидерланды · Белые списки · LTE',
        link: 'vless://2ed29fdd-42e6-4b15-ad26-deae5aa15c3c@cdn.nodes.surf:443?encryption=none&security=tls&sni=cdn.nodes.surf&fp=chrome&type=xhttp&host=cdn.nodes.surf&mode=packet-up&path=%2Fd-0ca6b644ae4ad7030b68385f%2F&extra=%7B%22scMaxBufferedPosts%22%3A30%2C%22scMaxEachPostBytes%22%3A16384%2C%22scMinPostsIntervalMs%22%3A%225-10%22%2C%22serverMaxHeaderBytes%22%3A32768%2C%22uplinkDataKey%22%3A%22X-Data%22%2C%22uplinkDataPlacement%22%3A%22header%22%2C%22uplinkHTTPMethod%22%3A%22GET%22%2C%22xPaddingBytes%22%3A%22100-1000%22%7D#Netherlands-LTE',
      );
      _servers = [fallback];
      _activeServerId = fallback.id;
      _configLink = fallback.link;
      _networkMode = TransportNetworkMode.whitelist;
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
    final next = activeServer;
    if (next != null) {
      _activeServerId = next.id;
      _configLink = next.link;
      await prefs.setString(_kActiveServerId, _activeServerId);
      await prefs.setString(_kLink, _configLink);
    }
    notifyListeners();
    if (restartIfRunning && _running && _configLink.isNotEmpty) {
      await stop();
      await start();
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

    if (restartIfRunning && _running) {
      await stop();
      await start();
    }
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

      if (version == _configVersion && parsed.length == _servers.length) {
        return true;
      }

      _configVersion = version;
      _servers = parsed;

      // Сохраняем текущий выбранный сервер, если он ещё есть в списке
      final current = activeServer;
      if (current != null) {
        _activeServerId = current.id;
        _configLink = current.link;
      } else {
        _activeServerId = '';
        _configLink = '';
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kConfigVersion, _configVersion);
      await prefs.setString(
        _kServersJson,
        jsonEncode(_servers.map((e) => e.toJson()).toList()),
      );
      await prefs.setString(_kActiveServerId, _activeServerId);
      await prefs.setString(_kLink, _configLink);
      notifyListeners();

      if (autoApply) {
        if (serverEnabled && _configLink.isNotEmpty) {
          await start();
        } else if (!serverEnabled && _running) {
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
  Future<bool> start() async {
    if (kIsWeb || _configLink.isEmpty) {
      print('[EMBEDDED] skip start: kIsWeb=$kIsWeb linkEmpty=${_configLink.isEmpty}');
      return false;
    }
    print('[EMBEDDED] starting core: $_activeServerId mode=$_networkMode');
    try {
      await _channel.invokeMethod('start', {
        'link': _configLink,
        'socksPort': localSocksPort,
        'httpPort': localHttpPort,
      });
      print('[EMBEDDED] core started OK on 127.0.0.1:$localHttpPort');
    } on MissingPluginException catch (e) {
      print('[EMBEDDED] MissingPluginException: $e');
    } catch (e) {
      print('[EMBEDDED] START ERROR: $e');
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