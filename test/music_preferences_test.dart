import 'package:flutter_test/flutter_test.dart';
import 'package:musicmatch/core/domain/track.dart';
import 'package:musicmatch/core/services/music_preferences_service.dart';
import 'package:musicmatch/core/services/music_service.dart';

class _FakeRecMusicService extends MusicService {
  _FakeRecMusicService() : super(backendUrl: 'http://127.0.0.1:1');

  final List<String> searchedQueries = [];

  @override
  Future<List<Track>> search(
    String query, {
    String source = 'all',
    int limit = 25,
    int? minDurationSeconds,
    int? maxDurationSeconds,
    String sort = 'relevance',
  }) async {
    searchedQueries.add(query);
    return [
      Track(
        id: 't_${searchedQueries.length}_1',
        title: 'Track 1 ($query)',
        artist: query,
        duration: const Duration(seconds: 200),
      ),
      const Track(
        id: 'dup_id',
        title: 'Shared Track',
        artist: 'Artist',
        duration: Duration(seconds: 180),
      ),
    ];
  }
}

void main() {
  test('stripGenreDecorations removes leading emojis and spaces', () {
    expect(stripGenreDecorations('🔥 Фонк'), 'Фонк');
    expect(stripGenreDecorations('🌊 Lo-Fi'), 'Lo-Fi');
    expect(stripGenreDecorations('🎸 Инди-рок'), 'Инди-рок');
    expect(stripGenreDecorations('Джаз'), 'Джаз');
  });

  test('buildClientRecommendationQueries builds up to 4 unique queries', () {
    final queries = buildClientRecommendationQueries(
      ['🔥 Фонк', '🌊 Lo-Fi', '🎷 Джаз'],
      ['Daft Punk', 'Arctic Monkeys', 'Radiohead'],
    );
    expect(queries, ['Daft Punk', 'Arctic Monkeys', 'Фонк музыка', 'Lo-Fi музыка']);
  });

  test('getForYouRecommendations interleaves and deduplicates tracks by preferences', () async {
    final service = _FakeRecMusicService();
    final tracks = await service.getForYouRecommendations(
      userId: 'u_test_prefs',
      genres: const ['🔥 Фонк'],
      artists: const ['Daft Punk'],
      limit: 10,
    );

    expect(service.searchedQueries, ['Daft Punk', 'Фонк музыка']);
    expect(tracks.map((t) => t.id).toList(), ['t_1_1', 't_2_1', 'dup_id']);
  });

  test('sanitizePreferenceList trims, deduplicates case-insensitively, and caps size', () {
    final cleaned = sanitizePreferenceList(
      ['  Miyagi ', 'miyagi', 'MIYAGI', '', '   ', 'Daft Punk', 'Кино'],
      maxCount: 2,
    );
    expect(cleaned, ['Miyagi', 'Daft Punk']);
  });
}
