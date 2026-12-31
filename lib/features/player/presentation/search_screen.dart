import '../../../core/presentation/app_colors.dart';
// ============================================================
// ЭКРАН ПОИСКА (КОМПАКТНЫЙ)
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../../core/domain/track.dart';
import '../../../core/presentation/app_toast.dart';
import '../../../core/services/music_service.dart';
import 'liked_tracks_provider.dart';
import 'player_provider.dart';
import 'search_history_provider.dart';
import 'track_actions_sheet.dart';
import 'widgets/search_filter_sheet.dart';
import 'widgets/search_history_section.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  List<Track>? _rawResults;
  List<Track>? _results;
  bool _isLoading = false;
  String? _error;

  SearchFilters _filters = const SearchFilters();

  Future<void> _search(String query) async {
    if (query.trim().isEmpty && _filters.activeCount == 0) {
      setState(() {
        _rawResults = null;
        _results = null;
        _error = null;
        _isLoading = false;
      });
      return;
    }
    if (query.trim().isNotEmpty) {
      ref.read(searchHistoryProvider.notifier).addQuery(query);
    }

    setState(() { _isLoading = true; _error = null; });

    try {
      final results = await fetchFilteredSearchRaw(
        ref.read(musicServiceProvider),
        query,
        _filters,
      );
      if (!mounted) return;
      setState(() {
        _rawResults = results;
        _results = _filters.applyTo(results, query: query);
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _isLoading = false; });
    }
  }

  void _applyFilterUpdate(SearchFilters next) {
    final sourceOrMoodChanged =
        next.source != _filters.source || next.mood != _filters.mood;
    if (next.activeCount == 0 && _controller.text.trim().isEmpty) {
      setState(() {
        _filters = next;
        _rawResults = null;
        _results = null;
        _error = null;
      });
      return;
    }
    setState(() {
      _filters = next;
      if (_rawResults != null && !sourceOrMoodChanged) {
        _results = _filters.applyTo(_rawResults!, query: _controller.text);
      }
    });
    if (sourceOrMoodChanged || (_rawResults == null && next.activeCount > 0)) {
      _search(_controller.text);
    }
  }

  void _openFilterSheet() {
    showSearchFilterSheet(
      context: context,
      initial: _filters,
      title: 'Расширенный фильтр',
      onApply: _applyFilterUpdate,
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeFilters = _filters.activeCount;
    final searchHistory = ref.watch(searchHistoryProvider);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 46,
        title: const Text('Поиск музыки', style: TextStyle(fontSize: 16)),
        actions: [
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                icon: Icon(
                  Icons.tune,
                  color: activeFilters > 0 ? const Color(0xFF00E5FF) : context.textSecondary,
                ),
                tooltip: 'Расширенный фильтр',
                onPressed: _openFilterSheet,
              ),
              if (activeFilters > 0)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Color(0xFF7C4DFF),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$activeFilters',
                      style: TextStyle(fontSize: 9, color: context.textPrimary, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: SearchBar(
                      controller: _controller,
                      hintText: 'Трек, исполнитель или ссылка VK...',
                      hintStyle: WidgetStateProperty.all(
                        TextStyle(color: context.textMuted, fontSize: 13),
                      ),
                      textStyle: WidgetStateProperty.all(
                        TextStyle(color: context.textPrimary, fontSize: 13),
                      ),
                      padding: WidgetStateProperty.all(
                        const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      elevation: WidgetStateProperty.all(0),
                      backgroundColor: WidgetStateProperty.all(context.chipIdleBg),
                      side: WidgetStateProperty.all(
                        BorderSide(color: context.borderStrong, width: 1),
                      ),
                      shape: WidgetStateProperty.all(
                        RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      leading: Icon(Icons.search, size: 18, color: context.textMuted),
                      trailing: [
                        if (_isLoading)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        else if (_controller.text.isNotEmpty)
                          IconButton(
                            iconSize: 18,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            icon: Icon(Icons.clear, color: context.textMuted),
                            onPressed: () {
                              _controller.clear();
                              setState(() {
                                _rawResults = null;
                                _results = null;
                              });
                            },
                          ),
                      ],
                      onSubmitted: _search,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 42,
                  child: OutlinedButton.icon(
                    onPressed: _openFilterSheet,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      side: BorderSide(
                        color: activeFilters > 0 ? const Color(0xFF00E5FF) : context.borderStrong,
                      ),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: Icon(
                      Icons.tune,
                      size: 16,
                      color: activeFilters > 0 ? const Color(0xFF00E5FF) : context.textSecondary,
                    ),
                    label: Text(
                      activeFilters > 0 ? 'Фильтр ($activeFilters)' : 'Фильтр',
                      style: TextStyle(
                        fontSize: 12,
                        color: activeFilters > 0 ? const Color(0xFF00E5FF) : context.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (activeFilters > 0)
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  if (_filters.source != 'all')
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(
                          searchSourceLabel(_filters.source),
                          style: TextStyle(fontSize: 11, color: context.textPrimary),
                        ),
                        backgroundColor: const Color(0xFF7C4DFF).withValues(alpha: 0.35),
                        deleteIconColor: context.textSecondary,
                        onDeleted: () =>
                            _applyFilterUpdate(_filters.copyWith(source: 'all')),
                      ),
                    ),
                  if (_filters.mood.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(_filters.mood, style: TextStyle(fontSize: 11, color: context.textPrimary)),
                        backgroundColor: const Color(0xFF7C4DFF).withValues(alpha: 0.35),
                        deleteIconColor: context.textSecondary,
                        onDeleted: () =>
                            _applyFilterUpdate(_filters.copyWith(mood: '')),
                      ),
                    ),
                  if (_filters.duration != 'any')
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(
                          _filters.duration == 'short'
                              ? '< 3 мин'
                              : (_filters.duration == 'medium' ? '3–5 мин' : '> 5 мин'),
                          style: TextStyle(fontSize: 11, color: context.textPrimary),
                        ),
                        backgroundColor: const Color(0xFF00E5FF).withValues(alpha: 0.25),
                        deleteIconColor: context.textSecondary,
                        onDeleted: () =>
                            _applyFilterUpdate(_filters.copyWith(duration: 'any')),
                      ),
                    ),
                  if (_filters.sort != 'relevance')
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(
                          _filters.sort == 'duration_asc'
                              ? 'Короче сначала'
                              : (_filters.sort == 'duration_desc' ? 'Длиннее сначала' : 'А–Я'),
                          style: TextStyle(fontSize: 11, color: context.textPrimary),
                        ),
                        backgroundColor: const Color(0xFF7C4DFF).withValues(alpha: 0.35),
                        deleteIconColor: context.textSecondary,
                        onDeleted: () =>
                            _applyFilterUpdate(_filters.copyWith(sort: 'relevance')),
                      ),
                    ),
                ],
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: TextStyle(color: Colors.red, fontSize: 12),
              ),
            ),
          if (_results == null && !_isLoading && searchHistory.isNotEmpty)
            Expanded(
              child: SearchHistorySection(
                history: searchHistory,
                compact: false,
                onSelect: (q) {
                  _controller.text = q;
                  _search(q);
                },
                onRemove: (q) =>
                    ref.read(searchHistoryProvider.notifier).removeQuery(q),
                onClearAll: () {
                  ref.read(searchHistoryProvider.notifier).clearAll();
                  AppToast.show(context, 'История поиска очищена');
                },
              ),
            ),
          if (_results != null)
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 60),
                itemCount: _results!.length,
                itemBuilder: (context, index) {
                  final track = _results![index];
                  return ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 1,
                    ),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: CachedNetworkImage(
                        imageUrl: track.thumbnailUrl ?? '',
                        width: 40,
                        height: 40,
                        memCacheWidth: 120,
                        fadeInDuration: const Duration(milliseconds: 100),
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Container(
                          width: 40,
                          height: 40,
                          color: context.surfaceAlt,
                          child: Icon(Icons.music_note, color: context.textMuted, size: 18),
                        ),
                      ),
                    ),
                    title: Text(
                      track.title,
                      style: TextStyle(color: context.textPrimary, fontSize: 13, fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Row(
                      children: [
                        if (track.source == 'soundcloud') ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF5500).withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFFF5500).withValues(alpha: 0.6), width: 0.8),
                            ),
                            child: const Text(
                              'SoundCloud',
                              style: TextStyle(
                                color: Color(0xFFFF7733),
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ] else if (track.source == 'spotify') ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1DB954).withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFF1DB954).withValues(alpha: 0.6), width: 0.8),
                            ),
                            child: const Text(
                              'Spotify',
                              style: TextStyle(
                                color: Color(0xFF1ED760),
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF0000).withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFFF3333).withValues(alpha: 0.5), width: 0.8),
                            ),
                            child: const Text(
                              'YouTube',
                              style: TextStyle(
                                color: Color(0xFFFF5555),
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        if (track.isPreview)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFB74D).withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: const Color(0xFFFFB74D).withValues(alpha: 0.6),
                                width: 0.8,
                              ),
                            ),
                            child: const Text(
                              '30с превью',
                              style: TextStyle(
                                color: Color(0xFFFFCA6A),
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        Expanded(
                          child: Text(
                            track.artist,
                            style: TextStyle(color: context.textMuted, fontSize: 11),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    trailing: Consumer(
                      builder: (ctx, cRef, _) {
                        final isLiked = cRef.watch(
                          likedTracksProvider.select((s) => s.isLiked(track.id)),
                        );
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${track.duration.inMinutes}:${(track.duration.inSeconds % 60).toString().padLeft(2, '0')}',
                              style: TextStyle(color: context.textMuted, fontSize: 11),
                            ),
                            IconButton(
                              icon: Icon(
                                isLiked ? Icons.favorite : Icons.favorite_border,
                                size: 18,
                                color: isLiked ? Colors.pinkAccent : context.textMuted,
                              ),
                              tooltip: 'Нравится',
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                              onPressed: () => cRef
                                  .read(likedTracksProvider.notifier)
                                  .toggleLike(track),
                            ),
                            IconButton(
                              icon: Icon(Icons.more_vert, size: 18, color: context.textMuted),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
                              onPressed: () => showTrackOptionsSheet(context, cRef, track),
                            ),
                          ],
                        );
                      },
                    ),
                    onLongPress: () => showTrackOptionsSheet(context, ref, track),
                    onTap: () => ref
                        .read(playerProvider.notifier)
                        .play(track, queue: _results!),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
