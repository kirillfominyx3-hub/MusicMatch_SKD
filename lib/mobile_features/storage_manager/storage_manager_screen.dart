import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';
import 'package:musicmatch/core/services/offline_cache_service.dart';
import 'package:musicmatch/mobile_features/listening_history/listening_history_screen.dart';
import 'package:musicmatch/mobile_features/lyrics_offline_cache/lyrics_offline_cache.dart';

class StorageManagerScreen extends ConsumerStatefulWidget {
  const StorageManagerScreen({super.key});

  @override
  ConsumerState<StorageManagerScreen> createState() =>
      _StorageManagerScreenState();
}

class _StorageManagerScreenState extends ConsumerState<StorageManagerScreen> {
  bool _clearingImages = false;

  String _formatSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} ГБ';
    return '${mb.toStringAsFixed(1)} МБ';
  }

  Future<void> _clearImageCache() async {
    if (kIsWeb || _clearingImages) return;
    setState(() => _clearingImages = true);
    try {
      await DefaultCacheManager().emptyCache();
      if (mounted) {
        AppToast.success(context, 'Кэш обложек полностью очищен');
      }
    } catch (_) {
      if (mounted) {
        AppToast.error(context, 'Не удалось очистить кэш обложек');
      }
    } finally {
      if (mounted) setState(() => _clearingImages = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cache = ref.watch(offlineCacheProvider);
    final historyCount = ref.watch(listeningHistoryProvider).length;
    final lyricsCount = LyricsOfflineCache.count();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Память устройства',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _StorageCard(
            icon: Icons.offline_pin_rounded,
            title: 'Оффлайн-треки',
            subtitle: kIsWeb
                ? 'Недоступно в Web'
                : '${cache.entries.length} треков · ${_formatSize(cache.totalBytes)} из ${cache.limitMB} МБ',
            actionLabel: kIsWeb ? null : 'Очистить',
            onAction: kIsWeb || cache.entries.isEmpty
                ? null
                : () async {
                    await ref.read(offlineCacheProvider.notifier).clearAll();
                    if (context.mounted) {
                      AppToast.success(context, 'Оффлайн-аудио удалено');
                    }
                  },
          ),
          const SizedBox(height: 10),
          _StorageCard(
            icon: Icons.image_outlined,
            title: 'Кэш обложек',
            subtitle: kIsWeb
                ? 'Управляется браузером'
                : 'Дисковый кэш CachedNetworkImage',
            actionLabel: kIsWeb
                ? null
                : (_clearingImages ? 'Очистка...' : 'Очистить'),
            onAction: kIsWeb || _clearingImages ? null : _clearImageCache,
          ),
          const SizedBox(height: 10),
          _StorageCard(
            icon: Icons.lyrics_outlined,
            title: 'Кэш текстов песен',
            subtitle: '$lyricsCount треков в Hive',
            actionLabel: lyricsCount > 0 ? 'Очистить' : null,
            onAction: lyricsCount > 0
                ? () {
                    LyricsOfflineCache.clear();
                    setState(() {});
                    AppToast.info(context, 'Кэш текстов очищен');
                  }
                : null,
          ),
          const SizedBox(height: 10),
          _StorageCard(
            icon: Icons.history_rounded,
            title: 'История прослушиваний',
            subtitle: '$historyCount записей',
            actionLabel: historyCount > 0 ? 'Очистить' : null,
            onAction: historyCount > 0
                ? () {
                    ref.read(listeningHistoryProvider.notifier).clear();
                    AppToast.info(context, 'История очищена');
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

class _StorageCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _StorageCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141419),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.white70, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          if (actionLabel != null)
            TextButton(
              onPressed: onAction,
              child: Text(
                actionLabel!,
                style: TextStyle(
                  color: onAction == null ? Colors.white24 : Colors.redAccent,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}