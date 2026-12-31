import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'proxy_config.dart';

/// Локальный офлайн-кэш и префетч аудио (только нативные платформы, не Web).
class OfflineAudioCache {
  OfflineAudioCache._();
  static final OfflineAudioCache instance = OfflineAudioCache._();

  /// Лимит кэша по умолчанию: 500 МБ.
  int maxCacheBytes = 500 * 1024 * 1024;
  final Set<String> _inFlight = {};
  Directory? _dir;

  Future<Directory?> _getDir() async {
    if (kIsWeb) return null;
    if (_dir != null) return _dir;
    final base = await getApplicationCacheDirectory();
    final d = Directory('${base.path}/mm_audio_cache');
    if (!await d.exists()) {
      await d.create(recursive: true);
    }
    _dir = d;
    return d;
  }

  File? _fileFor(Directory dir, String trackId) {
    final safe = trackId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File('${dir.path}/$safe.m4a');
  }

  /// Возвращает локальный путь к треку, если он уже скачан.
  Future<String?> getCachedPath(String trackId) async {
    final dir = await _getDir();
    if (dir == null) return null;
    final f = _fileFor(dir, trackId);
    if (f != null && await f.exists() && (await f.length()) > 1024) {
      return f.path;
    }
    return null;
  }

  /// Фоновый префетч следующего трека в очереди.
  Future<void> prefetch(String trackId, String streamUrl) async {
    if (kIsWeb || trackId.isEmpty || streamUrl.isEmpty) return;
    if (_inFlight.contains(trackId)) return;
    if (await getCachedPath(trackId) != null) return;

    final dir = await _getDir();
    if (dir == null) return;
    final target = _fileFor(dir, trackId);
    if (target == null) return;

    _inFlight.add(trackId);
    try {
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 30),
      ));
      ProxyConfig.instance.applyToDio(dio);

      final tmp = File('${target.path}.part');
      await dio.download(streamUrl, tmp.path);
      if (await tmp.exists() && (await tmp.length()) > 1024) {
        await tmp.rename(target.path);
      }
      await _enforceLimit(dir);
    } catch (_) {
      final tmp = File('${target.path}.part');
      if (await tmp.exists()) {
        await tmp.delete();
      }
    } finally {
      _inFlight.remove(trackId);
    }
  }

  /// Удаляет самые старые файлы, если размер кэша превышает maxCacheBytes.
  Future<void> _enforceLimit(Directory dir) async {
    final files = <File>[];
    var total = 0;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.m4a')) {
        files.add(entity);
        total += await entity.length();
      }
    }
    if (total <= maxCacheBytes) return;

    files.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
    for (final f in files) {
      if (total <= maxCacheBytes) break;
      final len = await f.length();
      await f.delete();
      total -= len;
    }
  }

  Future<void> clear() async {
    final dir = await _getDir();
    if (dir == null) return;
    if (await dir.exists()) {
      await dir.delete(recursive: true);
      await dir.create(recursive: true);
    }
  }
}