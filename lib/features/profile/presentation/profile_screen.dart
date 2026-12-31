import '../../../core/presentation/app_colors.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../../core/presentation/app_toast.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/discord_service.dart';
import '../../../core/services/music_preferences_service.dart';
import '../../../core/services/telegram_service.dart';
import '../../auth/screens/music_preferences_screen.dart';
import '../../player/presentation/liked_tracks_provider.dart';
import '../../playlists/presentation/playlists_provider.dart';
import 'widgets/profile_settings_page.dart';

part 'widgets/profile_discord_controller.dart';

/// Bento-профиль пользователя в стиле современных музыкальных сервисов.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entryCtrl;
  UserMusicPreferences _prefs = const UserMusicPreferences();
  DateTime? _lastStatusRefreshAt;

  Uint8List? _avatarBytes;
  Uint8List? _bannerBytes;
  int _bannerGradientIndex = 0;
  bool _hasUnsavedChanges = false;
  bool _savingProfile = false;
  String? _pendingAvatarDataUri;
  String? _pendingBannerDataUri;

  /// 0..4 — градиенты (обратная совместимость), 5..10 — спокойные однотонные цвета для тёмной темы.
  static const List<List<Color>> _bannerGradients = [
    [Color(0xFF6B38FF), Color(0xFF0099CC), Color(0xFF14B866)],
    [Color(0xFF7C4DFF), Color(0xFFFF4D9D), Color(0xFFFF8A65)],
    [Color(0xFF0F2027), Color(0xFF203A43), Color(0xFF2C5364)],
    [Color(0xFF1DB954), Color(0xFF00C2FF), Color(0xFF191414)],
    [Color(0xFF4A00E0), Color(0xFF8E2DE2), Color(0xFF120C2B)],
    // Спокойные однотонные баннеры для комфортного просмотра в тёмной теме
    [Color(0xFF1A1D28), Color(0xFF1A1D28)], // Глубокий графит
    [Color(0xFF1B1F34), Color(0xFF1B1F34)], // Приглушённый индиго
    [Color(0xFF16242C), Color(0xFF16242C)], // Ночной сланец
    [Color(0xFF162722), Color(0xFF162722)], // Тёмный изумруд
    [Color(0xFF271B2B), Color(0xFF271B2B)], // Спокойная слива
    [Color(0xFF23201E), Color(0xFF23201E)], // Тёплый уголь
  ];
  static const int _solidBannerStartIndex = 5;

  @override
  void initState() {
    super.initState();
    _entryCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    )..forward();
    _loadMediaFromPrefs();
    _syncProfileFromServer();
    _loadMusicPrefs();
  }

  Uint8List? _decodeDataUri(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed.startsWith('data:image')) {
      final comma = trimmed.indexOf(',');
      if (comma != -1) {
        try {
          return base64Decode(trimmed.substring(comma + 1));
        } catch (_) {
          return null;
        }
      }
    }
    try {
      return base64Decode(trimmed);
    } catch (_) {
      return null;
    }
  }

  Future<void> _syncProfileFromServer() async {
    final user = ref.read(authUserProvider);
    if (user == null || user.token.isEmpty) return;
    try {
      final refreshed = await ref.read(authServiceProvider).refreshMe(user.token);
      if (!mounted || refreshed == null) return;
      ref.read(authUserProvider.notifier).state = refreshed;
      _applyUserMedia(refreshed);
    } on SessionExpiredException {
      if (!mounted) return;
      ref.read(authUserProvider.notifier).state = null;
    }
  }

  void _applyUserMedia(AuthUser user) {
    final av = _decodeDataUri(user.avatarUrl);
    final bn = _decodeDataUri(user.bannerUrl);
    setState(() {
      _avatarBytes = av;
      _bannerBytes = bn;
      _bannerGradientIndex =
          user.bannerGrad.clamp(0, _bannerGradients.length - 1);
    });
  }

  void _loadMediaFromPrefs() {
    final user = ref.read(authUserProvider);
    if (user != null) {
      _applyUserMedia(user);
    }
    if (!Hive.isBoxOpen('user_prefs') || user == null || user.userId.isEmpty) {
      return;
    }
    final box = Hive.box('user_prefs');
    final uid = user.userId;
    final avatarB64 = box.get('profile_avatar_$uid') as String?;
    final bannerB64 = box.get('profile_banner_$uid') as String?;
    final gradIdx = box.get('profile_banner_grad_$uid', defaultValue: 0) as int;

    setState(() {
      if (user.bannerGrad == 0) {
        _bannerGradientIndex = gradIdx.clamp(0, _bannerGradients.length - 1);
      }
      if (_avatarBytes == null && avatarB64 != null && avatarB64.isNotEmpty) {
        _avatarBytes = _decodeDataUri(avatarB64);
      }
      if (_bannerBytes == null && bannerB64 != null && bannerB64.isNotEmpty) {
        _bannerBytes = _decodeDataUri(bannerB64);
      }
    });
  }

  String _mimeForExt(String? ext) {
    switch ((ext ?? '').toLowerCase()) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      default:
        return 'image/jpeg';
    }
  }

  Future<void> _pickImage({required bool isBanner}) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) return;
      if (bytes.length > 2 * 1024 * 1024) {
        if (mounted) {
          AppToast.show(
            context,
            'Выберите изображение размером до 2 МБ',
            type: AppToastType.info,
          );
        }
        return;
      }

      final mime = _mimeForExt(file.extension);
      final dataUri = 'data:$mime;base64,${base64Encode(bytes)}';
      if (mounted) {
        setState(() {
          if (isBanner) {
            _bannerBytes = bytes;
            _pendingBannerDataUri = dataUri;
          } else {
            _avatarBytes = bytes;
            _pendingAvatarDataUri = dataUri;
          }
          _hasUnsavedChanges = true;
        });
      }
    } catch (_) {
      if (mounted) {
        AppToast.show(
          context,
          'Не удалось загрузить изображение',
          type: AppToastType.info,
        );
      }
    }
  }

  void _clearImage({required bool isBanner}) {
    setState(() {
      if (isBanner) {
        _bannerBytes = null;
        _pendingBannerDataUri = '';
      } else {
        _avatarBytes = null;
        _pendingAvatarDataUri = '';
      }
      _hasUnsavedChanges = true;
    });
  }

  void _selectBannerGradient(int idx) {
    setState(() {
      _bannerBytes = null;
      _pendingBannerDataUri = '';
      _bannerGradientIndex = idx;
      _hasUnsavedChanges = true;
    });
  }

  Future<void> _saveProfileChanges({
    String? displayName,
    String? bio,
  }) async {
    final user = ref.read(authUserProvider);
    if (user == null || _savingProfile) return;

    setState(() => _savingProfile = true);
    try {
      final nextName = displayName ?? user.displayName;
      final nextBio = bio ?? user.bio;
      final nextAvatar = _pendingAvatarDataUri ?? user.avatarUrl;
      final nextBanner = _pendingBannerDataUri ?? user.bannerUrl;

      if (Hive.isBoxOpen('user_prefs')) {
        final box = Hive.box('user_prefs');
        final uid = user.userId;
        await box.put('profile_banner_grad_$uid', _bannerGradientIndex);
        if (_pendingAvatarDataUri != null) {
          await box.put('profile_avatar_$uid', _pendingAvatarDataUri);
        }
        if (_pendingBannerDataUri != null) {
          await box.put('profile_banner_$uid', _pendingBannerDataUri);
        }
      }

      final updated = await ref.read(authServiceProvider).updateProfile(
            token: user.token,
            displayName: nextName,
            bio: nextBio,
            avatarUrl: nextAvatar,
            bannerUrl: nextBanner,
            bannerGrad: _bannerGradientIndex,
          );
      ref.read(authUserProvider.notifier).state = updated;
      if (mounted) {
        setState(() {
          _hasUnsavedChanges = false;
          _pendingAvatarDataUri = null;
          _pendingBannerDataUri = null;
        });
        AppToast.success(context, 'Изменения профиля сохранены для всех!');
      }
    } catch (e) {
      if (mounted) {
        AppToast.show(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          type: AppToastType.info,
        );
      }
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    super.dispose();
  }

  bool _canRefreshStatus() {
    final now = DateTime.now();
    if (_lastStatusRefreshAt != null &&
        now.difference(_lastStatusRefreshAt!) <
            const Duration(milliseconds: 1200)) {
      return false;
    }
    _lastStatusRefreshAt = now;
    return true;
  }

  Future<void> _loadMusicPrefs() async {
    final user = ref.read(authUserProvider);
    if (user == null) return;
    final svc = ref.read(musicPreferencesServiceProvider);
    final local = svc.loadLocal(user.userId);
    if (mounted) {
      setState(() => _prefs = local);
    }
    final remote = await svc.fetchPreferences(
      userId: user.userId,
      token: user.token,
    );
    if (mounted) {
      setState(() => _prefs = remote);
    }
  }

  Future<void> _openPreferencesEditor() async {
    final updated = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
        builder: (_) => const MusicPreferencesScreen(isOnboarding: false),
      ),
    );
    if (updated == true && mounted) {
      await _loadMusicPrefs();
    }
  }

  void _openSettings() {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => const ProfileSettingsPage()),
    );
  }

  Future<void> _openEditProfileDialog(AuthUser? user) async {
    final nameCtrl = TextEditingController(
      text: user?.displayName.isNotEmpty == true
          ? user!.displayName
          : (user?.username ?? ''),
    );
    final bioCtrl = TextEditingController(text: user?.bio ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: context.surfaceColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: context.borderColor),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Редактировать профиль',
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _pickImage(isBanner: false);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: context.textPrimary,
                        side: BorderSide(
                          color: context.borderStrong,
                        ),
                      ),
                      icon: Icon(Icons.account_circle_outlined, size: 16),
                      label: const Text('Фото профиля', style: TextStyle(fontSize: 12)),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _pickImage(isBanner: true);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: context.textPrimary,
                        side: BorderSide(
                          color: context.borderStrong,
                        ),
                      ),
                      icon: Icon(Icons.panorama_outlined, size: 16),
                      label: const Text('Фото баннера', style: TextStyle(fontSize: 12)),
                    ),
                    if (_avatarBytes != null)
                      TextButton(
                        onPressed: () {
                          _clearImage(isBanner: false);
                        },
                        child: Text(
                          'Убрать фото',
                          style: TextStyle(color: context.textMuted, fontSize: 12),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Спокойные однотонные баннеры:',
                      style: TextStyle(
                        color: context.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (int i = _solidBannerStartIndex;
                            i < _bannerGradients.length;
                            i++)
                          GestureDetector(
                            onTap: () => _selectBannerGradient(i),
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _bannerGradients[i].first,
                                border: Border.all(
                                  color: _bannerBytes == null &&
                                          _bannerGradientIndex == i
                                      ? context.textPrimary
                                      : context.textMuted,
                                  width: _bannerBytes == null &&
                                          _bannerGradientIndex == i
                                      ? 2.2
                                      : 1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Градиенты:',
                      style: TextStyle(
                        color: context.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (int i = 0; i < _solidBannerStartIndex; i++)
                          GestureDetector(
                            onTap: () => _selectBannerGradient(i),
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient:
                                    LinearGradient(colors: _bannerGradients[i]),
                                border: Border.all(
                                  color: _bannerBytes == null &&
                                          _bannerGradientIndex == i
                                      ? context.textPrimary
                                      : context.borderStrong,
                                  width: _bannerBytes == null &&
                                          _bannerGradientIndex == i
                                      ? 2.2
                                      : 1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: nameCtrl,
                  style: TextStyle(color: context.textPrimary, fontSize: 14),
                  decoration: InputDecoration(
                    labelText: 'Отображаемое имя',
                    labelStyle: TextStyle(
                      color: context.textSecondary,
                      fontSize: 13,
                    ),
                    filled: true,
                    fillColor: context.bgColor,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: context.borderStrong,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: bioCtrl,
                  maxLines: 2,
                  style: TextStyle(color: context.textPrimary, fontSize: 14),
                  decoration: InputDecoration(
                    labelText: 'Статус или о себе',
                    hintText: 'Например: слушаю фонк по ночам',
                    hintStyle: TextStyle(
                      color: context.textMuted,
                      fontSize: 12.5,
                    ),
                    labelStyle: TextStyle(
                      color: context.textSecondary,
                      fontSize: 13,
                    ),
                    filled: true,
                    fillColor: context.bgColor,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: context.borderStrong,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(
                        'Отмена',
                        style: TextStyle(color: context.textMuted),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: context.chipSelectedBg,
                        foregroundColor: context.chipSelectedFg,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text(
                        'Сохранить изменения',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (saved == true && user != null) {
      await _saveProfileChanges(
        displayName: nameCtrl.text.trim(),
        bio: bioCtrl.text.trim(),
      );
    }
    nameCtrl.dispose();
    bioCtrl.dispose();
  }

  Widget _stagger({
    required double begin,
    required double end,
    required Widget child,
  }) {
    final anim = CurvedAnimation(
      parent: _entryCtrl,
      curve: Interval(begin, end, curve: Curves.easeOutCubic),
    );
    return FadeTransition(
      opacity: anim,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.04),
          end: Offset.zero,
        ).animate(anim),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(musicPreferencesRevisionProvider, (prev, next) {
      if (prev != next && mounted) {
        _loadMusicPrefs();
      }
    });
    final user = ref.watch(authUserProvider);
    final likedState = ref.watch(likedTracksProvider);
    final playlistsState = ref.watch(playlistsProvider);

    final username = user?.username ?? 'Гость';
    final displayName = user?.effectiveName ?? username;
    final bio = (user?.bio ?? '').trim();
    final email = user?.email ?? '';

    final tasteCount = _prefs.genres.length + _prefs.artists.length;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                // 1. HERO BANNER + AVATAR + ACTIONS
                _stagger(
                  begin: 0.0,
                  end: 0.45,
                  child: _buildHeroCard(
                    user: user,
                    displayName: displayName,
                    username: username,
                    bio: bio,
                    email: email,
                    isOnline: user != null,
                  ),
                ),

                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: _hasUnsavedChanges
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: SizedBox(
                            width: double.infinity,
                            height: 46,
                            child: ElevatedButton.icon(
                              onPressed: _savingProfile
                                  ? null
                                  : () => _saveProfileChanges(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: context.chipSelectedBg,
                                foregroundColor: context.chipSelectedFg,
                                disabledBackgroundColor: context.borderStrong,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: _savingProfile
                                  ? SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: context.chipSelectedFg,
                                      ),
                                    )
                                  : Icon(Icons.check_rounded, size: 18),
                              label: Text(
                                _savingProfile
                                    ? 'Сохраняем...'
                                    : 'Сохранить изменения профиля',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),

                const SizedBox(height: 14),

                // 2. BENTO STATS ROW
                _stagger(
                  begin: 0.14,
                  end: 0.62,
                  child: Row(
                    children: [
                      Expanded(
                        child: _BentoStatTile(
                          icon: Icons.favorite_rounded,
                          accent: context.textSecondary,
                          value: '${likedState.tracks.length}',
                          label: 'Любимые',
                          onTap: () => context.go('/playlists'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _BentoStatTile(
                          icon: Icons.library_music_rounded,
                          accent: context.textSecondary,
                          value: '${playlistsState.playlists.length}',
                          label: 'Плейлисты',
                          onTap: () => context.go('/playlists'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _BentoStatTile(
                          icon: Icons.auto_awesome_rounded,
                          accent: context.textSecondary,
                          value: '$tasteCount',
                          label: 'Вкусы',
                          onTap: _openPreferencesEditor,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // 3. МОИ МУЗЫКАЛЬНЫЕ ВКУСЫ
                _stagger(
                  begin: 0.28,
                  end: 0.78,
                  child: _buildTastesCard(),
                ),

                const SizedBox(height: 14),

                // 4. ПОДКЛЮЧЕНИЯ (TELEGRAM И DISCORD)
                _stagger(
                  begin: 0.42,
                  end: 1.0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 4, bottom: 10),
                        child: _SectionHeader(title: 'Подключения'),
                      ),
                      _buildTelegramCard(),
                      const SizedBox(height: 10),
                      _buildDiscordCard(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCard({
    required AuthUser? user,
    required String displayName,
    required String username,
    required String bio,
    required String email,
    required bool isOnline,
  }) {
    final initial =
        displayName.isNotEmpty ? displayName[0].toUpperCase() : 'M';

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Верхний баннер (фото или градиент) + кнопки управления
          SizedBox(
            height: 136,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_bannerBytes != null)
                  Image.memory(
                    _bannerBytes!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  )
                else
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: _bannerGradients[_bannerGradientIndex],
                      ),
                    ),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.25),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.35),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  top: 12,
                  child: _HeroIconPill(
                    icon: Icons.photo_camera_outlined,
                    label: 'Баннер',
                    onTap: () => _pickImage(isBanner: true),
                  ),
                ),
                Positioned(
                  right: 12,
                  top: 12,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HeroIconPill(
                        icon: Icons.edit_outlined,
                        label: 'Изменить',
                        onTap: () => _openEditProfileDialog(user),
                      ),
                      const SizedBox(width: 8),
                      _HeroIconPill(
                        icon: Icons.settings_outlined,
                        tooltip: 'Настройки',
                        onTap: _openSettings,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Аватар с аккуратным нахлёстом на баннер + текст строго под баннером
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 46,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        top: -36,
                        left: 0,
                        child: GestureDetector(
                          onTap: () => _pickImage(isBanner: false),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Container(
                                width: 76,
                                height: 76,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _avatarBytes == null
                                      ? context.surfaceAlt
                                      : null,
                                  border: Border.all(
                                    color: context.surfaceColor,
                                    width: 4,
                                  ),
                                ),
                                child: ClipOval(
                                  child: _avatarBytes != null
                                      ? Image.memory(
                                          _avatarBytes!,
                                          fit: BoxFit.cover,
                                          width: 76,
                                          height: 76,
                                          gaplessPlayback: true,
                                        )
                                      : Center(
                                          child: Text(
                                            initial,
                                            style: TextStyle(
                                              fontSize: 28,
                                              fontWeight: FontWeight.w800,
                                              color: context.textPrimary,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 24,
                                  height: 24,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: context.surfaceAlt,
                                  border: Border.all(
                                    color: context.borderStrong,
                                  ),
                                ),
                                  child: Icon(
                                    Icons.camera_alt_rounded,
                                    size: 13,
                                    color: context.textPrimary,
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 4,
                                top: 4,
                                child: Container(
                                  width: 13,
                                  height: 13,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: isOnline
                                        ? const Color(0xFF34D399)
                                        : Colors.orangeAccent,
                                    border: Border.all(
                                      color: context.surfaceColor,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '@$username${email.isNotEmpty ? ' · $email' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.textSecondary,
                    fontSize: 12.5,
                  ),
                ),
                if (bio.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    bio,
                    style: TextStyle(
                      color: context.textPrimary,
                      fontSize: 13.5,
                      height: 1.35,
                    ),
                  ),
                ] else if (_avatarBytes == null && _bannerBytes == null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Нажмите на аватар или «Баннер», чтобы добавить фото',
                    style: TextStyle(
                      color: context.textMuted,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTastesCard() {
    final allTags = [..._prefs.genres, ..._prefs.artists];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: context.surfaceAlt,
                  border: Border.all(
                    color: context.borderColor,
                  ),
                ),
                child: Icon(
                  Icons.graphic_eq_rounded,
                  color: context.textPrimary,
                  size: 17,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Мои музыкальные вкусы',
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: _openPreferencesEditor,
                style: TextButton.styleFrom(
                  foregroundColor: context.textSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: Text(
                  allTags.isEmpty ? 'Выбрать' : 'Изменить',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (allTags.isEmpty)
            Text(
              'Добавьте любимые жанры и исполнителей, чтобы лента точнее подбирала музыку.',
              style: TextStyle(
                color: context.textMuted,
                fontSize: 12.5,
                height: 1.4,
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in allTags.take(14))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: context.surfaceAlt,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: context.borderColor,
                      ),
                    ),
                    child: Text(
                      tag,
                      style: TextStyle(
                        color: context.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildTelegramCard() {
    return Consumer(
      builder: (context, tRef, _) {
        final tgAsync = tRef.watch(telegramStatusProvider);
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: context.borderColor,
            ),
          ),
          child: tgAsync.when(
            loading: () => Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.textSecondary,
                  ),
                ),
                SizedBox(width: 12),
                Text(
                  'Проверка Telegram...',
                  style: TextStyle(color: context.textSecondary, fontSize: 13),
                ),
              ],
            ),
            error: (_, __) => Text(
              'Не удалось проверить статус Telegram',
              style: TextStyle(color: context.textMuted, fontSize: 13),
            ),
            data: (tg) {
              if (!tg.enabled) {
                return Text(
                  'Telegram-бот временно недоступен',
                  style: TextStyle(color: context.textMuted, fontSize: 13),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: context.surfaceAlt,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: context.borderColor,
                          ),
                        ),
                        child: Icon(
                          Icons.telegram,
                          color: context.textPrimary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tg.linked
                                  ? 'Telegram привязан'
                                  : 'Telegram (@${tg.botUsername})',
                              style: TextStyle(
                                color: context.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              tg.linked
                                  ? (tg.tgUsername.isNotEmpty
                                      ? '@${tg.tgUsername}'
                                      : 'Бот подключён')
                                  : 'Отправка треков прямо в Telegram',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: tg.linked
                                    ? const Color(0xFF34D399)
                                    : context.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.refresh_rounded,
                          color: context.textMuted,
                          size: 19,
                        ),
                        onPressed: () {
                          if (_canRefreshStatus()) {
                            tRef.invalidate(telegramStatusProvider);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (!tg.linked)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () => tRef
                            .read(telegramServiceProvider)
                            .showTelegramLinkDialog(context, tRef),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: context.chipSelectedBg,
                          foregroundColor: context.chipSelectedFg,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        icon: Icon(Icons.link, size: 17),
                        label: const Text(
                          'Привязать Telegram',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () => tRef
                              .read(telegramServiceProvider)
                              .openBotChat(tRef,
                                  botUsernameOverride: tg.botUsername),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: context.chipSelectedBg,
                            foregroundColor: context.chipSelectedFg,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          icon: Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text(
                            'Открыть бота',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => tRef
                              .read(telegramServiceProvider)
                              .sendTestMessage(context, tRef),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: context.textPrimary,
                            side: BorderSide(
                              color: context.borderStrong,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          icon: Icon(
                            Icons.notifications_active_outlined,
                            size: 15,
                          ),
                          label: const Text(
                            'Тест',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () => tRef
                              .read(telegramServiceProvider)
                              .unlinkAccount(context, tRef),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFF87171),
                            side: BorderSide(
                              color: const Color(0xFFF87171)
                                  .withValues(alpha: 0.30),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          child: const Text(
                            'Отвязать',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildDiscordCard() {
    return Consumer(
      builder: (context, dRef, _) {
        final dcAsync = dRef.watch(discordStatusProvider);
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: context.borderColor,
            ),
          ),
          child: dcAsync.when(
            loading: () => Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.textSecondary,
                  ),
                ),
                SizedBox(width: 12),
                Text(
                  'Проверка Discord...',
                  style: TextStyle(color: context.textSecondary, fontSize: 13),
                ),
              ],
            ),
            error: (_, __) => Text(
              'Не удалось проверить статус Discord',
              style: TextStyle(color: context.textMuted, fontSize: 13),
            ),
            data: (dc) {
              if (!dc.configured) {
                return Text(
                  'Discord-бот временно недоступен',
                  style: TextStyle(color: context.textMuted, fontSize: 13),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: context.surfaceAlt,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: context.borderColor,
                          ),
                        ),
                        child: Icon(
                          Icons.headset_mic_rounded,
                          color: context.textPrimary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              dc.linked
                                  ? 'Discord привязан'
                                  : (dc.botUsername.isNotEmpty
                                      ? dc.botUsername
                                      : 'Discord-бот'),
                              style: TextStyle(
                                color: context.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              dc.linked
                                  ? (dc.discordUsername.isNotEmpty
                                      ? dc.discordUsername
                                      : 'Аккаунт подключён')
                                  : 'Музыка в голосовых каналах',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: dc.linked
                                    ? const Color(0xFF34D399)
                                    : context.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.refresh_rounded,
                          color: context.textMuted,
                          size: 19,
                        ),
                        onPressed: () {
                          if (_canRefreshStatus()) {
                            dRef.invalidate(discordStatusProvider);
                          }
                        },
                      ),
                    ],
                  ),
                  if (dc.linked && dc.voice.inVoice) ...[
                    const SizedBox(height: 12),
                    _DiscordVoiceMiniController(voice: dc.voice),
                  ],
                  const SizedBox(height: 12),
                  if (!dc.linked)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () => dRef
                              .read(discordServiceProvider)
                              .showDiscordLinkDialog(context, dRef),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: context.chipSelectedBg,
                            foregroundColor: context.chipSelectedFg,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          icon: Icon(Icons.link, size: 17),
                          label: const Text(
                            'Привязать Discord',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (dc.inviteUrl.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () => dRef
                                .read(discordServiceProvider)
                                .openInviteUrl(dc.inviteUrl),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: context.textPrimary,
                              side: BorderSide(
                                color: context.borderStrong,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                            ),
                            icon: Icon(Icons.open_in_new_rounded, size: 15),
                            label: const Text(
                              'Пригласить бота',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                      ],
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (dc.inviteUrl.isNotEmpty)
                          ElevatedButton.icon(
                            onPressed: () => dRef
                                .read(discordServiceProvider)
                                .openInviteUrl(dc.inviteUrl),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: context.chipSelectedBg,
                              foregroundColor: context.chipSelectedFg,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                            ),
                            icon: Icon(Icons.open_in_new_rounded, size: 15),
                            label: const Text(
                              'Серверы',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        OutlinedButton(
                          onPressed: () => dRef
                              .read(discordServiceProvider)
                              .unlinkAccount(context, dRef),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFF87171),
                            side: BorderSide(
                              color: const Color(0xFFF87171)
                                  .withValues(alpha: 0.30),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          child: const Text(
                            'Отвязать',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _HeroIconPill extends StatelessWidget {
  final IconData icon;
  final String? label;
  final String? tooltip;
  final VoidCallback onTap;

  const _HeroIconPill({
    required this.icon,
    this.label,
    this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pill = Material(
      color: Colors.black.withValues(alpha: 0.34),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: label != null ? 12 : 9,
            vertical: 7,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: context.textPrimary, size: 16),
              if (label != null) ...[
                const SizedBox(width: 6),
                Text(
                  label!,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip!, child: pill) : pill;
  }
}

class _BentoStatTile extends StatefulWidget {
  final IconData icon;
  final Color accent;
  final String value;
  final String label;
  final VoidCallback onTap;

  const _BentoStatTile({
    required this.icon,
    required this.accent,
    required this.value,
    required this.label,
    required this.onTap,
  });

  @override
  State<_BentoStatTile> createState() => _BentoStatTileState();
}

class _BentoStatTileState extends State<_BentoStatTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _hovered
                  ? context.borderStrong
                  : context.borderColor,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(widget.icon, color: widget.accent, size: 20),
              const SizedBox(height: 10),
              Text(
                widget.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
