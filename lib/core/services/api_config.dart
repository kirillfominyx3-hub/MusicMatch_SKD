// ============================================================
// КОНФИГУРАЦИЯ API И БЭКЕНДА (ДЛЯ CLOUDFLARE И ЛОКАЛЬНОГО РЕЖИМА)
// ============================================================

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../network/network_transport.dart';

final apiConfigProvider = Provider<ApiConfig>((ref) => ApiConfig());

final apiBaseUrlProvider = StateNotifierProvider<ApiUrlNotifier, String>((ref) {
  return ApiUrlNotifier();
});

class ApiUrlNotifier extends StateNotifier<String> {
  ApiUrlNotifier() : super(ApiConfig.resolveBaseUrl()) {
    _discoverDynamicTunnelUrl();
  }

  Future<void> _discoverDynamicTunnelUrl() async {
    if (!kIsWeb) return;
    // Если URL уже явно переопределен через ?server=, не перезаписываем его
    final paramServer = Uri.base.queryParameters['server'];
    if (paramServer != null && paramServer.trim().isNotEmpty) return;

    final host = Uri.base.host;
    if (host.isEmpty || host == 'localhost' || host == '127.0.0.1') return;

    try {
      final resp = await Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
        ),
      ).get(
        '${Uri.base.origin}/server_config.json?t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final data = resp.data;
      Map<String, dynamic>? parsed;
      if (data is Map) {
        parsed = Map<String, dynamic>.from(data);
      } else if (data is String && data.isNotEmpty) {
        final decoded = json.decode(data);
        if (decoded is Map) {
          parsed = Map<String, dynamic>.from(decoded);
        }
      }
      if (parsed != null && parsed['api_url'] is String) {
        final remoteUrl = ApiConfig.cleanUrl(parsed['api_url'] as String);
        if (remoteUrl.isNotEmpty && remoteUrl != state) {
          state = remoteUrl;
        }
      }
    } catch (_) {
      // Если server_config.json недоступен, остаемся на текущем URL
    }
  }

  Future<void> setUrl(String newUrl) async {
    final clean = ApiConfig.cleanUrl(newUrl);
    if (clean.isNotEmpty) {
      state = clean;
      if (Hive.isBoxOpen('user_prefs')) {
        await Hive.box('user_prefs').put('api_base_url', clean);
      }
      await NetworkTransport.instance.setCustomUrl(clean);
    }
  }

  Future<void> resetToDefault() async {
    final box = Hive.isBoxOpen('user_prefs')
        ? Hive.box('user_prefs')
        : await Hive.openBox('user_prefs');
    await box.delete('api_base_url');
    final isRemote = !kIsWeb ||
        (Uri.base.host.isNotEmpty &&
            Uri.base.host != 'localhost' &&
            Uri.base.host != '127.0.0.1');
    state = isRemote ? ApiConfig.defaultRemoteUrl : ApiConfig.defaultUrl;
  }
}

class ApiConfig {
  static const String defaultUrl = 'http://127.0.0.1:8000';
  static const String defaultRemoteUrl = 'https://musicmatch.bond/api';
  static const String fallbackRemoteUrl = 'https://musicmatch-api-production-eda6995b.up.railway.app';
  static const String _envUrl = String.fromEnvironment('API_URL', defaultValue: '');
  static String? _discoveredRemoteUrl;

