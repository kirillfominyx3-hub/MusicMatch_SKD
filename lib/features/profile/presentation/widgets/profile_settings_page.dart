import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../../../core/presentation/app_toast.dart';
import '../../../../core/presentation/server_settings_dialog.dart';
import '../../../../core/services/api_config.dart';
import '../../../../core/services/app_update_service.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../core/services/e2e_service.dart';
import '../../../../core/services/music_preferences_service.dart';
import '../../../../core/presentation/theme_controller.dart';
import '../../../../core/services/music_service.dart';
import '../../../../core/services/offline_cache_service.dart';
import '../../../player/presentation/player_provider.dart';
import 'package:musicmatch/mobile_features/index.dart';

/// Отдельная страница «Настройки», открываемая по шестерёнке из Профиля.
class ProfileSettingsPage extends ConsumerStatefulWidget {
  const ProfileSettingsPage({super.key});

  @override
  ConsumerState<ProfileSettingsPage> createState() =>
      _ProfileSettingsPageState();
}

class _ProfileSettingsPageState extends ConsumerState<ProfileSettingsPage> {
  bool _autoPlay = true;
  bool _prewarmNext = true;
  bool _rememberVolume = true;
  String _defaultSource = 'all';
  bool _compactLists = false;

  bool _showAboutDetails = false;
  bool _pinging = false;
  String? _pingResult;
  String _myPublicKey = '';

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _loadPublicKey();
  }

  void _loadPrefs() {
    if (!Hive.isBoxOpen('user_prefs')) return;
    final box = Hive.box('user_prefs');
    setState(() {
      _autoPlay = box.get('pref_auto_play', defaultValue: true) as bool;
      _prewarmNext = box.get('pref_prewarm_next', defaultValue: true) as bool;
      _rememberVolume =
          box.get('pref_remember_volume', defaultValue: true) as bool;
      final rawDefaultSource =
          box.get('pref_default_source', defaultValue: 'all') as String;
      _defaultSource = const {
        'all',
        'liked',
        'vk',
        'spotify',
        'soundcloud',
        'youtube',
      }.contains(rawDefaultSource)
          ? rawDefaultSource
          : 'all';
      _compactLists =
          box.get('pref_compact_lists', defaultValue: false) as bool;
    });
  }

  Future<void> _loadPublicKey() async {
    try {
      final key = await E2EService().getOrCreatePublicKey();
      if (mounted) setState(() => _myPublicKey = key);
    } catch (_) {}
  }

  void _setPref(String key, dynamic val) {
    if (Hive.isBoxOpen('user_prefs')) {
      Hive.box('user_prefs').put(key, val);
    }
  }

  Future<void> _testServerPing() async {
    setState(() {
      _pinging = true;
      _pingResult = null;
    });
    final baseUrl = ref.read(apiBaseUrlProvider);
    final sw = Stopwatch()..start();
    try {
      final resp = await Dio(
        BaseOptions(connectTimeout: const Duration(seconds: 6)),
      ).get('$baseUrl/health');
      sw.stop();
      if (mounted) {
        setState(() {
          _pinging = false;
          _pingResult =
              'HTTP ${resp.statusCode} • ${sw.elapsedMilliseconds} мс';
        });
      }
    } catch (_) {
      sw.stop();
      if (mounted) {
        setState(() {
          _pinging = false;
          _pingResult = 'Нет ответа (${sw.elapsedMilliseconds} мс)';
        });
      }
    }
  }

  Future<void> _clearMusicFeedCache() async {
    MusicService.clearMemoryFeedCache();
    if (!Hive.isBoxOpen('user_prefs')) return;
    final box = Hive.box('user_prefs');
    final keysToRemove = box.keys
        .where((k) {
          final s = k.toString();
          return s.startsWith('cached_feed_') ||
              s.startsWith('feed_') ||
              s.startsWith('trending_') ||
              s.startsWith('rec_');
        })
        .toList();
    for (final k in keysToRemove) {
      await box.delete(k);
    }
    if (mounted) {
      AppToast.show(context, 'Кэш ленты очищен (${keysToRemove.length})');
    }
  }

  Future<void> _clearImageCache() async {
    await CachedNetworkImage.evictFromCache('');
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (mounted) {
      AppToast.show(context, 'Кэш изображений очищен');
    }
  }

  Future<void> _clearLocalChatHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141419),
        title: const Text(
          'Очистить локальный кэш чатов?',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: const Text(
          'Удалит сохранённые на этом устройстве сообщения. Аккаунт не пострадает.',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Очистить'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    if (Hive.isBoxOpen('chat_messages')) {
      await Hive.box('chat_messages').clear();
    }
    if (mounted) {
      AppToast.show(context, 'Локальный кэш чатов очищен');
    }
  }

  Future<void> _resetAllPreferences() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141419),
        title: const Text(
          'Сбросить настройки?',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: const Text(
          'Все переключатели плеера и чата вернутся к значениям по умолчанию.',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style:
                ElevatedButton.styleFrom(backgroundColor: Colors.orangeAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сбросить'),
          ),
        ],
      ),
    );
    if (confirm != true || !Hive.isBoxOpen('user_prefs')) return;
    final box = Hive.box('user_prefs');
    final prefKeys =
        box.keys.where((k) => k.toString().startsWith('pref_')).toList();
    for (final k in prefKeys) {
      await box.delete(k);
    }
    _loadPrefs();
    ref.read(compactListsProvider.notifier).state = false;
    if (mounted) {
      AppToast.show(context, 'Настройки сброшены');
    }
  }

  Future<void> _confirmLogout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141419),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Выйти из аккаунта?',
          style: TextStyle(color: Colors.white, fontSize: 17),
        ),
        content: const Text(
          'Вы сможете снова войти в любое время.',
          style: TextStyle(color: Colors.white60, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    ref.read(authServiceProvider).logout();
    ref.read(needsTasteOnboardingProvider.notifier).state = false;
    ref.read(authUserProvider.notifier).state = null;
    if (mounted) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authUserProvider);
    final baseUrl = ref.watch(apiBaseUrlProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Настройки',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            children: [
              const _SettingsGroupTitle('Музыка и плеер'),
              const SizedBox(height: 8),
              _SettingsCard(
                children: [
                  _SettingsSwitch(
                    icon: Icons.queue_music_rounded,
                    title: 'Автовоспроизведение',
                    subtitle: 'Продолжать подборку после окончания трека',
                    value: _autoPlay,
                    onChanged: (v) {
                      setState(() => _autoPlay = v);
                      _setPref('pref_auto_play', v);
                    },
                  ),
                  _SettingsSwitch(
                    icon: Icons.bolt_rounded,
                    title: 'Предзагрузка следующего трека',
                    subtitle: 'Мгновенное переключение без пауз',
                    value: _prewarmNext,
                    onChanged: (v) {
                      setState(() => _prewarmNext = v);
                      _setPref('pref_prewarm_next', v);
                    },
                  ),
                  _SettingsSwitch(
                    icon: Icons.volume_up_rounded,
                    title: 'Запоминать громкость',
                    subtitle: 'Сохранять уровень звука между сессиями',
                    value: _rememberVolume,
                    onChanged: (v) {
                      setState(() => _rememberVolume = v);
                      _setPref('pref_remember_volume', v);
                      if (!v) {
                        _setPref('pref_saved_volume', 1.0);
                      } else {
                        _setPref(
                          'pref_saved_volume',
                          ref.read(playerProvider).volume,
                        );
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.explore_outlined,
                      color: Colors.white60,
                      size: 20,
                    ),
                    title: const Text(
                      'Источник на главной',
                      style: TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    trailing: DropdownButton<String>(
                      value: _defaultSource,
                      dropdownColor: const Color(0xFF141419),
                      underline: const SizedBox.shrink(),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      items: const [
                        DropdownMenuItem(value: 'all', child: Text('Микс')),
                        DropdownMenuItem(
                            value: 'liked', child: Text('Любимые')),
                        DropdownMenuItem(value: 'vk', child: Text('VK Музыка')),
                        DropdownMenuItem(
                            value: 'spotify', child: Text('Spotify')),
                        DropdownMenuItem(
                            value: 'soundcloud', child: Text('SoundCloud')),
                        DropdownMenuItem(
                            value: 'youtube', child: Text('YouTube')),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() => _defaultSource = v);
                        _setPref('pref_default_source', v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const _SettingsGroupTitle('Интерфейс'),
              const SizedBox(height: 8),
              _SettingsCard(
                children: [
                  ListTile(
                    leading: Icon(
                      Icons.palette_outlined,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.white60
                          : Colors.black54,
                      size: 20,
                    ),
                    title: Text(
                      'Тема оформления',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 14,
                      ),
                    ),
                    trailing: DropdownButton<ThemeMode>(
                      value: ref.watch(themeModeProvider),
                      dropdownColor: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF141419)
                          : Colors.white,
                      underline: const SizedBox.shrink(),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: 13,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: ThemeMode.system,
                          child: Text('Как в системе'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.dark,
                          child: Text('Тёмная'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.light,
                          child: Text('Светлая'),
                        ),
                      ],
                      onChanged: (mode) {
                        if (mode == null) return;
                        ref.read(themeModeProvider.notifier).setMode(mode);
                      },
                    ),
                  ),
                  _SettingsSwitch(
                    icon: Icons.view_headline_rounded,
                    title: 'Компактные списки',
                    subtitle: 'Уменьшенные отступы в списках треков',
                    value: _compactLists,
                    onChanged: (v) {
                      setState(() => _compactLists = v);
                      _setPref('pref_compact_lists', v);
                      ref.read(compactListsProvider.notifier).state = v;
                    },
                  ),
                ],
              ),
              if (!kIsWeb) ...[
                const SizedBox(height: 20),
                const _SettingsGroupTitle('Оффлайн и скачанное'),
                const SizedBox(height: 8),
                const _OfflineCacheSettingsCard(),
              ],
              const SizedBox(height: 20),
              const _SettingsGroupTitle('Данные и кэш'),
              const SizedBox(height: 8),
              _SettingsCard(
                children: [
                  ListTile(
                    leading: const Icon(
                      Icons.cleaning_services_outlined,
                      color: Colors.white70,
                      size: 20,
                    ),
                    title: const Text(
                      'Очистить кэш ленты',
                      style: TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    onTap: _clearMusicFeedCache,
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.image_not_supported_outlined,
                      color: Colors.white70,
                      size: 20,
                    ),
                    title: const Text(
                      'Очистить кэш обложек',
                      style: TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    onTap: _clearImageCache,
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.restore_rounded,
                      color: Colors.orangeAccent,
                      size: 20,
                    ),
                    title: const Text(
                      'Сбросить настройки',
                      style: TextStyle(color: Colors.orangeAccent, fontSize: 14),
                    ),
                    onTap: _resetAllPreferences,
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.backup_outlined,
                      color: Colors.white70,
                      size: 20,
                    ),
                    title: const Text(
                      'Бэкап настроек (JSON)',
                      style: TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    onTap: () => showSettingsBackupSheet(context),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const _SettingsGroupTitle('Центр обновлений'),
              const SizedBox(height: 8),
              const _UpdateCenterCard(),
              const SizedBox(height: 20),
              _SettingsCard(
                children: [
                  ListTile(
                    leading: Icon(
                      Icons.info_outline_rounded,
                      color: Colors.white.withValues(alpha: 0.5),
                      size: 20,
                    ),
                    title: Text(
                      'О приложении',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.8),
                        fontSize: 14,
                      ),
                    ),
                    subtitle: const Text(
                      'MusicMatch v$kAppVersion',
                      style: TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                    trailing: Icon(
                      _showAboutDetails
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: Colors.white38,
                    ),
                    onTap: () =>
                        setState(() => _showAboutDetails = !_showAboutDetails),
                  ),
                  if (_showAboutDetails)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Divider(color: Colors.white10),
                          const SizedBox(height: 6),
                          Text(
                            'Сервер: $baseUrl',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11.5,
                            ),
                          ),
                          if (user != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              'ID: ${user.userId}',
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _pinging ? null : _testServerPing,
                                icon: const Icon(Icons.speed_rounded, size: 15),
                                label: Text(
                                  _pingResult ?? 'Проверить пинг',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    showServerSettingsDialog(context, ref),
                                icon: const Icon(Icons.dns_outlined, size: 15),
                                label: const Text(
                                  'Адрес API',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 22),
              SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: _confirmLogout,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFF6B8B),
                    side: BorderSide(
                      color: const Color(0xFFFF6B8B).withValues(alpha: 0.40),
                    ),
                    backgroundColor:
                        const Color(0xFFFF4D6D).withValues(alpha: 0.08),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text(
                    'Выйти из аккаунта',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsGroupTitle extends StatelessWidget {
  final String title;

  const _SettingsGroupTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.45),
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final List<Widget> children;

  const _SettingsCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF121217),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            children[i],
            if (i != children.length - 1)
              Divider(
                height: 1,
                indent: 52,
                color: Colors.white.withValues(alpha: 0.06),
              ),
          ],
        ],
      ),
    );
  }
}

class _SettingsSwitch extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SettingsSwitch({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      secondary: Icon(icon, color: Colors.white60, size: 20),
      title: Text(
        title,
        style: const TextStyle(color: Colors.white, fontSize: 14),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.50),
          fontSize: 12,
        ),
      ),
      value: value,
      activeTrackColor: Colors.white,
      activeThumbColor: const Color(0xFF0A0A0D),
      inactiveTrackColor: Colors.white.withValues(alpha: 0.12),
      inactiveThumbColor: Colors.white70,
      onChanged: onChanged,
    );
  }
}

class _UpdateCenterCard extends ConsumerStatefulWidget {
  const _UpdateCenterCard();

  @override
  ConsumerState<_UpdateCenterCard> createState() => _UpdateCenterCardState();
}

class _UpdateCenterCardState extends ConsumerState<_UpdateCenterCard> {
  bool _checking = false;
  AppUpdateInfo? _info;
  String? _error;

  Future<void> _checkUpdates() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final service = ref.read(appUpdateServiceProvider);
      final info = await service.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _info = info;
        _checking = false;
      });
      if (info.hasUpdate && mounted) {
        await showAppUpdateDialog(context, service, info);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = 'Не удалось связаться с сервером обновлений';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(appUpdateServiceProvider);
    final info = _info;
    final hasUpdate = info?.hasUpdate == true;

    String statusText;
    Color statusColor;
    if (_checking) {
      statusText = 'Проверяем наличие новой версии…';
      statusColor = Colors.white70;
    } else if (_error != null) {
      statusText = _error!;
      statusColor = Colors.orangeAccent;
    } else if (hasUpdate) {
      statusText = 'Доступна новая версия v${info!.latestVersion}';
      statusColor = const Color(0xFF34D399);
    } else if (info != null) {
      statusText = 'Установлена актуальная версия (v${info.currentVersion})';
      statusColor = const Color(0xFF34D399);
    } else {
      statusText = 'Текущая версия: v$kAppVersion · Нажмите для проверки';
      statusColor = Colors.white54;
    }

    return _SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1C1C24),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    child: const Icon(
                      Icons.system_update_rounded,
                      color: Colors.white,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Обновления MusicMatch',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusText,
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (info != null && info.changelog.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    info.changelog,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      height: 1.4,
                    ),
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _checking ? null : _checkUpdates,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: _checking
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white70,
                              ),
                            )
                          : const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text(
                        'Проверить',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _checking
                          ? null
                          : () {
                              if (info != null) {
                                showAppUpdateDialog(context, service, info);
                              } else {
                                _checkUpdates();
                              }
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: hasUpdate
                            ? const Color(0xFF10B981)
                            : Colors.white,
                        foregroundColor: hasUpdate
                            ? Colors.white
                            : const Color(0xFF0A0A0D),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: Text(
                        hasUpdate ? 'Обновить' : 'Скачать APK',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OfflineCacheSettingsCard extends ConsumerWidget {
  const _OfflineCacheSettingsCard();

  static const List<int> _limitOptionsMB = [512, 1024, 2048, 5120];

  String _formatMB(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} ГБ';
    }
    return '${mb.toStringAsFixed(1)} МБ';
  }

  String _formatLimit(int mb) {
    if (mb >= 1024) {
      final gb = mb / 1024;
      return '${gb == gb.roundToDouble() ? gb.toInt() : gb.toStringAsFixed(1)} ГБ';
    }
    return '$mb МБ';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(offlineCacheProvider);
    final trackCount = state.entries.length;
    final usedBytes = state.totalBytes;
    final limitBytes = state.limitMB * 1024 * 1024;
    final ratio =
        limitBytes > 0 ? (usedBytes / limitBytes).clamp(0.0, 1.0) : 0.0;
    final selectedLimit = _limitOptionsMB.contains(state.limitMB)
        ? state.limitMB
        : _limitOptionsMB[1];

    return _SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.offline_pin_outlined,
                    color: Colors.white70,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '$trackCount треков сохранено',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '${_formatMB(usedBytes)} / ${_formatLimit(state.limitMB)}',
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 5,
                  backgroundColor: Colors.white12,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    ratio > 0.88 ? Colors.orangeAccent : Colors.white70,
                  ),
                ),
              ),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(
            Icons.offline_pin_rounded,
            color: Colors.white70,
            size: 20,
          ),
          title: const Text(
            'Открыть скачанные треки',
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
          trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const OfflineLibraryScreen()),
          ),
        ),
        ListTile(
          leading: const Icon(
            Icons.wifi_off_rounded,
            color: Colors.white70,
            size: 20,
          ),
          title: const Text(
            'Оффлайн-хаб',
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
          subtitle: const Text(
            'Волна без сети и фильтры',
            style: TextStyle(color: Colors.white54, fontSize: 11.5),
          ),
          trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const OfflineHubScreen()),
          ),
        ),
        ListTile(
          leading: const Icon(
            Icons.sd_storage_rounded,
            color: Colors.white70,
            size: 20,
          ),
          title: const Text(
            'Память устройства',
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
          subtitle: const Text(
            'Очистка кэша обложек, текстов и истории',
            style: TextStyle(color: Colors.white54, fontSize: 11.5),
          ),
          trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const StorageManagerScreen()),
          ),
        ),
        ListTile(
          leading: const Icon(
            Icons.history_rounded,
            color: Colors.white70,
            size: 20,
          ),
          title: const Text(
            'История прослушиваний',
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
          trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const ListeningHistoryScreen()),
          ),
        ),
        ListTile(
          leading: const Icon(
            Icons.storage_rounded,
            color: Colors.white60,
            size: 20,
          ),
          title: const Text(
            'Лимит оффлайн-памяти',
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
          subtitle: const Text(
            'Старые треки удаляются автоматически',
            style: TextStyle(color: Colors.white54, fontSize: 11.5),
          ),
          trailing: DropdownButton<int>(
            value: selectedLimit,
            dropdownColor: const Color(0xFF141419),
            underline: const SizedBox.shrink(),
            style: const TextStyle(color: Colors.white, fontSize: 13),
            items: _limitOptionsMB
                .map(
                  (mb) => DropdownMenuItem<int>(
                    value: mb,
                    child: Text(_formatLimit(mb)),
                  ),
                )
                .toList(),
            onChanged: (mb) {
              if (mb != null) {
                ref.read(offlineCacheProvider.notifier).setLimitMB(mb);
              }
            },
          ),
        ),
        ListTile(
          leading: const Icon(
            Icons.delete_outline_rounded,
            color: Colors.redAccent,
            size: 20,
          ),
          title: Text(
            'Очистить скачанные треки',
            style: TextStyle(
              color: trackCount == 0 ? Colors.white38 : Colors.redAccent,
              fontSize: 14,
            ),
          ),
          enabled: trackCount > 0,
          onTap: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                backgroundColor: const Color(0xFF141419),
                title: const Text(
                  'Удалить все оффлайн-треки?',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
                content: Text(
                  'Будет освобождено ${_formatMB(usedBytes)} ($trackCount треков). Плейлисты в аккаунте останутся.',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text(
                      'Отмена',
                      style: TextStyle(color: Colors.white54),
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.redAccent,
                    ),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Удалить'),
                  ),
                ],
              ),
            );
            if (confirm != true) return;
            await ref.read(offlineCacheProvider.notifier).clearAll();
            if (context.mounted) {
              AppToast.show(context, 'Оффлайн-кэш очищен');
            }
          },
        ),
      ],
    );
  }
}
