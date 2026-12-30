import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../core/domain/track.dart';
import 'local_file_ops.dart';

/// Парсит имя аудиофайла вида `01. Artist - Track Title.mp3` в `(artist, title)`.
({String artist, String title}) parseAudioFilename(String fileName) {
  var base = fileName.trim();
  final dotIdx = base.lastIndexOf('.');
  if (dotIdx > 0) {
    base = base.substring(0, dotIdx);
  }
  base = base.replaceAll('_', ' ').trim();
  // Убираем ведущий номер трека вроде "01. ", "02 - "
  base = base.replaceFirst(RegExp(r'^\d{1,3}\s*[.\-)]\s*'), '').trim();

  for (final sep in const [' — ', ' – ', ' - ']) {
    final idx = base.indexOf(sep);
    if (idx > 0 && idx + sep.length < base.length) {
      final left = base.substring(0, idx).trim();
      final right = base.substring(idx + sep.length).trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        return (artist: left, title: right);
      }
    }
  }
  return (
    artist: 'Моя медиатека',
    title: base.isNotEmpty ? base : 'Без названия',
  );
}

class LocalTrackEntry {
  final String id;
  final String title;
  final String artist;
  final String filePath;
  final String extension;
  final int sizeBytes;
  final int durationSeconds;
  final DateTime addedAt;

  const LocalTrackEntry({
    required this.id,
    required this.title,
    required this.artist,
    required this.filePath,
    required this.extension,
    required this.sizeBytes,
    this.durationSeconds = 0,
    required this.addedAt,
  });

  Track toTrack() => Track(
        id: id,
        title: title,
        artist: artist,
        duration: Duration(seconds: durationSeconds),
        youtubeId: 'local://$filePath',
        source: 'local',
      );

