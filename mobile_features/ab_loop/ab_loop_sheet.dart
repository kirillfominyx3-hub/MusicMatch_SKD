import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

class AbLoopState {
  final Duration? start;
  final Duration? end;
  final bool enabled;

  const AbLoopState({this.start, this.end, this.enabled = false});

  bool get isActive =>
      enabled && start != null && end != null && end! > start!;
}

final abLoopProvider = StateNotifierProvider<AbLoopNotifier, AbLoopState>(
  (ref) => AbLoopNotifier(ref),
);

class AbLoopNotifier extends StateNotifier<AbLoopState> {
  final Ref _ref;
  ProviderSubscription<Duration>? _posSub;

  AbLoopNotifier(this._ref) : super(const AbLoopState()) {
    _posSub = _ref.listen<Duration>(playerPositionProvider, (_, pos) {
      if (!state.isActive) return;
      if (pos >= state.end!) {
        _ref.read(playerProvider.notifier).seek(state.start!);
      }
    });
  }

  void setPointA(Duration pos) {
    final end = (state.end != null && state.end! > pos) ? state.end : null;
    state = AbLoopState(start: pos, end: end, enabled: end != null);
  }

  void setPointB(Duration pos) {
    final start = state.start ?? Duration.zero;
    if (pos <= start) return;
    state = AbLoopState(start: start, end: pos, enabled: true);
  }

  void clear() => state = const AbLoopState();

  @override
  void dispose() {
    _posSub?.close();
    super.dispose();
  }
}

Future<void> showAbLoopSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    backgroundColor: const Color(0xFF141419),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _AbLoopSheet(),
  );
}

class _AbLoopSheet extends ConsumerWidget {
  const _AbLoopSheet();

  String _fmt(Duration? d) {
    if (d == null) return '—';
    final total = d.inSeconds;
    final m = total ~/ 60;
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loop = ref.watch(abLoopProvider);
    final pos = ref.watch(playerPositionProvider);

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
            Text(
              'A–B повтор (${_fmt(loop.start)} → ${_fmt(loop.end)})',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF0A0A0D),
                    ),
                    onPressed: () {
                      ref.read(abLoopProvider.notifier).setPointA(pos);
                      AppToast.info(context, 'Точка A: ${_fmt(pos)}');
                    },
                    child: Text('Точка A (${_fmt(loop.start)})'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF262630),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      ref.read(abLoopProvider.notifier).setPointB(pos);
                      AppToast.info(context, 'Точка B: ${_fmt(pos)}');
                    },
                    child: Text('Точка B (${_fmt(loop.end)})'),
                  ),
                ),
              ],
            ),
            if (loop.start != null || loop.end != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    side: BorderSide(
                      color: Colors.redAccent.withValues(alpha: 0.4),
                    ),
                  ),
                  onPressed: () {
                    ref.read(abLoopProvider.notifier).clear();
                    Navigator.pop(context);
                  },
                  child: const Text('Сбросить A–B повтор'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}