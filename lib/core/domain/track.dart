// ============================================================
// МОДЕЛЬ ТРЕКА
// Содержит данные из YouTube Music + MusicBrainz метаданные
// ============================================================

import '../services/api_config.dart';

class Track {
  final String id;
  final String title;
  final String artist;
  final String? album;
  final String? thumbnailUrl;
  final Duration duration;
  final String? youtubeId; // ID видео на YouTube для стриминга
  final String? musicBrainzId; // MBID для получения доп. метаданных
  final List<String> genres;
  final bool isLiked;
  final String source; // 'youtube' или 'soundcloud'
  final bool isPreview; // 30-секундное превью (например, SoundCloud GO+)

  const Track({
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.thumbnailUrl,
    required this.duration,
    this.youtubeId,
    this.musicBrainzId,
    this.genres = const [],
    this.isLiked = false,
    this.source = 'youtube',
    this.isPreview = false,
  });

  bool get isLocal =>
      source == 'local' && (youtubeId?.startsWith('local://') ?? false);

  String? get localPath =>
      isLocal ? youtubeId!.substring('local://'.length) : null;

  Track copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? thumbnailUrl,
    Duration? duration,
    String? youtubeId,
    String? musicBrainzId,
    List<String>? genres,
    bool? isLiked,
    String? source,
    bool? isPreview,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      duration: duration ?? this.duration,
      youtubeId: youtubeId ?? this.youtubeId,
      musicBrainzId: musicBrainzId ?? this.musicBrainzId,
      genres: genres ?? this.genres,
      isLiked: isLiked ?? this.isLiked,
      source: source ?? this.source,
      isPreview: isPreview ?? this.isPreview,
    );
  }

  /// Парсинг из ответа YouTube Music API / SoundCloud / Чат-карточки
  factory Track.fromBackendJson(Map<String, dynamic> json) {
    final rawId = (json['id'] ?? json['videoId'] ?? json['youtubeId']) as String? ?? '';
    final rawSource = json['source'] as String?;
    final source = rawSource ?? (rawId.startsWith('sc_') ? 'soundcloud' : 'youtube');
    final thumbs = json['thumbnails'] as List?;
    final lastThumb = (thumbs != null && thumbs.isNotEmpty && thumbs.last is Map)
        ? (thumbs.last['url'] as String?)
        : null;
    final directThumb = json['thumbnailUrl'] as String?;
    final rawThumb = (directThumb != null && directThumb.trim().isNotEmpty)
        ? directThumb
        : lastThumb;
    final trimmedThumb = rawThumb?.trim() ?? '';
    final isHttpThumb = trimmedThumb.startsWith('https://') ||
        trimmedThumb.startsWith('http://');
    final cleanThumb = (isHttpThumb && !trimmedThumb.contains('default_avatar'))
        ? ApiConfig.proxyArtworkUrl(trimmedThumb)
        : null;
    final albumRaw = json['album'];
    final albumName = albumRaw is Map
        ? albumRaw['name'] as String?
        : (albumRaw is String ? albumRaw : null);

    final durSeconds = int.tryParse(
          (json['duration_seconds'] ?? json['duration'])?.toString() ?? '0',
        ) ??
        0;
    final explicitPreview =
        json['is_preview'] == true || json['isPreview'] == true;
    final isPreview = explicitPreview ||
        (source == 'soundcloud' && durSeconds >= 28 && durSeconds <= 31);

    return Track(
      id: rawId,
      title: json['title'] as String? ?? 'Unknown Track',
      artist: (json['artists'] as List?)
              ?.map((a) => (a is Map ? a['name'] : a).toString())
              .join(', ') ??
          json['artist'] as String? ??
          'Unknown Artist',
      album: albumName,
      thumbnailUrl: cleanThumb,
      duration: Duration(seconds: durSeconds),
      youtubeId: (json['videoId'] ?? json['youtubeId']) as String? ?? rawId,
      musicBrainzId: (json['mbid'] ?? json['musicBrainzId']) as String?,
      genres: (json['genres'] as List?)?.cast<String>() ?? [],
      isLiked: (json['isLiked'] ?? json['is_liked']) == true,
      source: source,
      isPreview: isPreview,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'thumbnailUrl': thumbnailUrl,
        'duration': duration.inSeconds,
        'youtubeId': youtubeId,
        'musicBrainzId': musicBrainzId,
        'genres': genres,
        'isLiked': isLiked,
        'source': source,
        'isPreview': isPreview,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Track && other.id == id);

  @override
  int get hashCode => id.hashCode;
}