  LocalTrackEntry copyWith({
    String? title,
    String? artist,
    int? durationSeconds,
  }) {
    return LocalTrackEntry(
      id: id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      filePath: filePath,
      extension: extension,
      sizeBytes: sizeBytes,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      addedAt: addedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'filePath': filePath,
        'extension': extension,
        'sizeBytes': sizeBytes,
        'durationSeconds': durationSeconds,
        'addedAt': addedAt.toIso8601String(),
      };

  factory LocalTrackEntry.fromJson(Map<String, dynamic> json) {
    return LocalTrackEntry(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Без названия',
      artist: json['artist']?.toString() ?? 'Моя медиатека',
      filePath: json['filePath']?.toString() ?? '',
      extension: json['extension']?.toString() ?? 'mp3',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      addedAt: DateTime.tryParse(json['addedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class LocalTracksState {
  final List<LocalTrackEntry> entries;
  final bool isImporting;

  const LocalTracksState({
    this.entries = const [],
    this.isImporting = false,
  });

  List<Track> get tracks => entries.map((e) => e.toTrack()).toList();

  int get totalBytes =>
      entries.fold<int>(0, (sum, e) => sum + e.sizeBytes);

  String get formattedSize {
    final mb = totalBytes / (1024 * 1024);
    if (mb < 1) {
      final kb = (totalBytes / 1024).round();
      return '$kb КБ';
    }
    return '${mb.toStringAsFixed(1)} МБ';
  }

  LocalTracksState copyWith({
    List<LocalTrackEntry>? entries,
    bool? isImporting,
  }) {
    return LocalTracksState(
      entries: entries ?? this.entries,
      isImporting: isImporting ?? this.isImporting,
    );
  }
}

final localTracksProvider =
    StateNotifierProvider<LocalTracksNotifier, LocalTracksState>((ref) {
  return LocalTracksNotifier();
});

class LocalTracksNotifier extends StateNotifier<LocalTracksState> {
  static const _storageKey = 'local_tracks_v1';

  LocalTracksNotifier() : super(const LocalTracksState()) {
    if (!kIsWeb) {
      _loadAndVerify();
    }
  }

  Future<void> _loadAndVerify() async {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      final raw = Hive.box('user_prefs').get(_storageKey);
      if (raw is! String || raw.isEmpty) return;
      final decoded = json.decode(raw);
      if (decoded is! List) return;
      final loaded = decoded
          .whereType<Map>()
          .map((m) => LocalTrackEntry.fromJson(Map<String, dynamic>.from(m)))
          .where((e) => e.id.isNotEmpty && e.filePath.isNotEmpty)
          .toList();

      final valid = <LocalTrackEntry>[];
      for (final item in loaded) {
        if (await localFileExists(item.filePath)) {
          valid.add(item);
        }
      }
      if (mounted) {
        state = state.copyWith(entries: valid);
        if (valid.length != loaded.length) {
          _persist(valid);
        }
      }
    } catch (_) {}
  }

  void _persist(List<LocalTrackEntry> list) {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      Hive.box('user_prefs')
          .put(_storageKey, json.encode(list.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  /// Открывает системный выбор аудиофайлов с телефона и сохраняет их в локальное хранилище приложения.
  Future<int> importFromDevice() async {
    if (kIsWeb || state.isImporting) return 0;
    state = state.copyWith(isImporting: true);
    try {
      // На части Android-прошивок (MIUI/HyperOS/Samsung) FileType.custom с allowedExtensions
      // отключает множественный выбор файлов в системном пикере. Используем FileType.any
      // и сами отфильтровываем поддерживаемые аудиоформаты и .zip.
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );
      if (picked == null || picked.files.isEmpty) return 0;

      const supportedAudio = {
        'mp3',
        'm4a',
        'wav',
        'flac',
        'ogg',
        'aac',
        'opus',
      };

      final added = <LocalTrackEntry>[];
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (var i = 0; i < picked.files.length; i++) {
        final f = picked.files[i];
        final srcPath = f.path;
        if (srcPath == null || srcPath.isEmpty) continue;

        final extFromName = f.name.contains('.')
            ? f.name.substring(f.name.lastIndexOf('.') + 1).toLowerCase()
            : '';
        final ext = (f.extension ?? extFromName).toLowerCase();
        if (ext == 'zip') {
          final extracted = await extractAudioFromZipToAppStorage(
            zipPath: srcPath,
            idPrefix: 'loc_${nowMs}_$i',
          );
          for (final item in extracted) {
            final parsed = parseAudioFilename(item.fileName);
            added.add(
              LocalTrackEntry(
                id: item.id,
                title: parsed.title,
                artist: parsed.artist,
                filePath: item.storedPath,
                extension: item.extension,
                sizeBytes: item.sizeBytes,
                addedAt: DateTime.now(),
              ),
            );
          }
          continue;
        }
        if (!supportedAudio.contains(ext)) continue;

        final id = 'loc_${nowMs}_$i';
        final copied = await copyAudioToAppStorage(
          sourcePath: srcPath,
          trackId: id,
          extension: ext,
        );
        if (copied == null) continue;

        final parsed = parseAudioFilename(f.name);
        added.add(
          LocalTrackEntry(
            id: id,
            title: parsed.title,
            artist: parsed.artist,
            filePath: copied.storedPath,
            extension: ext.toUpperCase(),
            sizeBytes: copied.sizeBytes,
            addedAt: DateTime.now(),
          ),
        );
      }

      if (added.isNotEmpty && mounted) {
        final next = [...added, ...state.entries];
        state = state.copyWith(entries: next);
        _persist(next);
      }
      return added.length;
    } catch (_) {
      return 0;
    } finally {
      if (mounted) state = state.copyWith(isImporting: false);
    }
  }

  void updateMetadata(String id, {required String title, required String artist}) {
    final cleanTitle = title.trim();
    final cleanArtist = artist.trim();
    if (cleanTitle.isEmpty) return;
    final next = state.entries
        .map(
          (e) => e.id == id
              ? e.copyWith(
                  title: cleanTitle,
                  artist: cleanArtist.isEmpty ? 'Моя медиатека' : cleanArtist,
                )
              : e,
        )
        .toList();
    state = state.copyWith(entries: next);
    _persist(next);
  }

  void updateDuration(String id, Duration duration) {
    if (duration.inSeconds <= 0) return;
    final idx = state.entries.indexWhere((e) => e.id == id);
    if (idx == -1 || state.entries[idx].durationSeconds == duration.inSeconds) {
      return;
    }
    final next = List<LocalTrackEntry>.from(state.entries);
    next[idx] = next[idx].copyWith(durationSeconds: duration.inSeconds);
    state = state.copyWith(entries: next);
    _persist(next);
  }

  Future<void> deleteTrack(String id) async {
    final target = state.entries.cast<LocalTrackEntry?>().firstWhere(
          (e) => e?.id == id,
          orElse: () => null,
        );
    final next = state.entries.where((e) => e.id != id).toList();
    state = state.copyWith(entries: next);
    _persist(next);
    if (target != null) {
      await deleteLocalFile(target.filePath);
    }
  }
}
