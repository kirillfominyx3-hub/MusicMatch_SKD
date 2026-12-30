import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';

import 'sleep_timer_provider.dart';

Future<void> showSleepTimerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: const Color(0xFF141419),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _SleepTimerSheet(),
  );
}

class _SleepTimerSheet extends ConsumerWidget {
  const _SleepTimerSheet();

  String _fmt(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timer = ref.watch(sleepTimerProvider);
    const options = [15, 30, 45, 60];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const Icon(Icons.bedtime_outlined,
                    color: Colors.white, size: 20),
                const SizedBox(width: 8),
                const Text(
                  'Таймер сна',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (timer.remaining != null)
                  Text(
                    _fmt(timer.remaining!),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                if (timer.stopAtTrackEnd)
                  const Text(
                    'В конце трека',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            for (final min in options)
              ListTile(
                title: Text(
                  'Через $min мин',
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
                trailing: const Icon(Icons.chevron_right_rounded,
                    color: Colors.white38, size: 18),
                onTap: () {
                  ref.read(sleepTimerProvider.notifier).startMinutes(min);
                  Navigator.pop(context);
                  AppToast.info(context, 'Таймер сна: $min мин');
                },
              ),
            ListTile(
              title: const Text(
                'В конце текущего трека',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
              trailing: const Icon(Icons.skip_next_rounded,
                  color: Colors.white38, size: 18),
              onTap: () {
                ref.read(sleepTimerProvider.notifier).stopAfterCurrentTrack();
                Navigator.pop(context);
                AppToast.info(context, 'Остановим в конце текущего трека');
              },
            ),
            if (timer.isActive)
              ListTile(
                leading: const Icon(Icons.close_rounded,
                    color: Colors.redAccent, size: 20),
                title: const Text(
                  'Выключить таймер',
                  style: TextStyle(color: Colors.redAccent, fontSize: 14),
                ),
                onTap: () {
                  ref.read(sleepTimerProvider.notifier).cancel();
                  Navigator.pop(context);
                  AppToast.info(context, 'Таймер сна выключен');
                },
              ),
          ],
        ),
      ),
    );
  }
}