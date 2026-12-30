// ============================================================
// ЭКРАН ГЛАВНОЙ СТРАНИЦЫ (EDITORIAL DARK)
// ============================================================

import 'package:flutter/material.dart';
import '../../../core/presentation/main_scaffold.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../../core/domain/track.dart';
import '../../../core/presentation/app_toast.dart';
import '../../../core/presentation/home_launch_gate.dart';
import '../../../core/presentation/music_animations.dart';
import '../../../core/services/music_service.dart';
import '../../../core/services/music_preferences_service.dart';
import '../../../core/services/auth_service.dart';
import '../../auth/screens/music_preferences_screen.dart';
import '../../profile/presentation/widgets/profile_settings_page.dart';
import 'liked_tracks_provider.dart';
import 'player_provider.dart';
import 'search_history_provider.dart';
import 'track_actions_sheet.dart';
import 'widgets/home_wave_hero.dart';
import 'widgets/search_filter_sheet.dart';
import 'widgets/search_history_section.dart';

part 'widgets/home_source_selector.dart';
part 'widgets/home_track_carousel.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const int _feedPageSize = 30;
  int _visibleFeedCount = _feedPageSize;
  String _selectedSource = 'all';
  late Future<List<Track>> _trendingFuture;
  late Future<List<Track>> _recommendedFuture;
  late Future<List<Track>> _soundCloudViralFuture;
  late Future<List<Track>> _vkHitsFuture;
  late Future<List<Track>> _forYouFuture;
  UserMusicPreferences _userPrefs = const UserMusicPreferences();

  // Встроенный поиск на главном экране
  final _searchCtrl = TextEditingController();
  List<Track>? _rawSearchResults;
  List<Track>? _searchResults;
  bool _searchLoading = false;
  String? _searchError;
  SearchFilters _filters = const SearchFilters();

  @override
  void initState() {
    super.initState();
    if (Hive.isBoxOpen('user_prefs')) {
      final savedSrc = Hive.box('user_prefs').get('pref_default_source') as String?;
      if (savedSrc != null &&
          const {'all', 'liked', 'vk', 'spotify', 'soundcloud', 'youtube'}.contains(savedSrc)) {
        _selectedSource = savedSrc;
      }
    }
    _loadData();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final shared = ref.read(pendingSharedSearchProvider);
      if (shared != null && shared.trim().isNotEmpty) {
        final q = shared.trim();
        ref.read(pendingSharedSearchProvider.notifier).state = null;
        _searchCtrl.text = q;
        _runSearch(q);
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool get _isSearchMode =>
      _searchLoading || _searchResults != null || _searchError != null;

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour < 12) return 'Доброе утро';
    if (hour >= 12 && hour < 18) return 'Добрый день';
    if (hour >= 18 && hour < 23) return 'Добрый вечер';
    return 'Ночной эфир';
  }

  Future<void> _runSearch(String query) async {
    if (query.trim().isEmpty && _filters.activeCount == 0) {
      _clearSearch();
      return;
    }
    if (query.trim().isNotEmpty) {
      ref.read(searchHistoryProvider.notifier).addQuery(query);
    }

    setState(() {
      _searchLoading = true;
      _searchError = null;
    });
    try {
      final list = await fetchFilteredSearchRaw(
        ref.read(musicServiceProvider),
        query,
        _filters,
      );
      if (mounted) {
        setState(() {
          _rawSearchResults = list;
          _searchResults = _filters.applyTo(list, query: query);
          _searchLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _searchError = e.toString();
          _searchLoading = false;
        });
      }
    }
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() {
      _rawSearchResults = null;
      _searchResults = null;
      _searchError = null;
      _searchLoading = false;
      _filters = const SearchFilters();
    });
  }

  void _openSearchFilterSheet() {
    showSearchFilterSheet(
      context: context,
      initial: _filters,
      title: 'Фильтр поиска',
      onApply: (next) {
        final sourceOrMoodChanged =
            next.source != _filters.source || next.mood != _filters.mood;
        if (next.activeCount == 0 && _searchCtrl.text.trim().isEmpty) {
          _clearSearch();
          return;
        }
        setState(() {
          _filters = next;
          if (_rawSearchResults != null && !sourceOrMoodChanged) {
            _searchResults = _filters.applyTo(_rawSearchResults!, query: _searchCtrl.text);
          }
        });
        if (sourceOrMoodChanged ||
            (_rawSearchResults == null && next.activeCount > 0)) {
          _runSearch(_searchCtrl.text);
        }
      },
    );
  }

  Future<List<Track>> _fetchForYou() async {
    final user = ref.read(authUserProvider);
    final prefsSvc = ref.read(musicPreferencesServiceProvider);
    var prefs = user != null
        ? prefsSvc.loadLocal(user.userId)
        : const UserMusicPreferences();
    if (user != null && prefs.isEmpty) {
      prefs = await prefsSvc.fetchPreferences(
        userId: user.userId,
        token: user.token,
      );
    }
    if (mounted) {
      setState(() => _userPrefs = prefs);
    } else {
      _userPrefs = prefs;
    }
    return ref.read(musicServiceProvider).getForYouRecommendations(
          userId: user?.userId ?? '',
          token: user?.token,
          genres: prefs.genres,
          artists: prefs.artists,
        );
  }

  Future<void> _startWave() async {
    try {
      final forYou = await _forYouFuture;
      if (forYou.isNotEmpty) {
        ref.read(playerProvider.notifier).playShuffled(forYou);
        return;
      }
      final trending = await _trendingFuture;
      if (trending.isNotEmpty) {
        ref.read(playerProvider.notifier).playShuffled(trending);
      }
    } catch (_) {}
  }

  Future<void> _openPreferencesEditor() async {
    final updated = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
        builder: (_) => const MusicPreferencesScreen(isOnboarding: false),
      ),
    );
    if (updated == true && mounted) {
      setState(() {
        _forYouFuture = _fetchForYou();
      });
    }
  }

  Future<List<Track>> _staggered(int delayMs, Future<List<Track>> Function() run) async {
    if (delayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: delayMs));
      if (!mounted) return const <Track>[];
    }
    return run();
  }

  void _loadData() {
    final musicService = ref.read(musicServiceProvider);
    final feedSrc = _selectedSource == 'liked' ? 'all' : _selectedSource;
    final gate = ref.read(homeLaunchGateProvider);
    final stagger = gate.gateActive && !gate.dismissed;

    _trendingFuture = musicService.getTrending(source: feedSrc);
    _recommendedFuture = _staggered(
      stagger ? 90 : 0,
      () => musicService.getRecommendations(source: feedSrc),
    );
    _soundCloudViralFuture = _staggered(
      stagger ? 180 : 0,
      () => musicService.getSoundCloudViral(),
    );
    _vkHitsFuture = _staggered(
      stagger ? 270 : 0,
      () => musicService.getVKHits(),
    );
    _forYouFuture = _staggered(
      stagger ? 360 : 0,
      _fetchForYou,
    );
    _trackInitialMenuReadiness([
      _trendingFuture,
      _recommendedFuture,
      _soundCloudViralFuture,
      _vkHitsFuture,
      _forYouFuture,
    ]);
  }

  void _trackInitialMenuReadiness(List<Future<dynamic>> sectionFutures) {
    final gate = ref.read(homeLaunchGateProvider);
    if (!gate.gateActive || gate.menuReportedReady || gate.dismissed) return;

    Future.wait(
      sectionFutures.map((f) => f.then<void>((_) {}, onError: (_, __) {})),
    ).then((_) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(homeLaunchGateProvider.notifier).markMenuReady();
      });
    });
  }

  void _onSourceChanged(String source) {
    if (_selectedSource == source) return;
    setState(() {
      _selectedSource = source;
      _visibleFeedCount = _feedPageSize;
      if (source == 'liked') {
        ref.read(likedTracksProvider.notifier).refresh();
        return;
      }
      final musicService = ref.read(musicServiceProvider);
      _trendingFuture = musicService.getTrending(source: _selectedSource);
      _recommendedFuture = musicService.getRecommendations(source: _selectedSource);
    });
  }

  Widget _buildAccountMenu() {
    return Consumer(builder: (context, ref, _) {
      final user = ref.watch(authUserProvider);
      final display = (user?.displayName.isNotEmpty == true)
          ? user!.displayName
          : (user?.username ?? 'Пользователь');
      final initial = display.isNotEmpty ? display[0].toUpperCase() : '?';

      return PopupMenuButton<String>(
        tooltip: 'Аккаунт',
        offset: const Offset(0, 44),
        color: const Color(0xFF18181F),
        elevation: 16,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
        icon: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 1,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            initial,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        itemBuilder: (_) => <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
            enabled: false,
            height: 48,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  display,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (user?.email.isNotEmpty == true)
                  Text(
                    user!.email,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const PopupMenuDivider(height: 8),
          const PopupMenuItem<String>(
            value: 'profile',
            child: Row(
              children: [
                Icon(Icons.person_outline_rounded, size: 18, color: Colors.white70),
                SizedBox(width: 10),
                Text('Профиль', style: TextStyle(color: Colors.white, fontSize: 13)),
              ],
            ),
          ),
          const PopupMenuItem<String>(
            value: 'tastes',
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 18, color: Colors.white70),
                SizedBox(width: 10),
                Text('Музыкальные вкусы', style: TextStyle(color: Colors.white, fontSize: 13)),
              ],
            ),
          ),
          const PopupMenuItem<String>(
            value: 'settings',
            child: Row(
              children: [
                Icon(Icons.settings_outlined, size: 18, color: Colors.white70),
                SizedBox(width: 10),
                Text('Настройки', style: TextStyle(color: Colors.white, fontSize: 13)),
              ],
            ),
          ),
          const PopupMenuDivider(height: 8),
          const PopupMenuItem<String>(
            value: 'logout',
            child: Row(
              children: [
                Icon(Icons.logout_rounded, size: 18, color: Colors.redAccent),
                SizedBox(width: 10),
                Text('Выйти', style: TextStyle(color: Colors.redAccent, fontSize: 13)),
              ],
            ),
          ),
        ],
        onSelected: (v) {
          if (v == 'profile') {
            context.go('/profile');
          } else if (v == 'tastes') {
            _openPreferencesEditor();
          } else if (v == 'settings') {
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(builder: (_) => const ProfileSettingsPage()),
            );
          } else if (v == 'logout') {
            ref.read(authServiceProvider).logout();
            ref.read(needsTasteOnboardingProvider.notifier).state = false;
            ref.read(authUserProvider.notifier).state = null;
            context.go('/login');
          }
        },
      );
    });
  }

  Widget _buildSearchField() {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 42,
            child: TextField(
              controller: _searchCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              textInputAction: TextInputAction.search,
              onSubmitted: _runSearch,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Треки, артисты или ссылка VK',
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.38),
                  fontSize: 13,
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 19,
                  color: Colors.white.withValues(alpha: 0.5),
                ),
                suffixIcon: _searchLoading
                    ? const Padding(
                        padding: EdgeInsets.all(11),
                        child: SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white70,
                          ),
                        ),
                      )
                    : (_searchCtrl.text.isNotEmpty || _isSearchMode)
                        ? IconButton(
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: Colors.white.withValues(alpha: 0.55),
                            ),
                            tooltip: 'Очистить поиск',
                            onPressed: _clearSearch,
                          )
                        : null,
                filled: true,
                isDense: true,
                fillColor: Colors.white.withValues(alpha: 0.07),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(
                    color: Colors.white.withValues(alpha: 0.22),
                    width: 1,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              color: _filters.activeCount > 0
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.07),
              shape: const CircleBorder(),
              child: InkWell(
                onTap: _openSearchFilterSheet,
                customBorder: const CircleBorder(),
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Icon(
                    Icons.tune_rounded,
                    size: 19,
                    color: _filters.activeCount > 0
                        ? const Color(0xFF0A0A0D)
                        : Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ),
            ),
            if (_filters.activeCount > 0)
              Positioned(
                right: 0,
                top: 0,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: Color(0xFF1ED760),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${_filters.activeCount}',
                    style: const TextStyle(
                      fontSize: 9,
                      color: Color(0xFF0A0A0D),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildSectionHeader({
    required String title,
    String? actionLabel,
    VoidCallback? onAction,
    String? meta,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 26, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
                if (meta != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    meta,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.4),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white.withValues(alpha: 0.58),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                actionLabel,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(pendingSharedSearchProvider, (prev, next) {
      if (next != null && next.trim().isNotEmpty && mounted) {
        final q = next.trim();
        ref.read(pendingSharedSearchProvider.notifier).state = null;
        _searchCtrl.text = q;
        _runSearch(q);
      }
    });
    ref.listen<bool>(needsTasteOnboardingProvider, (prev, next) {
      if (prev == true && next == false && mounted) {
        setState(() {
          _forYouFuture = _fetchForYou();
        });
      }
    });
    ref.listen<int>(musicPreferencesRevisionProvider, (prev, next) {
      if (prev != next && mounted) {
        setState(() {
          _forYouFuture = _fetchForYou();
        });
      }
    });

    final user = ref.watch(authUserProvider);
    final searchHistory = ref.watch(searchHistoryProvider);
    final isCompact = ref.watch(compactListsProvider);
    final rowExtent = isCompact ? 54.0 : 64.0;
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final name = user?.effectiveName ?? '';
    final greetingText = name.isNotEmpty ? '${_greeting()}, $name' : _greeting();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Изолированный фон-подсветка: при смене трека не перестраивает весь список треков
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 280,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: _HomeAmbientTopGlow(),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
          child: RefreshIndicator(
            color: Colors.white,
            backgroundColor: const Color(0xFF18181F),
            onRefresh: () async {
              setState(_loadData);
            },
            child: CustomScrollView(
              slivers: [
                // Единый editorial header: приветствие + поиск + аккаунт
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      isWide ? 18 : 12,
                      16,
                      isWide ? 16 : 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isWide)
                          Row(
                            children: [
                              Expanded(
                                child: _LivingGreetingText(
                                  text: greetingText,
                                  fontSize: 26,
                                  letterSpacing: -0.7,
                                ),
                              ),
                              const SizedBox(width: 20),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 360),
                                child: _buildSearchField(),
                              ),
                              const SizedBox(width: 10),
                              _buildAccountMenu(),
                            ],
                          )
                        else ...[
                          Row(
                            children: [
                              Expanded(
                                child: _LivingGreetingText(
                                  text: greetingText,
                                  fontSize: 22,
                                  letterSpacing: -0.6,
                                ),
                              ),
                              _buildAccountMenu(),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _buildSearchField(),
                        ],
                        if (!_isSearchMode && searchHistory.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: SearchHistorySection(
                              history: searchHistory,
                              compact: true,
                              initiallyExpanded: false,
                              onSelect: (q) {
                                _searchCtrl.text = q;
                                _runSearch(q);
                              },
                              onRemove: (q) => ref
                                  .read(searchHistoryProvider.notifier)
                                  .removeQuery(q),
                              onClearAll: () {
                                ref
                                    .read(searchHistoryProvider.notifier)
                                    .clearAll();
                                AppToast.show(context, 'История поиска очищена');
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                if (_isSearchMode) ...[
                  SliverToBoxAdapter(
                    child: _buildSectionHeader(
                      title: _searchLoading ? 'Поиск...' : 'Результаты',
                      meta: _searchLoading
                          ? null
                          : '${_searchResults?.length ?? 0}',
                      actionLabel: 'К ленте',
                      onAction: _clearSearch,
                    ),
                  ),
                  if (_searchLoading)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: HomeVerticalFeedSkeleton(count: 6),
                      ),
                    )
                  else if (_searchError != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Column(
                            children: [
                              Text(
                                _searchError!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.redAccent,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextButton(
                                onPressed: () => _runSearch(_searchCtrl.text),
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xFF0A0A0D),
                                  backgroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                                child: const Text(
                                  'Повторить',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (_searchResults != null && _searchResults!.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding:
                            EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                        child: Center(
                          child: Text(
                            'Ничего не найдено. Попробуйте другой запрос или сбросьте фильтры.',
                            textAlign: TextAlign.center,
                            style:
                                TextStyle(color: Colors.white54, fontSize: 13),
                          ),
                        ),
                      ),
                    )
                  else if (_searchResults != null)
                    SliverFixedExtentList(
                      itemExtent: rowExtent,
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _TrackTile(
                          track: _searchResults![index],
                          queue: _searchResults!,
                        ),
                        childCount: _searchResults!.length,
                      ),
                    ),
                ] else ...[
                  // Чистые фильтры-чипы источников
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: _StreamingSourceSelector(
                        selectedSource: _selectedSource,
                        onSourceChanged: _onSourceChanged,
                      ),
                    ),
                  ),

                  // Hero «Моя Волна» + быстрые плейлисты (только на вкладке «Все»)
                  if (_selectedSource == 'all')
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: HomeWaveHeroSection(
                          onStartWave: _startWave,
                          onMoodTap: (q) {
                            _searchCtrl.text = q;
                            _runSearch(q);
                          },
                          onOpenLiked: () => _onSourceChanged('liked'),
                          onOpenTastes: _openPreferencesEditor,
                        ),
                      ),
                    ),

                  if (_selectedSource == 'liked') ...[
                    SliverToBoxAdapter(
                      child: Consumer(
                        builder: (ctx, cRef, _) {
                          final likedState = cRef.watch(likedTracksProvider);
                          return _buildSectionHeader(
                            title: 'Любимые треки',
                            meta: '${likedState.tracks.length}',
                          );
                        },
                      ),
                    ),
                    Consumer(
                      builder: (ctx, cRef, _) {
                        final likedTracks =
                            cRef.watch(likedTracksProvider).tracks;
                        if (likedTracks.isEmpty) {
                          return const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 56,
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.favorite_border_rounded,
                                    color: Colors.white24,
                                    size: 44,
                                  ),
                                  SizedBox(height: 12),
                                  Text(
                                    'Пока нет любимых треков',
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(height: 6),
                                  Text(
                                    'Отметьте сердечком любой трек в ленте или плеере',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white38,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }
                        return SliverFixedExtentList(
                          itemExtent: rowExtent,
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _TrackTile(
                              track: likedTracks[index],
                              queue: likedTracks,
                            ),
                            childCount: likedTracks.length,
                          ),
                        );
                      },
                    ),
                  ] else ...[
                    if (_selectedSource == 'all') ...[
                      SliverToBoxAdapter(
                        child: Consumer(
                          builder: (context, cRef, _) {
                            final likedCount = cRef.watch(likedTracksProvider).tracks.length;
                            final hasPlayedNow = cRef.watch(
                              playerProvider.select((s) => s.currentTrack != null),
                            );
                            final isNewListener =
                                _userPrefs.isEmpty && likedCount == 0 && !hasPlayedNow;

                            if (isNewListener) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                                child: Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Color(0xFF171724),
                                        Color(0xFF11111A),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.08),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            width: 40,
                                            height: 40,
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(alpha: 0.08),
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            child: const Icon(
                                              Icons.auto_awesome_rounded,
                                              color: Colors.white,
                                              size: 20,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          const Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Ни одного трека не прослушано',
                                                  style: TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 15.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                SizedBox(height: 2),
                                                Text(
                                                  'Раздел «Для вас» откроется в реальном времени',
                                                  style: TextStyle(
                                                    color: Colors.white54,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 12),
                                      const Text(
                                        'Включите любой трек из подборки ниже или лайкните то, что зацепит — и мы мгновенно соберём персональную ленту именно под ваш вкус.',
                                        style: TextStyle(
                                          color: Colors.white60,
                                          fontSize: 12.5,
                                          height: 1.4,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          ElevatedButton.icon(
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: Colors.white,
                                              foregroundColor: Colors.black,
                                              elevation: 0,
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 16,
                                                vertical: 10,
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(12),
                                              ),
                                            ),
                                            onPressed: _startWave,
                                            icon: const Icon(Icons.play_arrow_rounded, size: 18),
                                            label: const Text(
                                              'Включить первый трек',
                                              style: TextStyle(fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                          OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                              backgroundColor: const Color(0xFF1A1A26),
                                              foregroundColor: Colors.white,
                                              side: BorderSide(
                                                color: Colors.white.withValues(alpha: 0.12),
                                              ),
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 14,
                                                vertical: 10,
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(12),
                                              ),
                                            ),
                                            onPressed: _openPreferencesEditor,
                                            icon: const Icon(Icons.tune_rounded, size: 16),
                                            label: const Text('Настроить вкусы'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildSectionHeader(
                                  title: 'Для вас',
                                  actionLabel: _userPrefs.isEmpty
                                      ? 'Настроить вкусы'
                                      : 'Изменить вкусы',
                                  onAction: _openPreferencesEditor,
                                ),
                                FutureBuilder<List<Track>>(
                                  future: _forYouFuture,
                                  builder: (context, snap) {
                                    if (snap.connectionState ==
                                        ConnectionState.waiting) {
                                      return const HomeHorizontalFeedSkeleton();
                                    }
                                    if (snap.hasData && snap.data!.isNotEmpty) {
                                      return _HorizontalTrackList(tracks: snap.data!);
                                    }
                                    if (snap.hasError) {
                                      return const SizedBox.shrink();
                                    }
                                    return const HomeHorizontalFeedSkeleton();
                                  },
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],

                    // Тренды
                    SliverToBoxAdapter(
                      child: _buildSectionHeader(
                        title: 'В тренде',
                        meta: _selectedSource == 'all'
                            ? null
                            : _selectedSource == 'vk'
                                ? 'VK Музыка'
                                : _selectedSource == 'spotify'
                                    ? 'Spotify'
                                    : _selectedSource == 'soundcloud'
                                        ? 'SoundCloud'
                                        : 'YouTube Music',
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: FutureBuilder<List<Track>>(
                        future: _trendingFuture,
                        builder: (context, snap) {
                          if (snap.hasData && snap.data!.isNotEmpty) {
                            return _HorizontalTrackList(tracks: snap.data!);
                          }
                          if (snap.hasError ||
                              (snap.hasData && snap.data!.isEmpty)) {
                            return _RetryTracksWidget(
                              onRetry: () => setState(_loadData),
                            );
                          }
                          return const HomeHorizontalFeedSkeleton();
                        },
                      ),
                    ),

                    if (_selectedSource == 'all') ...[
                      SliverToBoxAdapter(
                        child: _buildSectionHeader(
                          title: 'VK Музыка',
                          meta: 'Чарт и новинки',
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: FutureBuilder<List<Track>>(
                          future: _vkHitsFuture,
                          builder: (context, snap) {
                            if (snap.hasData && snap.data!.isNotEmpty) {
                              return _HorizontalTrackList(tracks: snap.data!);
                            }
                            return const SizedBox.shrink();
                          },
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSectionHeader(
                          title: 'SoundCloud',
                          meta: 'Phonk & Underground',
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: FutureBuilder<List<Track>>(
                          future: _soundCloudViralFuture,
                          builder: (context, snap) {
                            if (snap.hasData && snap.data!.isNotEmpty) {
                              return _HorizontalTrackList(tracks: snap.data!);
                            }
                            return const SizedBox.shrink();
                          },
                        ),
                      ),
                    ],

                    // Вертикальная лента рекомендаций
                    SliverToBoxAdapter(
                      child: _buildSectionHeader(
                        title: _selectedSource == 'all'
                            ? 'Подборка треков'
                            : _selectedSource == 'vk'
                                ? 'Топ чарт'
                                : _selectedSource == 'spotify'
                                    ? 'Топ чарты'
                                    : _selectedSource == 'soundcloud'
                                        ? 'Трендовое'
                                        : 'Хиты',
                        meta: _selectedSource == 'all' ? 'Микс платформ' : null,
                      ),
                    ),
                    FutureBuilder<List<Track>>(
                      future: _recommendedFuture,
                      builder: (context, snap) {
                        if (snap.hasData && snap.data!.isNotEmpty) {
                          final allTracks = snap.data!;
                          final visibleCount =
                              allTracks.length < _visibleFeedCount
                                  ? allTracks.length
                                  : _visibleFeedCount;
                          final remaining = allTracks.length - visibleCount;

                          return SliverMainAxisGroup(
                            slivers: [
                              SliverFixedExtentList(
                                itemExtent: rowExtent,
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) => RepaintBoundary(
                                    child: _TrackTile(
                                      track: allTracks[index],
                                      queue: allTracks,
                                    ),
                                  ),
                                  childCount: visibleCount,
                                ),
                              ),
                              if (remaining > 0)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 16, 16, 8),
                                    child: Center(
                                      child: TextButton(
                                        onPressed: () {
                                          setState(() {
                                            _visibleFeedCount += _feedPageSize;
                                          });
                                        },
                                        style: TextButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          backgroundColor: Colors.white
                                              .withValues(alpha: 0.08),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 24,
                                            vertical: 12,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                        ),
                                        child: Text(
                                          'Показать ещё ($remaining)',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        }
                        if (snap.hasError ||
                            (snap.hasData && snap.data!.isEmpty)) {
                          return SliverToBoxAdapter(
                            child: _RetryTracksWidget(
                              onRetry: () => setState(_loadData),
                            ),
                          );
                        }
                        return const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: HomeVerticalFeedSkeleton(count: 6),
                          ),
                        );
                      },
                    ),
                  ],
                ],

                const SliverToBoxAdapter(child: SizedBox(height: 64)),
              ],
            ),
          ),
          ),
        ],
      ),
    );
  }
}

class _LivingGreetingText extends ConsumerStatefulWidget {
  final String text;
  final double fontSize;
  final double letterSpacing;

  const _LivingGreetingText({
    required this.text,
    required this.fontSize,
    required this.letterSpacing,
  });

  @override
  ConsumerState<_LivingGreetingText> createState() => _LivingGreetingTextState();
}

class _LivingGreetingTextState extends ConsumerState<_LivingGreetingText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    
    final accent = ref.watch(currentTrackAccentProvider);
    final softAccent = Color.lerp(Colors.white, accent, 0.35) ?? Colors.white;
    final mutedWhite = Colors.white.withValues(alpha: 0.72);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final slide = _controller.value * 2.4 - 1.2;
          return ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (bounds) => LinearGradient(
              begin: Alignment(slide - 0.85, -0.2),
              end: Alignment(slide + 0.85, 0.2),
              colors: [
                mutedWhite,
                Colors.white,
                softAccent,
                Colors.white,
                mutedWhite,
              ],
              stops: const [0.0, 0.32, 0.5, 0.68, 1.0],
            ).createShader(bounds),
            child: child,
          );
        },
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontSize: widget.fontSize,
            fontWeight: FontWeight.w800,
            letterSpacing: widget.letterSpacing,
          ),
        ),
      ),
    );
  }
}

class _HomeAmbientTopGlow extends ConsumerWidget {
  const _HomeAmbientTopGlow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(currentTrackAccentProvider);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.72, 1.0],
          colors: [
            accent.withValues(alpha: 0.12),
            accent.withValues(alpha: 0.025),
            Colors.transparent,
          ],
        ),
      ),
    );
  }
}
