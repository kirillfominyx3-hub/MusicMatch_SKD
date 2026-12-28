import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/presentation/app_toast.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/music_preferences_service.dart';

/// Экран / оверлей выбора предпочтительных жанров и исполнителей
/// (при первой регистрации поверх загруженной главной страницы и в настройках).
class MusicPreferencesScreen extends ConsumerStatefulWidget {
  final bool isOnboarding;
  final bool asOverlayCard;
  final VoidCallback? onCompleted;

  const MusicPreferencesScreen({
    super.key,
    this.isOnboarding = true,
    this.asOverlayCard = false,
    this.onCompleted,
  });

  @override
  ConsumerState<MusicPreferencesScreen> createState() =>
      _MusicPreferencesScreenState();
}

class _MusicPreferencesScreenState
    extends ConsumerState<MusicPreferencesScreen>
    with SingleTickerProviderStateMixin {
  final _customArtistCtrl = TextEditingController();
  final Set<String> _selectedGenres = {};
  final Set<String> _selectedArtists = {};
  String _artistQuery = '';
  bool _loadingRemote = false;
  bool _userModified = false;
  bool _saving = false;
  bool _exiting = false;

  late final AnimationController _entryCtrl;

  @override
  void initState() {
    super.initState();
    _entryCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
      reverseDuration: const Duration(milliseconds: 240),
    )..forward();
    _customArtistCtrl.addListener(_onArtistQueryChanged);
    _loadInitial();
  }

  void _onArtistQueryChanged() {
    final next = _customArtistCtrl.text.trim();
    if (next != _artistQuery && mounted) {
      setState(() => _artistQuery = next);
    }
  }

  Future<void> _loadInitial() async {
    final user = ref.read(authUserProvider);
    if (user == null) return;
    final svc = ref.read(musicPreferencesServiceProvider);
    final local = svc.loadLocal(user.userId);
    if (local.isNotEmpty) {
      setState(() {
        _selectedGenres.addAll(local.genres);
        _selectedArtists.addAll(local.artists);
      });
    } else if (mounted) {
      setState(() => _loadingRemote = true);
    }

    try {
      final remote = await svc.fetchPreferences(
        userId: user.userId,
        token: user.token,
      );
      if (!mounted || _userModified) return;
      if (remote.isNotEmpty) {
        setState(() {
          _selectedGenres
            ..clear()
            ..addAll(remote.genres);
          _selectedArtists
            ..clear()
            ..addAll(remote.artists);
        });
      }
    } finally {
      if (mounted && _loadingRemote) {
        setState(() => _loadingRemote = false);
      }
    }
  }

  @override
  void dispose() {
    _customArtistCtrl.removeListener(_onArtistQueryChanged);
    _entryCtrl.dispose();
    _customArtistCtrl.dispose();
    super.dispose();
  }

  String? _findSuggestionIgnoreCase(String value) {
    final lower = value.toLowerCase();
    for (final suggestion in preferredArtistSuggestions) {
      if (suggestion.toLowerCase() == lower) return suggestion;
    }
    return null;
  }

  bool _containsIgnoreCase(Iterable<String> items, String value) {
    final lower = value.toLowerCase();
    return items.any((item) => item.toLowerCase() == lower);
  }

  void _toggleGenre(String genre) {
    setState(() {
      _userModified = true;
      if (_selectedGenres.contains(genre)) {
        _selectedGenres.remove(genre);
      } else {
        if (_selectedGenres.length >= maxPreferredGenres) {
          AppToast.show(
            context,
            'Можно выбрать до $maxPreferredGenres жанров',
            type: AppToastType.info,
          );
          return;
        }
        _selectedGenres.add(genre);
      }
    });
  }

  void _toggleArtist(String artist) {
    setState(() {
      _userModified = true;
      final existing = _selectedArtists.cast<String?>().firstWhere(
            (a) => a != null && a.toLowerCase() == artist.toLowerCase(),
            orElse: () => null,
          );
      if (existing != null) {
        _selectedArtists.remove(existing);
      } else {
        if (_selectedArtists.length >= maxPreferredArtists) {
          AppToast.show(
            context,
            'Можно выбрать до $maxPreferredArtists исполнителей',
            type: AppToastType.info,
          );
          return;
        }
        _selectedArtists.add(artist);
      }
    });
  }

  bool _addCustomArtist({bool showFeedback = true}) {
    final raw = _customArtistCtrl.text.trim();
    if (raw.isEmpty) return false;

    final canonical = _findSuggestionIgnoreCase(raw) ?? raw;
    if (_containsIgnoreCase(_selectedArtists, canonical)) {
      _customArtistCtrl.clear();
      if (showFeedback) {
        AppToast.show(
          context,
          '«$canonical» уже добавлен',
          type: AppToastType.info,
        );
      }
      return false;
    }

    if (_selectedArtists.length >= maxPreferredArtists) {
      if (showFeedback) {
        AppToast.show(
          context,
          'Можно выбрать до $maxPreferredArtists исполнителей',
          type: AppToastType.info,
        );
      }
      return false;
    }

    setState(() {
      _userModified = true;
      _selectedArtists.add(canonical);
      _customArtistCtrl.clear();
      _artistQuery = '';
    });
    return true;
  }

  void _clearAll() {
    setState(() {
      _userModified = true;
      _selectedGenres.clear();
      _selectedArtists.clear();
      _customArtistCtrl.clear();
      _artistQuery = '';
    });
  }

  Future<void> _finishOnboardingSmoothly({required bool saved}) async {
    if (!mounted) return;
    if (widget.asOverlayCard) {
      setState(() => _exiting = true);
      await _entryCtrl.reverse();
      if (!mounted) return;
      ref.read(needsTasteOnboardingProvider.notifier).state = false;
      widget.onCompleted?.call();
      return;
    }

    if (widget.isOnboarding) {
      ref.read(needsTasteOnboardingProvider.notifier).state = false;
      context.go('/home');
    } else {
      Navigator.of(context).pop(saved);
    }
  }

  Future<void> _save() async {
    if (_saving || _exiting) return;
    // Автоматически добавляем введённого, но не подтверждённого кнопкой исполнителя.
    if (_customArtistCtrl.text.trim().isNotEmpty) {
      _addCustomArtist(showFeedback: false);
    }

    if (widget.isOnboarding &&
        _selectedGenres.isEmpty &&
        _selectedArtists.isEmpty) {
      AppToast.show(
        context,
        'Выберите хотя бы один жанр или исполнителя',
        type: AppToastType.info,
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final user = ref.read(authUserProvider);
      UserMusicPreferences? savedPrefs;
      if (user != null) {
        savedPrefs =
            await ref.read(musicPreferencesServiceProvider).savePreferences(
                  userId: user.userId,
                  token: user.token,
                  genres: _selectedGenres.toList(),
                  artists: _selectedArtists.toList(),
                );
        ref.read(musicPreferencesRevisionProvider.notifier).state++;
      }
      if (!mounted) return;
      if (_selectedGenres.isEmpty && _selectedArtists.isEmpty) {
        AppToast.show(
          context,
          'Предпочтения сброшены',
          type: AppToastType.info,
        );
      } else if (savedPrefs != null && !savedPrefs.syncedWithServer) {
        AppToast.show(
          context,
          'Сохранено на устройстве (нет связи с сервером)',
          type: AppToastType.info,
        );
      } else {
        AppToast.success(context, 'Предпочтения сохранены! Подбираем музыку');
      }
      await _finishOnboardingSmoothly(saved: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _skip() async {
    if (_saving || _exiting) return;
    final user = ref.read(authUserProvider);
    if (user != null) {
      ref.read(musicPreferencesServiceProvider).markSkipped(user.userId);
    }
    await _finishOnboardingSmoothly(saved: false);
  }

  @override
  Widget build(BuildContext context) {
    final customArtists = _selectedArtists
        .where((a) => _findSuggestionIgnoreCase(a) == null)
        .toList();
    final totalSelected = _selectedGenres.length + _selectedArtists.length;
    final hasSelection = totalSelected > 0;

    if (widget.asOverlayCard) {
      final screenH = MediaQuery.sizeOf(context).height;
      final keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;
      final maxCardHeight = (screenH - 40 - keyboardBottom).clamp(320.0, 820.0);
      final cardContent = _buildOverlayCardContainer(
        customArtists: customArtists,
        totalSelected: totalSelected,
        maxHeight: maxCardHeight,
      );
      return IgnorePointer(
        ignoring: _exiting,
        child: AnimatedBuilder(
          animation: _entryCtrl,
          builder: (context, child) {
            final t = Curves.easeOutCubic.transform(_entryCtrl.value);
            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.76 * t),
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      16 + keyboardBottom,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: Opacity(
                          opacity: t.clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, (1 - t) * 26),
                            child: Transform.scale(
                              scale: 0.95 + 0.05 * t,
                              child: child,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
          child: cardContent,
        ),
      );
    }

    final isWide = MediaQuery.sizeOf(context).width >= 640;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      extendBodyBehindAppBar: false,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0D),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: !widget.isOnboarding,
        title: Text(
          widget.isOnboarding ? 'Музыкальные вкусы' : 'Мои предпочтения',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (widget.isOnboarding)
            TextButton(
              onPressed: _saving ? null : _skip,
              child: const Text(
                'Пропустить',
                style: TextStyle(color: Colors.white60, fontSize: 13),
              ),
            )
          else if (hasSelection)
            TextButton.icon(
              onPressed: _saving ? null : _clearAll,
              icon: const Icon(
                Icons.restart_alt_rounded,
                size: 16,
                color: Colors.white54,
              ),
              label: const Text(
                'Сбросить',
                style: TextStyle(color: Colors.white60, fontSize: 13),
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  isWide ? 28 : 16,
                  10,
                  isWide ? 28 : 16,
                  24,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: AnimatedBuilder(
                      animation: _entryCtrl,
                      builder: (_, child) {
                        final t =
                            Curves.easeOutCubic.transform(_entryCtrl.value);
                        return Opacity(
                          opacity: t.clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, (1 - t) * 18),
                            child: child,
                          ),
                        );
                      },
                      child: _buildPreferenceCard(
                        customArtists: customArtists,
                        totalSelected: totalSelected,
                        includeInlineAction: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _buildStickyActionDock(totalSelected),
          ],
        ),
      ),
    );
  }

  Widget _staggerSection({
    required double begin,
    required double end,
    required Widget child,
  }) {
    final curve = CurvedAnimation(
      parent: _entryCtrl,
      curve: Interval(begin, end, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.0, 1.0, curve: Curves.easeInCubic),
    );
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.04),
          end: Offset.zero,
        ).animate(curve),
        child: child,
      ),
    );
  }

  Widget _buildOverlayCardContainer({
    required List<String> customArtists,
    required int totalSelected,
    required double maxHeight,
  }) {
    final isWide = MediaQuery.sizeOf(context).width >= 600;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF121217),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.08),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.50),
              blurRadius: 32,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    isWide ? 24 : 18,
                    isWide ? 22 : 18,
                    isWide ? 24 : 18,
                    16,
                  ),
                  child: _buildPreferenceSections(
                    customArtists: customArtists,
                    totalSelected: totalSelected,
                  ),
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(
                  isWide ? 24 : 18,
                  12,
                  isWide ? 24 : 18,
                  12,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF0E0E13),
                  border: Border(
                    top: BorderSide(
                      color: Colors.white.withValues(alpha: 0.07),
                    ),
                  ),
                ),
                child: _buildActionButtons(totalSelected),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreferenceCard({
    required List<String> customArtists,
    required int totalSelected,
    required bool includeInlineAction,
  }) {
    final isWide = MediaQuery.sizeOf(context).width >= 600;
    return Container(
      padding: EdgeInsets.all(isWide ? 26 : 18),
      decoration: BoxDecoration(
        color: const Color(0xFF121217),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
          width: 1,
        ),
      ),
      child: _buildPreferenceSections(
        customArtists: customArtists,
        totalSelected: totalSelected,
        includeInlineAction: includeInlineAction,
      ),
    );
  }

  Widget _buildPreferenceSections({
    required List<String> customArtists,
    required int totalSelected,
    bool includeInlineAction = false,
  }) {
    final queryLower = _artistQuery.toLowerCase();
    final filteredSuggestions = queryLower.isEmpty
        ? preferredArtistSuggestions
        : preferredArtistSuggestions
            .where((a) => a.toLowerCase().contains(queryLower))
            .toList();

    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _staggerSection(
            begin: 0.04,
            end: 0.45,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1B1B22),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: const Icon(
                        Icons.auto_awesome_rounded,
                        color: Colors.white,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.isOnboarding
                                ? 'Какая музыка вам по душе?'
                                : 'Настройте свой вкус',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Подберём персональные треки и радио в ленте «Для вас»',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.62),
                              fontSize: 13,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_loadingRemote)
                      const Padding(
                        padding: EdgeInsets.only(top: 10, left: 6),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white70,
                          ),
                        ),
                      )
                    else if (widget.asOverlayCard && widget.isOnboarding)
                      IconButton(
                        tooltip: 'Пропустить',
                        onPressed: _saving ? null : _skip,
                        icon: Icon(
                          Icons.close_rounded,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                _TasteReadinessBar(totalSelected: totalSelected),
              ],
            ),
          ),
          const SizedBox(height: 22),
          // Секция жанров — цветные тактильные карточки в стиле Spotify / Яндекс Музыки
          _staggerSection(
            begin: 0.16,
            end: 0.65,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SectionHeaderRow(
                  icon: Icons.album_rounded,
                  title: 'Любимые жанры',
                  count: _selectedGenres.length,
                  accent: Colors.white,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 9,
                  runSpacing: 9,
                  children: [
                    for (final genre in {
                      ...preferredGenreOptions,
                      ..._selectedGenres,
                    })
                      _GenreColorTile(
                        label: genre,
                        selected: _selectedGenres.contains(genre),
                        palette: _genrePalette(genre),
                        onTap: () => _toggleGenre(genre),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          // Секция исполнителей — аватары-диски в стиле Spotify / Apple Music + живой поиск
          _staggerSection(
            begin: 0.28,
            end: 0.84,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SectionHeaderRow(
                  icon: Icons.mic_external_on_rounded,
                  title: 'Любимые исполнители',
                  count: _selectedArtists.length,
                  accent: Colors.white,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customArtistCtrl,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                        ),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _addCustomArtist(),
                        decoration: InputDecoration(
                          hintText: 'Найти или добавить исполнителя...',
                          hintStyle: const TextStyle(
                            color: Colors.white38,
                            fontSize: 13,
                          ),
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 18,
                            color: Colors.white38,
                          ),
                          suffixIcon: _artistQuery.isNotEmpty
                              ? IconButton(
                                  tooltip: 'Очистить',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: Colors.white54,
                                  ),
                                  onPressed: () {
                                    _customArtistCtrl.clear();
                                    setState(() => _artistQuery = '');
                                  },
                                )
                              : null,
                          isDense: true,
                          filled: true,
                          fillColor: const Color(0xFF0C0C10),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 12,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: Colors.white.withValues(alpha: 0.10),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: Colors.white.withValues(alpha: 0.42),
                              width: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        onPressed: _addCustomArtist,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Добавить',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 9,
                  runSpacing: 9,
                  children: [
                    for (final artist in customArtists)
                      _ArtistDiscChip(
                        label: artist,
                        selected: true,
                        removable: true,
                        onTap: () => _toggleArtist(artist),
                      ),
                    for (final artist in filteredSuggestions)
                      _ArtistDiscChip(
                        label: artist,
                        selected: _containsIgnoreCase(_selectedArtists, artist),
                        onTap: () => _toggleArtist(artist),
                      ),
                  ],
                ),
                if (filteredSuggestions.isEmpty && _artistQuery.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Нажмите «Добавить», чтобы сохранить «$_artistQuery» в любимых исполнителей',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.5),
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (includeInlineAction) ...[
            const SizedBox(height: 24),
            _staggerSection(
              begin: 0.42,
              end: 1.0,
              child: _buildActionButtons(totalSelected),
            ),
          ],
        ],
      );
  }

  Widget _buildStickyActionDock(int totalSelected) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0D),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: _buildActionButtons(totalSelected),
        ),
      ),
    );
  }

  Widget _buildActionButtons(int totalSelected) {
    final buttonText = widget.isOnboarding
        ? 'Сохранить и слушать'
        : totalSelected > 0
            ? 'Сохранить предпочтения · $totalSelected'
            : 'Сохранить предпочтения';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: _saving ? null : _save,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF0A0A0D),
              disabledBackgroundColor: Colors.white24,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
            ),
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF0A0A0D),
                    ),
                  )
                : Text(
                    buttonText,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.1,
                    ),
                  ),
          ),
        ),
        if (widget.isOnboarding) ...[
          const SizedBox(height: 6),
          Center(
            child: TextButton(
              onPressed: _saving ? null : _skip,
              child: const Text(
                'Пропустить пока — настрою позже',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 12.5,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _TasteReadinessBar extends StatelessWidget {
  final int totalSelected;

  const _TasteReadinessBar({required this.totalSelected});

  @override
  Widget build(BuildContext context) {
    final progress = (totalSelected / 3.0).clamp(0.0, 1.0);
    final ready = totalSelected >= 3;
    final label = ready
        ? 'Отличный набор — рекомендации готовы!'
        : totalSelected == 0
            ? 'Выберите от 3 вкусов для точной ленты'
            : 'Ещё ${3 - totalSelected} — и лента станет максимально точной';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF0D0D12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: ready
              ? const Color(0xFF10B981).withValues(alpha: 0.30)
              : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ready ? Icons.check_circle_rounded : Icons.tune_rounded,
                size: 15,
                color: ready ? const Color(0xFF34D399) : Colors.white60,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: Align(
                    key: ValueKey(label),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: ready
                            ? Colors.white.withValues(alpha: 0.88)
                            : Colors.white.withValues(alpha: 0.62),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
              Text(
                '$totalSelected',
                style: TextStyle(
                  color: ready
                      ? const Color(0xFF34D399)
                      : Colors.white.withValues(alpha: 0.55),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: SizedBox(
              height: 4,
              child: Stack(
                children: [
                  Container(color: Colors.white.withValues(alpha: 0.08)),
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: progress),
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutCubic,
                    builder: (_, value, __) => FractionallySizedBox(
                      widthFactor: value,
                      child: Container(
                        color: ready
                            ? const Color(0xFF34D399)
                            : Colors.white.withValues(alpha: 0.80),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeaderRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final int count;
  final Color accent;

  const _SectionHeaderRow({
    required this.icon,
    required this.title,
    required this.count,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: accent),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: count > 0 ? 0.16 : 0.08),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: accent.withValues(alpha: count > 0 ? 0.42 : 0.18),
            ),
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: ScaleTransition(scale: anim, child: child),
            ),
            child: Text(
              'Выбрано: $count',
              key: ValueKey(count),
              style: TextStyle(
                color: count > 0 ? accent : Colors.white54,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Цветная тактильная карточка жанра с уникальной палитрой и пружинной анимацией.
class _GenreColorTile extends StatefulWidget {
  final String label;
  final bool selected;
  final List<Color> palette;
  final VoidCallback onTap;

  const _GenreColorTile({
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  @override
  State<_GenreColorTile> createState() => _GenreColorTileState();
}

class _GenreColorTileState extends State<_GenreColorTile> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.selected;
    final c1 = widget.palette[0];

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.93 : (s ? 1.03 : (_hovered ? 1.02 : 1.0)),
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutBack,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: BoxDecoration(
              color: s
                  ? Colors.white
                  : (_hovered
                      ? const Color(0xFF1E1E26)
                      : const Color(0xFF16161C)),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: s
                    ? Colors.white
                    : Colors.white.withValues(alpha: _hovered ? 0.18 : 0.08),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!s) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: c1.withValues(alpha: 0.85),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    color: s
                        ? const Color(0xFF0A0A0D)
                        : Colors.white.withValues(alpha: 0.88),
                    fontSize: 13,
                    fontWeight: s ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: s
                      ? Container(
                          margin: const EdgeInsets.only(left: 7),
                          width: 16,
                          height: 16,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF0A0A0D),
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 11,
                            color: Colors.white,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Чип исполнителя с круглым аватаром-монограммой в стиле Spotify / Apple Music.
class _ArtistDiscChip extends StatefulWidget {
  final String label;
  final bool selected;
  final bool removable;
  final VoidCallback onTap;

  const _ArtistDiscChip({
    required this.label,
    required this.selected,
    this.removable = false,
    required this.onTap,
  });

  @override
  State<_ArtistDiscChip> createState() => _ArtistDiscChipState();
}

class _ArtistDiscChipState extends State<_ArtistDiscChip> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.selected;
    final palette = _artistPalette(widget.label);
    final initials = _artistInitials(widget.label);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.93 : (s ? 1.03 : (_hovered ? 1.02 : 1.0)),
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutBack,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.fromLTRB(6, 5, 13, 5),
            decoration: BoxDecoration(
              color: s
                  ? Colors.white.withValues(alpha: 0.12)
                  : (_hovered
                      ? const Color(0xFF1E1E26)
                      : const Color(0xFF16161C)),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: s
                    ? Colors.white.withValues(alpha: 0.72)
                    : Colors.white.withValues(alpha: _hovered ? 0.20 : 0.08),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: s ? Colors.white : palette[0].withValues(alpha: 0.24),
                    border: s
                        ? null
                        : Border.all(
                            color: palette[0].withValues(alpha: 0.40),
                            width: 1,
                          ),
                  ),
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      transitionBuilder: (child, anim) => ScaleTransition(
                        scale: anim,
                        child: FadeTransition(opacity: anim, child: child),
                      ),
                      child: s
                          ? const Icon(
                              Icons.check_rounded,
                              key: ValueKey('check'),
                              size: 15,
                              color: Color(0xFF0A0A0D),
                            )
                          : Text(
                              initials,
                              key: ValueKey('init_$initials'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  widget.label,
                  style: TextStyle(
                    color: s
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.86),
                    fontSize: 13,
                    fontWeight: s ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (widget.removable) ...[
                  const SizedBox(width: 6),
                  Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: Colors.white.withValues(alpha: 0.78),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

List<Color> _genrePalette(String genre) {
  final lower = stripGenreDecorations(genre).toLowerCase();
  if (lower.contains('фонк')) {
    return const [Color(0xFFFF2E63), Color(0xFF9C27B0)];
  }
  if (lower.contains('инди')) {
    return const [Color(0xFFFF7A18), Color(0xFFE53935)];
  }
  if (lower.contains('электрон')) {
    return const [Color(0xFF00B4DB), Color(0xFF5C27FE)];
  }
  if (lower.contains('хип-хоп')) {
    return const [Color(0xFFF7971E), Color(0xFFB721FF)];
  }
  if (lower.contains('пост-панк')) {
    return const [Color(0xFF536976), Color(0xFF4A2F7A)];
  }
  if (lower.contains('джаз')) {
    return const [Color(0xFFD97706), Color(0xFF9A3412)];
  }
  if (lower.contains('k-pop')) {
    return const [Color(0xFFEC4899), Color(0xFF38BDF8)];
  }
  if (lower.contains('метал')) {
    return const [Color(0xFFDC2626), Color(0xFF3F1D38)];
  }
  if (lower.contains('lo-fi')) {
    return const [Color(0xFF14B8A6), Color(0xFF6366F1)];
  }
  if (lower.contains('техно')) {
    return const [Color(0xFF06B6D4), Color(0xFF2563EB)];
  }
  if (lower.contains('классик')) {
    return const [Color(0xFFA855F7), Color(0xFF4F46E5)];
  }
  if (lower.contains('поп')) {
    return const [Color(0xFFF43F5E), Color(0xFFFB7185)];
  }
  if (lower.contains('r&b')) {
    return const [Color(0xFFC026D3), Color(0xFF7C3AED)];
  }
  if (lower.contains('synthwave')) {
    return const [Color(0xFFFF0080), Color(0xFF7928CA)];
  }
  if (lower.contains('drum')) {
    return const [Color(0xFF10B981), Color(0xFF0284C7)];
  }
  if (lower.contains('рэп')) {
    return const [Color(0xFFF97316), Color(0xFF7C3AED)];
  }
  if (lower.contains('альтернатив')) {
    return const [Color(0xFF059669), Color(0xFF0891B2)];
  }
  return _artistPalette(genre);
}

const _fallbackPalettes = <List<Color>>[
  [Color(0xFF7C4DFF), Color(0xFF00C2FF)],
  [Color(0xFFFF4D8D), Color(0xFF7C4DFF)],
  [Color(0xFF00C2FF), Color(0xFF1ED760)],
  [Color(0xFFFF8A00), Color(0xFFE52E71)],
  [Color(0xFF6366F1), Color(0xFFEC4899)],
  [Color(0xFF14B8A6), Color(0xFF3B82F6)],
];

List<Color> _artistPalette(String name) {
  var hash = 0;
  for (final code in name.toLowerCase().codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  return _fallbackPalettes[hash % _fallbackPalettes.length];
}

String _artistInitials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '♪';
  if (parts.length == 1) {
    final chars = parts.first.runes.toList();
    return String.fromCharCode(chars.first).toUpperCase();
  }
  return (String.fromCharCode(parts[0].runes.first) +
          String.fromCharCode(parts[1].runes.first))
      .toUpperCase();
}
