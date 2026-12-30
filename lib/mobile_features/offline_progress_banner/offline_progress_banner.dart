import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/core/services/offline_cache_service.dart';

class OfflineProgressBanner extends ConsumerWidget {
  const OfflineProgressBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (kIsWeb) return const SizedBox.shrink();
    final progress = ref.watch(
      offlineCacheProvider.select((s) => s.activePlaylistProgress),
    );
    if (progress == null || progress.isEmpty) return const SizedBox.shrink();

    final parts = progress.split('/').map((s) => int.tryParse(s.trim())).toList();
    final ratio = (parts.length == 2 && parts[0] != null && (parts[1] ?? 0) > 0)
        ? (parts[0]! / parts[1]!).clamp(0.0, 1.0)
        : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF141419),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.offline_pin_outlined,
                    size: 15, color: Colors.white70),
                const SizedBox(width: 6),
                Text(
                  'Сохранение плейлиста оффлайн: $progress',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 3,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}