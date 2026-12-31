import 'package:musicmatch/core/presentation/app_colors.dart';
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
    barrierColor: Colors.black54,
    backgroundColor: context.surfaceColor,
    isScrollControlled: true,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      side: BorderSide(color: context.borderStrong),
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
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.borderStrong,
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
                    style: TextStyle(
                      color: context.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setModalState(() => tmp = const SearchFilters()),
                    child: Text(
                      'Сбросить',
                      style: TextStyle(color: context.textSecondary, fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Источник',
                style: TextStyle(color: context.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 8,
                runSpacing: 7,
                children: [
                  for (final item in searchSourceOptions)
                    _FilterPillChip(
                      label: item.$2,
                      leading: item.$1 == 'all'
                          ? null
                          : StreamingLogo(source: item.$1, size: 14),
                      selected: tmp.source == item.$1,
                      onTap: () =>
                          setModalState(() => tmp = tmp.copyWith(source: item.$1)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'Жанр / Настроение',
                style: TextStyle(color: context.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 8,
                runSpacing: 7,
                children: [
                  for (final m in searchMoodOptions)
                    _FilterPillChip(
                      label: m.isEmpty ? 'Любой' : m,
                      selected: tmp.mood == m,
                      onTap: () => setModalState(() => tmp = tmp.copyWith(mood: m)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'Длительность',
                style: TextStyle(color: context.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 8,
                runSpacing: 7,
                children: [
                  for (final item in const [
                    ('any', 'Любая'),
                    ('short', '< 3 мин'),
                    ('medium', '3–5 мин'),
                    ('long', '> 5 мин'),
                  ])
                    _FilterPillChip(
                      label: item.$2,
                      selected: tmp.duration == item.$1,
                      onTap: () =>
                          setModalState(() => tmp = tmp.copyWith(duration: item.$1)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'Сортировка',
                style: TextStyle(color: context.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 8,
                runSpacing: 7,
                children: [
                  for (final item in const [
                    ('relevance', 'По релевантности'),
                    ('duration_asc', 'Короче сначала'),
                    ('duration_desc', 'Длиннее сначала'),
                    ('title', 'По названию (А–Я)'),
                  ])
                    _FilterPillChip(
                      label: item.$2,
                      selected: tmp.sort == item.$1,
                      onTap: () =>
                          setModalState(() => tmp = tmp.copyWith(sort: item.$1)),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.chipSelectedBg,
                    foregroundColor: context.chipSelectedFg,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    onApply(tmp);
                  },
                  child: Text(
                    'Применить фильтр',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _FilterPillChip extends StatelessWidget {
  final String label;
  final Widget? leading;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPillChip({
    required this.label,
    this.leading,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? context.chipSelectedBg
                : context.chipIdleBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? context.chipSelectedBg
                  : context.borderStrong,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 6),
              ] else if (selected) ...[
                Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: context.chipSelectedFg,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected
                      ? context.chipSelectedFg
                      : context.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
