import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

final playbackSpeedProvider = StateProvider<double>((ref) => 1.0);
final playbackPitchProvider = StateProvider<double>((ref) => 1.0);

Future<void> showPlaybackSpeedSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: const Color(0xFF141419),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _PlaybackSpeedSheet(),
  );
}

class _PlaybackSpeedSheet extends ConsumerWidget {
  const _PlaybackSpeedSheet();

  Future<void> _apply(
    WidgetRef ref, {
    required double speed,
    required double pitch,
  }) async {
    final s = speed.clamp(0.5, 2.0);
    final p = pitch.clamp(0.5, 2.0);
    ref.read(playbackSpeedProvider.notifier).state = s;
    ref.read(playbackPitchProvider.notifier).state = p;
    final notifier = ref.read(playerProvider.notifier);
    await notifier.setSpeed(s);
    if (!kIsWeb) {
      await notifier.setPitch(p);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(playbackSpeedProvider);
    final pitch = ref.watch(playbackPitchProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const Icon(Icons.speed_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                const Text(
                  'Скорость и тон',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    await _apply(ref, speed: 1.0, pitch: 1.0);
                    if (context.mounted) {
                      AppToast.info(context, 'Скорость сброшена на 1.0x');
                    }
                  },
                  child: const Text(
                    'Сброс',
                    style: TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Скорость: ${speed.toStringAsFixed(2)}x',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            Slider(
              value: speed,
              min: 0.5,
              max: 2.0,
              divisions: 30,
              activeColor: Colors.white,
              inactiveColor: Colors.white24,
              onChanged: (v) => _apply(ref, speed: v, pitch: pitch),
            ),
            if (!kIsWeb) ...[
              Text(
                'Высота тона (Pitch): ${pitch.toStringAsFixed(2)}x',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              Slider(
                value: pitch,
                min: 0.5,
                max: 2.0,
                divisions: 30,
                activeColor: Colors.white,
                inactiveColor: Colors.white24,
                onChanged: (v) => _apply(ref, speed: speed, pitch: v),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _PresetChip(
                  label: 'Slowed (0.85x)',
                  selected: (speed - 0.85).abs() < 0.02,
                  onTap: () => _apply(ref, speed: 0.85, pitch: 0.88),
                ),
                _PresetChip(
                  label: 'Обычная (1.0x)',
                  selected: (speed - 1.0).abs() < 0.02 && (pitch - 1.0).abs() < 0.02,
                  onTap: () => _apply(ref, speed: 1.0, pitch: 1.0),
                ),
                _PresetChip(
                  label: 'Nightcore (1.25x)',
                  selected: (speed - 1.25).abs() < 0.02,
                  onTap: () => _apply(ref, speed: 1.25, pitch: 1.18),
                ),
                _PresetChip(
                  label: '1.5x',
                  selected: (speed - 1.5).abs() < 0.02,
                  onTap: () => _apply(ref, speed: 1.5, pitch: 1.0),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: Colors.white,
      backgroundColor: const Color(0xFF1E1E26),
      labelStyle: TextStyle(
        color: selected ? const Color(0xFF0A0A0D) : Colors.white70,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
    );
  }
}