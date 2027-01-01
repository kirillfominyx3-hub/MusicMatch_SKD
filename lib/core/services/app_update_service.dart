// ============================================================
// СЕРВИС ЦЕНТРА ОБНОВЛЕНИЙ (Android APK / GitHub Releases)
// Проверяет GET /app/version на Go-бэкенде и сравнивает SemVer.
// ============================================================

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_config.dart';
import 'app_update_cache_stub.dart' if (dart.library.io) 'app_update_cache_io.dart';
import '../network/proxy_bypass.dart';

/// Текущая версия сборки (обновляйте вместе с pubspec.yaml при выпуске релиза).
const String kAppVersion = '1.3.2';

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final baseUrl = ref.watch(apiBaseUrlProvider);
  return AppUpdateService(baseUrl: baseUrl);
});

class AppUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String minVersion;
  final String changelog;
  final String downloadUrl;
  final String releasePageUrl;
  final String publishedAt;
  final String source;

  /// Ожидаемый размер APK в байтах (0 — неизвестен).
  final int apkSize;

  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.minVersion,
    required this.changelog,
    required this.downloadUrl,
    required this.releasePageUrl,
    required this.publishedAt,
    required this.source,
    this.apkSize = 0,
  });

  bool get hasUpdate => isNewerVersion(latestVersion, currentVersion);

  bool get isMandatory =>
      minVersion.isNotEmpty && isNewerVersion(minVersion, currentVersion);
}

/// Сравнивает две SemVer-строки (например "1.2.0" и "1.1.9").
/// Возвращает > 0, если [a] новее [b].
int compareSemver(String a, String b) {
  List<int> parse(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[+-]'))
        .first;
    final parts = cleaned.split('.');
    return List.generate(3, (i) {
      if (i >= parts.length) return 0;
      return int.tryParse(parts[i].trim()) ?? 0;
    });
  }

  final pa = parse(a);
  final pb = parse(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  return 0;
}

bool isNewerVersion(String candidate, String current) =>
    compareSemver(candidate, current) > 0;

class AppUpdateService {
  final String baseUrl;
  late final Dio _dio;

  AppUpdateService({required this.baseUrl}) {
    _dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
  }

  /// Постоянная точка скачивания последнего APK.
  String get permanentDownloadUrl => '$baseUrl/app/download/latest';

  Future<AppUpdateInfo> checkForUpdate({
    String currentVersion = kAppVersion,
  }) async {
    final response = await _dio.get('/app/version');
    Map<String, dynamic> data;
    if (response.data is Map) {
      data = Map<String, dynamic>.from(response.data as Map);
    } else if (response.data is String && (response.data as String).isNotEmpty) {
      data = Map<String, dynamic>.from(json.decode(response.data as String));
    } else {
      data = {};
    }

    final latest = (data['latest_version'] as String?)?.trim() ?? currentVersion;
    final minVer = (data['min_version'] as String?)?.trim() ?? '';
    final changelog = (data['changelog'] as String?)?.trim() ?? '';
    final dlUrl = (data['download_url'] as String?)?.trim() ?? '';
    final pageUrl = (data['release_page_url'] as String?)?.trim() ?? '';
    final publishedAt = (data['published_at'] as String?)?.trim() ?? '';
    final source = (data['source'] as String?)?.trim() ?? 'default';
    final rawSize = data['apk_size'];
    final apkSize = rawSize is int
        ? rawSize
        : (rawSize is num ? rawSize.toInt() : 0);

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: latest.isEmpty ? currentVersion : latest,
      minVersion: minVer,
      changelog: changelog,
      downloadUrl: dlUrl.isNotEmpty ? dlUrl : permanentDownloadUrl,
      releasePageUrl: pageUrl.isNotEmpty ? pageUrl : permanentDownloadUrl,
      publishedAt: publishedAt,
      source: source,
      apkSize: apkSize > 0 ? apkSize : 0,
    );
  }

  static const _installerChannel = MethodChannel('musicmatch/downloads');

  Future<bool> openDownload(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Возвращает путь к уже скачанному APK для [version], если файл цел
  /// (размер совпадает с ожидаемым и ZIP-структура корректна).
  /// Битый файл удаляется.
  Future<String?> getCachedApkPath(String version, {int expectedSize = 0}) async {
    if (kIsWeb) return null;
    final dir = await getTemporaryDirectory();
    final destPath = '${dir.path}/${apkCacheFileName(version, expectedSize)}';
    final expected = expectedSize > 0 ? expectedSize : null;
    final cached = await findCachedApkFile(destPath, expectedSize: expected);
    if (cached == null) {
      await deleteApkFile(destPath);
    }
    return cached;
  }

  /// Скачивает APK прямо в кэш приложения с прогрессом (без браузера!).
  /// Загрузка идёт в `<path>.part`, проверяется размер и целостность ZIP,
  /// после чего файл атомарно переименовывается. Обход локального туннеля —
  /// крупный APK не должен идти через 127.0.0.1 (частые обрывы на мобильной сети).
  Future<String> downloadApkToCache({
    required String url,
    required String version,
    int expectedSize = 0,
    CancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final fileName = apkCacheFileName(version, expectedSize);
    final destPath = '${dir.path}/$fileName';
    final expected = expectedSize > 0 ? expectedSize : null;
    final cached = await findCachedApkFile(destPath, expectedSize: expected);
    if (cached != null) return cached;

    final downloadDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 5),
        followRedirects: true,
        maxRedirects: 8,
      ),
    );
    final path = await ProxyBypass.run(
      () => downloadApkFile(
        dio: downloadDio,
        url: url,
        destPath: destPath,
        expectedSize: expectedSize,
        cancelToken: cancelToken,
        onProgress: onProgress,
      ),
    );
    await pruneOldUpdateCaches(dir.path, fileName);
    return path;
  }

  /// Запускает нативный системный установщик Android для скачанного APK.
  /// Возвращает `'launched'` или `'needs_permission'`.
  Future<String> triggerNativeInstall(
    String apkPath, {
    String? expectedVersion,
  }) async {
    final res = await _installerChannel.invokeMethod<String>(
      'installApk',
      {
        'path': apkPath,
        if (expectedVersion != null) 'expectedVersion': expectedVersion,
      },
    );
    return res ?? 'launched';
  }
}

