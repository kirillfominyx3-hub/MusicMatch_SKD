import 'package:flutter_test/flutter_test.dart';
import 'package:musicmatch/core/domain/track.dart';
import 'package:musicmatch/core/services/music_service.dart';
import 'package:musicmatch/features/player/presentation/widgets/search_filter_sheet.dart';

class _FakeMusicService extends MusicService {
  _FakeMusicService() : super(backendUrl: 'http://localhost');

  String? lastRecSource;
  String? lastSearchQuery;
  String? lastSearchSource;
  List<Track> recTracks = const [];
  List<Track> searchTracks = const [];

  @override
  Future<List<Track>> getRecommendations({String? source}) async {
    lastRecSource = source;
    return recTracks;
  }

  @override
  Future<List<Track>> search(
    String query, {
    String source = 'all',
    int limit = 25,
    int? minDurationSeconds,
    int? maxDurationSeconds,
    String sort = 'relevance',
  }) async {
    lastSearchQuery = query;
    lastSearchSource = source;
    return searchTracks;
  }
}

void main() {
  test('searchSourceOptions includes spotify and searchSourceLabel maps it', () {
    expect(
      searchSourceOptions.map((e) => e.$1),
      containsAll(['all', 'vk', 'spotify', 'youtube', 'soundcloud']),
    );
    expect(searchSourceLabel('vk'), 'VK Музыка');
    expect(searchSourceLabel('spotify'), 'Spotify');
    expect(searchSourceLabel('youtube'), 'YouTube Music');
    expect(searchSourceLabel('soundcloud'), 'SoundCloud');
    expect(searchSourceLabel('all'), 'Все');
  });

  test('SearchFilters.applyTo filters tracks by spotify source, duration, and sort', () {
    const tracks = [
      Track(id: '1', title: 'B', artist: 'Art', duration: Duration(seconds: 150), source: 'youtube'),
      Track(id: '2', title: 'A', artist: 'Art', duration: Duration(seconds: 210), source: 'spotify'),
      Track(id: '3', title: 'C', artist: 'Art', duration: Duration(seconds: 240), source: 'soundcloud'),
    ];

    const spotifyOnly = SearchFilters(source: 'spotify');
    expect(spotifyOnly.activeCount, 1);
    final filteredSpotify = spotifyOnly.applyTo(tracks);
    expect(filteredSpotify.length, 1);
    expect(filteredSpotify.first.id, '2');

    const shortOnly = SearchFilters(duration: 'short');
    expect(shortOnly.activeCount, 1);
    expect(shortOnly.applyTo(tracks).map((t) => t.id), ['1']);

    const sortOnly = SearchFilters(sort: 'title');
    expect(sortOnly.activeCount, 1);
    expect(sortOnly.applyTo(tracks).map((t) => t.title), ['A', 'B', 'C']);
  });

  test('fetchFilteredSearchRaw works with single filter settings and empty query', () async {
    final service = _FakeMusicService()
      ..recTracks = const [
        Track(id: 'sp1', title: 'Hit', artist: 'Art', duration: Duration(seconds: 160), source: 'spotify'),
      ];

    final res = await fetchFilteredSearchRaw(
      service,
      '',
      const SearchFilters(source: 'spotify'),
    );
    expect(service.lastRecSource, 'spotify');
    expect(res.length, 1);
    expect(res.first.id, 'sp1');

    final durRes = await fetchFilteredSearchRaw(
      service,
      '',
      const SearchFilters(duration: 'short'),
    );
    expect(service.lastRecSource, 'all');
    expect(durRes.length, 1);
  });

  test('fetchFilteredSearchRaw normalizes spotify source when backend returns youtube tracks', () async {
    final service = _FakeMusicService()
      ..searchTracks = const [
        Track(id: 'yt1', title: 'Song', artist: 'Art', duration: Duration(seconds: 200), source: 'youtube'),
        Track(id: 'sc1', title: 'Remix', artist: 'DJ', duration: Duration(seconds: 190), source: 'soundcloud'),
      ];

    final res = await fetchFilteredSearchRaw(
      service,
      'daft punk',
      const SearchFilters(source: 'spotify'),
    );
    expect(service.lastSearchQuery, 'daft punk');
    expect(service.lastSearchSource, 'spotify');
    expect(res.length, 1);
    expect(res.first.id, 'yt1');
    expect(res.first.source, 'spotify');
  });
}