  /// Загружает актуальный адрес бэкенда из /server_config.json до запуска UI
  /// На Android/iOS проверяет доступность defaultRemoteUrl и при недоступности
  /// автоматически переключается на fallbackRemoteUrl.
  static Future<void> initRemoteConfig() async {
    await NetworkTransport.instance.init(
      defaultMirrors: [defaultRemoteUrl, fallbackRemoteUrl],
    );
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 2),
        receiveTimeout: const Duration(seconds: 2),
      ),
    );

    if (!kIsWeb) {
      if (_envUrl.isNotEmpty) return;
      try {
        final healthResp = await dio.get('$defaultRemoteUrl/health');
        if (healthResp.statusCode == 200) {
          _discoveredRemoteUrl = defaultRemoteUrl;
          return;
        }
      } catch (_) {}
      _discoveredRemoteUrl = fallbackRemoteUrl;
      return;
    }

    final paramServer = Uri.base.queryParameters['server'];
    if (paramServer != null && paramServer.trim().isNotEmpty) return;

    final host = Uri.base.host;
    if (host.isEmpty || host == 'localhost' || host == '127.0.0.1') return;

    String candidate = defaultRemoteUrl;
    try {
      final resp = await dio.get(
        '${Uri.base.origin}/server_config.json?t=${DateTime.now().millisecondsSinceEpoch}',
      );
      final data = resp.data;
      Map<String, dynamic>? parsed;
      if (data is Map) {
        parsed = Map<String, dynamic>.from(data);
      } else if (data is String && data.isNotEmpty) {
        final decoded = json.decode(data);
        if (decoded is Map) {
          parsed = Map<String, dynamic>.from(decoded);
        }
      }
      if (parsed != null && parsed['api_url'] is String) {
        final url = cleanUrl(parsed['api_url'] as String);
        if (url.isNotEmpty) {
          candidate = url;
        }
      }
    } catch (_) {
      // Остаемся на candidate
    }

    // Если кастомный домен API ещё не обновился в DNS у конкретного провайдера/пользователя,
    // автоматически переключаемся на запасной Railway-адрес.
    if (candidate != fallbackRemoteUrl) {
      try {
        final healthResp = await dio.get('$candidate/health');
        if (healthResp.statusCode == 200) {
          _discoveredRemoteUrl = candidate;
          return;
        }
      } catch (_) {}
      _discoveredRemoteUrl = fallbackRemoteUrl;
      return;
    }

    _discoveredRemoteUrl = candidate;
  }

  static String cleanUrl(String url) {
    var trimmed = url.trim();
    if (trimmed.toLowerCase().startsWith('file:')) {
      return '';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isNotEmpty && !trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'https://$trimmed';
    }
    return trimmed;
  }

  static String resolveBaseUrl() {
    // 0. Опциональный query-параметр ?server= (приоритет для текущей сессии)
    if (kIsWeb) {
      final paramServer = Uri.base.queryParameters['server'];
      if (paramServer != null && paramServer.trim().isNotEmpty) {
        return cleanUrl(paramServer);
      }
    }

    // 1. Проверяем аргумент сборки --dart-define=API_URL=...
    if (_envUrl.isNotEmpty) {
      return cleanUrl(_envUrl);
    }

    // 2. Актуальный адрес из /server_config.json (загружается в main() до runApp)
    if (_discoveredRemoteUrl != null && _discoveredRemoteUrl!.isNotEmpty) {
      return _discoveredRemoteUrl!;
    }

    // 3. Ручная настройка из диалога настроек сервера
    if (Hive.isBoxOpen('user_prefs')) {
      final saved = Hive.box('user_prefs').get('api_base_url');
      if (saved is String && saved.trim().isNotEmpty) {
        final cleaned = cleanUrl(saved);
        final isLoopback = cleaned.contains('127.0.0.1') || cleaned.contains('localhost');
        // На телефоне 127.0.0.1 указывает на сам телефон — игнорируем старый кэш
        if (kIsWeb || !isLoopback) {
          return cleaned;
        }
      }
    }

    // 4. На удаленном веб-домене или на мобильном устройстве подключаем Railway URL по умолчанию
    if (!kIsWeb) {
      return defaultRemoteUrl;
    }
    final host = Uri.base.host;
    if (host.isNotEmpty && host != 'localhost' && host != '127.0.0.1') {
      return defaultRemoteUrl;
    }

    return defaultUrl;
  }

  static String toWebSocketUrl(String httpUrl, String path) {
    final clean = cleanUrl(httpUrl);
    String wsBase;
    if (clean.startsWith('https://')) {
      wsBase = 'wss://${clean.substring(8)}';
    } else if (clean.startsWith('http://')) {
      wsBase = 'ws://${clean.substring(7)}';
    } else {
      wsBase = 'wss://$clean';
    }
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return '$wsBase$cleanPath';
  }

  /// Проксирует обложки SoundCloud (sndcdn.com) через наш бэкенд,
  /// чтобы они открывались без блокировок и CORS-ошибок в Flutter Web.
  static String proxyArtworkUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed;
    final host = uri.host.toLowerCase();
    if (host.endsWith('.sndcdn.com') || host == 'sndcdn.com') {
      final base = resolveBaseUrl();
      return '$base/music/artwork?url=${Uri.encodeComponent(trimmed)}';
    }
    return trimmed;
  }
}