/// Показывает диалог обновления приложения (используется из Центра обновлений и при старте на телефоне).
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateService service,
  AppUpdateInfo info,
) async {
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: !info.isMandatory,
    builder: (ctx) => _AppUpdateDialog(service: service, info: info),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  final AppUpdateService service;
  final AppUpdateInfo info;

  const _AppUpdateDialog({
    required this.service,
    required this.info,
  });

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _downloading = false;
  double _progress = 0;
  int _totalBytes = 0;
  String? _downloadedApkPath;
  String? _statusMessage;
  String? _errorMessage;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _checkExistingApk();
  }

  Future<void> _checkExistingApk() async {
    if (kIsWeb) return;
    final existing = await widget.service.getCachedApkPath(
      widget.info.latestVersion,
      expectedSize: widget.info.apkSize,
    );
    if (existing != null && mounted && !_downloading) {
      setState(() {
        _downloadedApkPath = existing;
        _progress = 1.0;
        _statusMessage = 'Обновление уже скачано — готово к установке.';
      });
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  Future<void> _startInAppUpdate() async {
    if (kIsWeb) {
      await widget.service.openDownload(widget.info.downloadUrl);
      if (mounted && !widget.info.isMandatory) Navigator.of(context).pop();
      return;
    }

    // Если файл уже скачан (например, после выдачи разрешения), сразу открываем установщик
    if (_downloadedApkPath != null) {
      await _installDownloaded(_downloadedApkPath!);
      return;
    }

    final token = CancelToken();
    setState(() {
      _cancelToken = token;
      _downloading = true;
      _progress = 0;
      _totalBytes = 0;
      _errorMessage = null;
      _statusMessage = 'Подключаемся к серверу обновлений...';
    });

    try {
      final path = await widget.service.downloadApkToCache(
        url: widget.info.downloadUrl,
        version: widget.info.latestVersion,
        expectedSize: widget.info.apkSize,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _totalBytes = total;
            _progress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0;
            _statusMessage = total > 0
                ? 'Скачивание ${(_progress * 100).round()}% · ${_formatMb(received)} / ${_formatMb(total)} МБ'
                : 'Скачивание · ${_formatMb(received)} МБ';
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloadedApkPath = path;
        _progress = 1.0;
        _statusMessage = 'Загрузка завершена, открываем установщик...';
      });
      await _installDownloaded(path);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || !mounted) return;
      setState(() {
        _downloading = false;
        _downloadedApkPath = null;
        _progress = 0;
        _errorMessage =
            'Не удалось скачать обновление. Проверьте интернет и попробуйте снова.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloadedApkPath = null;
        _progress = 0;
        _errorMessage = 'Ошибка обновления: $e';
      });
    }
  }

  Future<void> _installDownloaded(String path) async {
    try {
      final status = await widget.service.triggerNativeInstall(
        path,
        expectedVersion: widget.info.latestVersion,
      );
      if (!mounted) return;
      if (status == 'needs_permission') {
        setState(() {
          _statusMessage =
              'Разрешите установку для MusicMatch в настройках Android и нажмите «Установить».';
        });
      } else if (!widget.info.isMandatory) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      // Нативная проверка отбраковала APK (повреждён/не та версия):
      // удаляем кэш, чтобы следующее нажатие скачало файл заново.
      await deleteApkFile(path);
      if (!mounted) return;
      setState(() {
        _downloadedApkPath = null;
        _progress = 0;
        _statusMessage = null;
        _errorMessage = 'Не удалось открыть установщик: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    return AlertDialog(
      backgroundColor: const Color(0xFF141624),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF7C4DFF), Color(0xFF00E5FF)],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.system_update_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Обновление v${info.latestVersion}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'У вас установлена v${info.currentVersion}',
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 11.5,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (info.changelog.isNotEmpty) ...[
            const Text(
              'Что нового:',
              style: TextStyle(
                color: Color(0xFF00E5FF),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 190),
              child: SingleChildScrollView(
                child: Text(
                  info.changelog,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ] else
            const Text(
              'Доступна новая сборка MusicMatch с улучшениями и исправлениями.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          if (_downloading || _statusMessage != null) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: _downloading && _totalBytes <= 0 ? null : _progress,
                minHeight: 6,
                backgroundColor: Colors.white.withValues(alpha: 0.10),
                valueColor:
                    const AlwaysStoppedAnimation<Color>(Color(0xFF00E5FF)),
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _statusMessage!,
                style: const TextStyle(
                  color: Color(0xFF8EF4FF),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
          if (_errorMessage != null) ...[
            const SizedBox(height: 12),
            Text(
              _errorMessage!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        if (_downloading)
          TextButton(
            onPressed: () {
              _cancelToken?.cancel();
              setState(() {
                _downloading = false;
                _progress = 0;
                _totalBytes = 0;
                _statusMessage = null;
              });
            },
            child: const Text('Отмена', style: TextStyle(color: Colors.white60)),
          )
        else if (!info.isMandatory)
          TextButton(
            onPressed: () {
              if (Hive.isBoxOpen('user_prefs')) {
                Hive.box('user_prefs')
                    .put('dismissed_update_version', info.latestVersion);
              }
              Navigator.of(context).pop();
            },
            child: const Text(
              'Позже',
              style: TextStyle(color: Colors.white54),
            ),
          ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: _downloadedApkPath != null
                ? const Color(0xFF1ED760)
                : const Color(0xFF7C4DFF),
            foregroundColor: _downloadedApkPath != null
                ? const Color(0xFF06130B)
                : Colors.white,
          ),
          icon: Icon(
            _downloadedApkPath != null
                ? Icons.install_mobile_rounded
                : Icons.download_rounded,
            size: 18,
          ),
          label: Text(
            kIsWeb
                ? 'Скачать APK'
                : _downloadedApkPath != null
                    ? 'Установить'
                    : _downloading
                        ? '${(_progress * 100).round()}%'
                        : 'Обновить сейчас',
          ),
          onPressed: _downloading ? null : _startInAppUpdate,
        ),
      ],
    );
  }
}

bool _startupUpdateCheckStarted = false;

/// Автоматическая фоновая проверка обновлений при запуске на телефоне (1 раз за сессию).
/// На Web не запускается (там свежая версия всегда приходит с Cloudflare Workers).
Future<void> checkAndPromptStartupUpdate(
  BuildContext context,
  WidgetRef ref,
) async {
  if (kIsWeb || _startupUpdateCheckStarted) return;
  _startupUpdateCheckStarted = true;

  try {
    final service = ref.read(appUpdateServiceProvider);
    final info = await service.checkForUpdate();
    if (!info.hasUpdate) return;

    if (!info.isMandatory && Hive.isBoxOpen('user_prefs')) {
      final dismissed =
          Hive.box('user_prefs').get('dismissed_update_version') as String?;
      if (dismissed == info.latestVersion) return;
    }

    if (!context.mounted) return;
    await showAppUpdateDialog(context, service, info);
  } catch (_) {
    // Тихо игнорируем сетевые ошибки при фоновой проверке
  }
}
