import 'package:flutter/material.dart';

import '../../../../core/domain/track.dart';
import '../../../../core/presentation/streaming_logos.dart';
import '../../../../core/services/music_service.dart';

/// Варианты источников для фильтра поиска.
const searchSourceOptions = <(String, String)>[
  ('all', 'Все'),
  ('vk', 'VK Музыка'),
  ('spotify', 'Spotify'),
  ('youtube', 'YouTube Music'),
  ('soundcloud', 'SoundCloud'),
];

/// Варианты жанров и настроений для фильтра поиска.
const searchMoodOptions = <String>[
  '',
  'Рок',
  'Поп',
  'Хип-хоп',
  'Электроника',
  'Фонк',
  'Джаз',
  'Lo-Fi',
];

/// Человекочитаемое название источника треков.
String searchSourceLabel(String source) => switch (source) {
      'vk' => 'VK Музыка',
      'spotify' => 'Spotify',
      'youtube' => 'YouTube Music',
      'soundcloud' => 'SoundCloud',
      _ => 'Все',
    };

/// Параметры фильтрации и сортировки результатов поиска музыки.
class SearchFilters {
  final String source;
  final String mood;
  final String duration;
  final String sort;

  const SearchFilters({
    this.source = 'all',
    this.mood = '',
    this.duration = 'any',
    this.sort = 'relevance',
  });

  int get activeCount {
    var count = 0;
    if (source != 'all') count++;
    if (mood.isNotEmpty) count++;
    if (duration != 'any') count++;
    if (sort != 'relevance') count++;
    return count;
  }

  (int?, int?) get durationBounds => switch (duration) {
        'short' => (null, 180),
        'medium' => (180, 300),
        'long' => (300, null),
        _ => (null, null),
      };

  SearchFilters copyWith({
    String? source,
    String? mood,
    String? duration,
    String? sort,
  }) {
    return SearchFilters(
      source: source ?? this.source,
      mood: mood ?? this.mood,
      duration: duration ?? this.duration,
      sort: sort ?? this.sort,
    );
  }

  /// Применяет фильтр источника, длительности и сортировку к списку треков.
  List<Track> applyTo(List<Track> input, {String query = ''}) {
    final qLower = query.toLowerCase();
    final isVKLink = qLower.contains('vk.com/') || qLower.contains('vk.ru/');
    final (minDur, maxDur) = durationBounds;
    final filtered = input.where((t) {
      if (!isVKLink && source != 'all' && t.source != source) return false;
      final sec = t.duration.inSeconds;
      if (minDur != null && sec < minDur) return false;
      if (maxDur != null && sec > maxDur) return false;
      return true;
    }).toList();

    switch (sort) {
      case 'duration_asc':
        filtered.sort((a, b) => a.duration.inSeconds.compareTo(b.duration.inSeconds));
      case 'duration_desc':
        filtered.sort((a, b) => b.duration.inSeconds.compareTo(a.duration.inSeconds));
      case 'title':
        filtered.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    return filtered;
  }
}

/// Загружает нефильтрованный по длительности список треков для поиска
/// по текстовому запросу или по одиночным настройкам фильтра.
Future<List<Track>> fetchFilteredSearchRaw(
  MusicService musicService,
  String query,
  SearchFilters filters,
) async {
  final trimmed = query.trim();
  final effectiveQuery = [trimmed, if (filters.mood.isNotEmpty) filters.mood]
      .where((s) => s.isNotEmpty)
      .join(' ');

  if (effectiveQuery.isEmpty) {
    if (filters.activeCount == 0) return const [];
    return musicService.getRecommendations(source: filters.source);
  }

  final list = await musicService.search(
    effectiveQuery,
    source: filters.source,
    sort: filters.sort,
  );

  // Если сервер ещё не проставляет source='spotify' при поиске,
  // сохраняем YouTube-треки (они воспроизводятся) и помечаем их 'spotify'.
  if (filters.source == 'spotify' &&
      list.isNotEmpty &&
      !list.any((t) => t.source == 'spotify')) {
    return list
        .where((t) => t.source != 'soundcloud')
        .map((t) => t.copyWith(source: 'spotify'))
        .toList();
  }

  return list;
}

/// Открывает нижнее окно фильтра поиска (источник, жанр, длительность, сортировка).
void showSearchFilterSheet({
  required BuildContext context,
  required SearchFilters initial,
  required String title,
  required ValueChanged<SearchFilters> onApply,
}) {
  var tmp = initial;

  showModalBottomSheet(
    context: context,
    backgroundColor: const Color(0xFF141322),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setModalState(() => tmp = const SearchFilters()),
                    child: const Text(
                      'Сбросить',
                      style: TextStyle(color: Color(0xFF00E5FF), fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Источник',
                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final item in searchSourceOptions)
                    ChoiceChip(
                      avatar: item.$1 == 'all'
                          ? null
                          : StreamingLogo(source: item.$1, size: 14),
                      label: Text(item.$2, style: const TextStyle(fontSize: 12)),
                      selected: tmp.source == item.$1,
                      selectedColor: const Color(0xFF7C4DFF),
                      backgroundColor: Colors.white.withValues(alpha: 0.06),
                      labelStyle: TextStyle(
                        color: tmp.source == item.$1 ? Colors.white : Colors.white70,
                      ),
                      onSelected: (_) =>
                          setModalState(() => tmp = tmp.copyWith(source: item.$1)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Жанр / Настроение',
                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final m in searchMoodOptions)
                    ChoiceChip(
                      label: Text(m.isEmpty ? 'Любой' : m, style: const TextStyle(fontSize: 12)),
                      selected: tmp.mood == m,
                      selectedColor: const Color(0xFF7C4DFF),
                      backgroundColor: Colors.white.withValues(alpha: 0.06),
                      labelStyle: TextStyle(color: tmp.mood == m ? Colors.white : Colors.white70),
                      onSelected: (_) => setModalState(() => tmp = tmp.copyWith(mood: m)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Длительность',
                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final item in const [
                    ('any', 'Любая'),
                    ('short', '< 3 мин'),
                    ('medium', '3–5 мин'),
                    ('long', '> 5 мин'),
                  ])
                    ChoiceChip(
                      label: Text(item.$2, style: const TextStyle(fontSize: 12)),
                      selected: tmp.duration == item.$1,
                      selectedColor: const Color(0xFF00E5FF).withValues(alpha: 0.3),
                      backgroundColor: Colors.white.withValues(alpha: 0.06),
                      labelStyle: TextStyle(
                        color: tmp.duration == item.$1 ? Colors.white : Colors.white70,
                      ),
                      onSelected: (_) =>
                          setModalState(() => tmp = tmp.copyWith(duration: item.$1)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Сортировка',
                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final item in const [
                    ('relevance', 'По релевантности'),
                    ('duration_asc', 'Короче сначала'),
                    ('duration_desc', 'Длиннее сначала'),
                    ('title', 'По названию (А–Я)'),
                  ])
                    ChoiceChip(
                      label: Text(item.$2, style: const TextStyle(fontSize: 12)),
                      selected: tmp.sort == item.$1,
                      selectedColor: const Color(0xFF7C4DFF),
                      backgroundColor: Colors.white.withValues(alpha: 0.06),
                      labelStyle: TextStyle(
                        color: tmp.sort == item.$1 ? Colors.white : Colors.white70,
                      ),
                      onSelected: (_) =>
                          setModalState(() => tmp = tmp.copyWith(sort: item.$1)),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7C4DFF),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    onApply(tmp);
                  },
                  child: const Text('Применить фильтр', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
