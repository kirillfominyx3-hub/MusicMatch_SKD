import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

class SleepTimerState {
  final Duration? remaining;
  final bool stopAtTrackEnd;
  final String? startTrackId;

  const SleepTimerState({
    this.remaining,
    this.stopAtTrackEnd = false,
    this.startTrackId,
  });

  bool get isActive => remaining != null || stopAtTrackEnd;
}

final sleepTimerProvider =
    StateNotifierProvider<SleepTimerNotifier, SleepTimerState>(
  (ref) => SleepTimerNotifier(ref),
);

class SleepTimerNotifier extends StateNotifier<SleepTimerState> {
  final Ref _ref;
  Timer? _timer;
  ProviderSubscription<String?>? _trackSub;

  SleepTimerNotifier(this._ref) : super(const SleepTimerState());

  void startMinutes(int minutes) {
    cancel();
    if (minutes <= 0) return;
    state = SleepTimerState(remaining: Duration(minutes: minutes));
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final rem = state.remaining;
      if (rem == null) {
        cancel();
        return;
      }
      final next = rem - const Duration(seconds: 1);
      if (next <= Duration.zero) {
        _pauseAndClear();
      } else {
        state = SleepTimerState(remaining: next);
      }
    });
  }

  void stopAfterCurrentTrack() {
    cancel();
    final currentId = _ref.read(playerProvider).currentTrack?.id;
    if (currentId == null) return;
    state = SleepTimerState(stopAtTrackEnd: true, startTrackId: currentId);
    _trackSub = _ref.listen<String?>(
      playerProvider.select((s) => s.currentTrack?.id),
      (prev, next) {
        if (state.stopAtTrackEnd && next != state.startTrackId) {
          _pauseAndClear();
        }
      },
    );
  }

  Future<void> _pauseAndClear() async {
    final notifier = _ref.read(playerProvider.notifier);
    if (_ref.read(playerProvider).isPlaying) {
      await notifier.togglePlayPause();
    }
    cancel();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _trackSub?.close();
    _trackSub = null;
    state = const SleepTimerState();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _trackSub?.close();
    super.dispose();
  }
}