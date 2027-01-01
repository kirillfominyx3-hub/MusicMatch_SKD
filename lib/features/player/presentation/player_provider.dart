import 'music_match_audio_handler.dart';
// ============================================================
// ПРОВАЙДЕР АУДИО-ПЛЕЕРА
// Управляет воспроизведением, очередью, громкостью
// ============================================================

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:just_audio/just_audio.dart';
import 'package:musicmatch/mobile_features/index.dart';
import 'package:just_audio_background/just_audio_background.dart';

import '../../../core/domain/track.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/leaderboard_service.dart';
import '../../../core/services/music_service.dart';
import '../../../core/services/offline_cache_service.dart';

// Состояние плеера
class PlayerState {
  final Track? currentTrack;
  final List<Track> queue;
  final bool isPlaying;
  final bool isLoading;
  final Duration position;
  final Duration duration;
  final double volume;
  final LoopMode loopMode;
  final bool isShuffled;
  final bool autoRadio;
  final bool isFetchingRadio;

  const PlayerState({
    this.currentTrack,
    this.queue = const [],
    this.isPlaying = false,
    this.isLoading = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 1.0,
    this.loopMode = LoopMode.off,
    this.isShuffled = false,
    this.autoRadio = true,
    this.isFetchingRadio = false,
  });

  bool get hasTrack => currentTrack != null;

  double get progress =>
      duration.inMilliseconds > 0
          ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
          : 0.0;

  PlayerState copyWith({
    Track? currentTrack,
    bool clearTrack = false,
    List<Track>? queue,
    bool? isPlaying,
    bool? isLoading,
    Duration? position,
    Duration? duration,
    double? volume,
    LoopMode? loopMode,
    bool? isShuffled,
    bool? autoRadio,
    bool? isFetchingRadio,
  }) {
    return PlayerState(
      currentTrack: clearTrack ? null : (currentTrack ?? this.currentTrack),
      queue: queue ?? this.queue,
      isPlaying: isPlaying ?? this.isPlaying,
      isLoading: isLoading ?? this.isLoading,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      volume: volume ?? this.volume,
      loopMode: loopMode ?? this.loopMode,
      isShuffled: isShuffled ?? this.isShuffled,
      autoRadio: autoRadio ?? this.autoRadio,
      isFetchingRadio: isFetchingRadio ?? this.isFetchingRadio,
    );
  }
}

/// Режим компактных списков треков (синхронизируется с переключателем в Настройках).
final compactListsProvider = StateProvider<bool>(
  (ref) => Hive.isBoxOpen('user_prefs')
      ? (Hive.box('user_prefs').get('pref_compact_lists', defaultValue: false) as bool)
      : false,
);

/// Отдельный лёгкий провайдер текущей позиции воспроизведения (обновляется ~5 раз/сек).
/// Изолирован от [playerProvider], чтобы список треков, очередь, обложки и плеер
/// НЕ перестраивались 5 раз в секунду во время проигрывания.
final playerPositionProvider = StateProvider<Duration>((ref) => Duration.zero);

final playerProvider = StateNotifierProvider<PlayerNotifier, PlayerState>(
  (ref) => PlayerNotifier(ref, ref.read(musicServiceProvider)),
);

class PlayerNotifier extends StateNotifier<PlayerState> {
  final Ref _ref;
  final MusicService _musicService;
  final AudioPlayer _player = globalAudioHandler?.player ?? AudioPlayer();
  int get androidAudioSessionId => _player.androidAudioSessionId ?? 0;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _listeningTimer;
  int _pendingListeningSeconds = 0;
  int _playSeq = 0;
  String? _lastSavedTrackId;
  Duration _lastSavedPosition = Duration.zero;

  static Uri? _sanitizeHttpUri(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (!lower.startsWith('https://') && !lower.startsWith('http://')) {
      return null;
    }
    return Uri.tryParse(trimmed);
  }

  static bool _isIgnorablePlaybackAbort(Object e) {
    if (e is PlayerInterruptedException) return true;
    final msg = e.toString().toLowerCase();
    return msg.contains('aborterror') ||
        msg.contains('loading interrupted') ||
        msg.contains('fetching process for the media resource was aborted') ||
        msg.contains('interrupted by a new load request');
  }

  static double _loadInitialVolume() {
    if (!Hive.isBoxOpen('user_prefs')) return 1.0;
    final box = Hive.box('user_prefs');
    final remember = box.get('pref_remember_volume', defaultValue: true) as bool;
    if (!remember) return 1.0;
    final saved = box.get('pref_saved_volume', defaultValue: 1.0);
    if (saved is num) return saved.toDouble().clamp(0.0, 1.0);
    return 1.0;
  }

  PlayerNotifier(this._ref, this._musicService)
      : super(
          PlayerState(
            autoRadio: Hive.isBoxOpen('user_prefs')
                ? (Hive.box('user_prefs').get('pref_auto_radio', defaultValue: true) as bool)
                : true,
            volume: _loadInitialVolume(),
          ),
        ) {
    final initVol = state.volume;
    if (initVol > 0.0) _lastNonZeroVolume = initVol;
    if (initVol < 0.999) {
      unawaited(_player.setVolume(initVol));
    }
    _initListeners();
  }

  /// Запускает/останавливает таймер трекера прослушивания в зависимости от
  /// состояния воспроизведения: в фоне (на паузе) таймер не тикает.
  void _syncListeningTimer(bool playing) {
    if (playing) {
      _listeningTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
        _onListeningTick();
      });
    } else {
      _listeningTimer?.cancel();
      _listeningTimer = null;
    }
  }

  void _onListeningTick() {
    final track = state.currentTrack;
    if (!state.isPlaying || track == null || state.isLoading) return;
    _saveResumeProgress();
    _pendingListeningSeconds += 30;
    if (_pendingListeningSeconds >= 30) {
      final toSend = _pendingListeningSeconds;
      _pendingListeningSeconds = 0;
      final token = _ref.read(authUserProvider)?.token ?? '';
      if (token.isNotEmpty) {
        _ref
            .read(leaderboardServiceProvider)
            .reportListeningTime(seconds: toSend, token: token);
      }
    }
  }

  /// Сохраняет сессию возобновления в Hive только при реальном проигрывании.
  /// При [force] (pause/stop/смена трека) сохраняет текущую позицию сразу.
  void _saveResumeProgress({bool force = false}) {
    final track = state.currentTrack;
    if (track == null || state.isLoading) return;
    final pos = _player.position;
    if (!force &&
        _lastSavedTrackId == track.id &&
        (pos - _lastSavedPosition).abs() <= const Duration(seconds: 10)) {
      return;
    }
    ResumePlaybackHelper.save(track, pos);
    _lastSavedTrackId = track.id;
    _lastSavedPosition = pos;
  }

  void _initListeners() {
    // Обновляем ТОЛЬКО playerPositionProvider (не трогаем playerProvider -> 0 лишних ребилдов UI!)
    _subscriptions.add(_player.positionStream.listen((pos) {
      if (!mounted) return;
      if (_ref.read(playerPositionProvider).inMilliseconds != pos.inMilliseconds) {
        _ref.read(playerPositionProvider.notifier).state = pos;
      }
    }));

    // Слушаем длительность
    _subscriptions.add(_player.durationStream.listen((dur) {
      if (!mounted) return;
      if (dur != null && dur != state.duration) {
        state = state.copyWith(duration: dur);
      }
    }));

    // Слушаем уровень громкости
    _subscriptions.add(_player.volumeStream.listen((vol) {
      if (!mounted) return;
      if ((vol - state.volume).abs() > 0.001) {
        state = state.copyWith(volume: vol);
      }
    }));

    // Слушаем статус воспроизведения
    _subscriptions.add(_player.playerStateStream.listen((playerState) {
      if (!mounted) return;
      final wasPlaying = state.isPlaying;
      final nextLoading =
          playerState.processingState == ProcessingState.loading ||
              playerState.processingState == ProcessingState.buffering;
      if (state.isPlaying != playerState.playing ||
          state.isLoading != nextLoading) {
        state = state.copyWith(
          isPlaying: playerState.playing,
          isLoading: nextLoading,
        );
      }

      // Трекер прослушивания тикает только во время реального воспроизведения
      _syncListeningTimer(playerState.playing);
      if (wasPlaying && !playerState.playing) {
        _saveResumeProgress(force: true);
      }

      // Автоматически переключаем на следующий (если включено в настройках)
      if (playerState.processingState == ProcessingState.completed) {
        final autoPlay = Hive.isBoxOpen('user_prefs')
            ? (Hive.box('user_prefs').get('pref_auto_play', defaultValue: true) as bool)
            : true;
        if (autoPlay) {
          skipNext();
        }
      }
    }));

    // Защита от зависшего спиннера загрузки при обрыве мобильной сети
    _subscriptions.add(_player.playbackEventStream.listen(
      (_) {},
      onError: (Object _, StackTrace __) {
        if (!mounted) return;
        if (state.isLoading || state.isPlaying) {
          state = state.copyWith(isLoading: false, isPlaying: false);
        }
      },
    ));
  }

  // -----------------------------------------------------------
  // Воспроизвести трек
  // -----------------------------------------------------------
  Future<void> play(Track track, {List<Track>? queue}) async {
    final reqId = ++_playSeq;
    final effectiveQueue = queue ?? state.queue;
    if (state.currentTrack != null && state.currentTrack!.id != track.id) {
      _saveResumeProgress(force: true);
    }
    _lastSavedTrackId = null;
    _lastSavedPosition = Duration.zero;
    _ref.read(playerPositionProvider.notifier).state = Duration.zero;
    state = state.copyWith(
      currentTrack: track,
      isLoading: true,
      queue: effectiveQueue,
    );

    if (track.isLocal && kIsWeb) {
      state = state.copyWith(isLoading: false);
      return;
    }

    final currentIndex = effectiveQueue.indexWhere((t) => t.id == track.id);

    // Если это последний трек в очереди и включено «Радио по треку» — заранее подкидываем похожие
    if (state.autoRadio &&
        !track.isLocal &&
        state.loopMode == LoopMode.off &&
        currentIndex >= 0 &&
        currentIndex >= effectiveQueue.length - 1) {
      _appendRadioTracks(track);
    }

    try {
      final mediaTag = MediaItem(
        id: track.id,
        album: track.isLocal ? 'С телефона' : 'MusicMatch',
        title: track.title,
        artist: track.artist,
        artUri: _sanitizeHttpUri(track.thumbnailUrl),
      );

      final AudioSource source;
      final offlinePath = !kIsWeb && !track.isLocal
          ? _ref.read(offlineCacheProvider.notifier).getLocalPathIfValid(track)
          : null;
      if (track.isLocal && !kIsWeb && track.localPath != null) {
        source = AudioSource.file(track.localPath!, tag: mediaTag);
      } else if (offlinePath != null) {
        source = AudioSource.file(offlinePath, tag: mediaTag);
      } else {
        final rawTrackId = track.youtubeId?.trim() ?? '';
        if (rawTrackId.isEmpty ||
            rawTrackId.toLowerCase().startsWith('file:') ||
            rawTrackId.toLowerCase().startsWith('local:')) {
          state = state.copyWith(isLoading: false);
          return;
        }
        final streamUrl = _musicService.getStreamProxyUrl(
          rawTrackId,
          title: track.title,
          artist: track.artist,
        );
        final streamUri = _sanitizeHttpUri(streamUrl);
        if (streamUri == null) {
          state = state.copyWith(isLoading: false);
          return;
        }
        source = AudioSource.uri(streamUri, tag: mediaTag);
      }

      // Сначала дожидаемся setAudioSource, чтобы в браузере (just_audio_web)
      // HTMLAudioElement.play() не конфликтовал с .load() и не бросал Uncaught AbortError.
      globalAudioHandler?.onNext = skipNext;
      globalAudioHandler?.onPrevious = skipPrevious;
      globalAudioHandler?.setCurrentMediaItem(mediaTag);
      await _player.setAudioSource(source);
      if (reqId != _playSeq) return;

      // Запускаем воспроизведение без блокировки и гасим AbortError при быстром переключении треков
      unawaited(
        _player.play().catchError((Object e) {
          if (!_isIgnorablePlaybackAbort(e) && mounted && reqId == _playSeq) {
            state = state.copyWith(isLoading: false);
          }
        }),
      );

      // Прогреваем до 3 следующих треков в очереди уже ПОСЛЕ старта текущего, чтобы не отнимать слоты на сервере
      final prewarmNext = Hive.isBoxOpen('user_prefs')
          ? (Hive.box('user_prefs').get('pref_prewarm_next', defaultValue: true) as bool)
          : true;
      if (prewarmNext && currentIndex >= 0 && currentIndex < effectiveQueue.length - 1) {
        final endIdx = (currentIndex + 3).clamp(0, effectiveQueue.length - 1);
        for (var i = currentIndex + 1; i <= endIdx; i++) {
          final nextTrack = effectiveQueue[i];
          if (!nextTrack.isLocal &&
              nextTrack.youtubeId != null &&
              nextTrack.youtubeId!.isNotEmpty) {
            _musicService.prewarm(
              nextTrack.youtubeId!,
              title: nextTrack.title,
              artist: nextTrack.artist,
            );
          }
        }
      }
    } catch (e) {
      if (reqId != _playSeq || _isIgnorablePlaybackAbort(e)) {
        if (reqId == _playSeq && mounted) {
          state = state.copyWith(isLoading: false);
        }
        return;
      }
      if (mounted) {
        state = state.copyWith(isLoading: false);
      }
      rethrow;
    }
  }

  // -----------------------------------------------------------
  // Пауза / Воспроизведение
  // -----------------------------------------------------------
  Future<void> togglePlayPause() async {
    try {
      if (_player.playing) {
        await _player.pause();
      } else {
        await _player.play();
      }
    } catch (e) {
      if (!_isIgnorablePlaybackAbort(e)) {
        rethrow;
      }
    }
  }

  // -----------------------------------------------------------
  // Следующий / Предыдущий трек
  // -----------------------------------------------------------
  int _currentQueueIndex() {
    final current = state.currentTrack;
    if (current == null || state.queue.isEmpty) return -1;
    final exactIdx = state.queue.indexOf(current);
    if (exactIdx >= 0) return exactIdx;
    return state.queue.indexWhere((t) => t.id == current.id);
  }

  Future<void> skipNext() async {
    final queue = state.queue;
    if (queue.isEmpty || state.currentTrack == null) return;
    final currentIndex = _currentQueueIndex();
    if (state.isShuffled && queue.length > 1) {
      final nextIdx =
          (currentIndex + 1 + (DateTime.now().microsecondsSinceEpoch % (queue.length - 1))) %
              queue.length;
      await play(queue[nextIdx], queue: queue);
      return;
    }
    if (currentIndex >= 0 && currentIndex < queue.length - 1) {
      await play(queue[currentIndex + 1], queue: queue);
    } else if (state.loopMode == LoopMode.all && queue.isNotEmpty) {
      await play(queue.first, queue: queue);
    } else if (state.autoRadio && state.currentTrack != null) {
      final seqBefore = _playSeq;
      final added = await _appendRadioTracks(state.currentTrack!);
      if (!mounted || seqBefore != _playSeq) return;
      if (added.isNotEmpty) {
        await play(added.first, queue: state.queue);
      }
    }
  }

  /// Включает / выключает бесконечное автопродолжение («Радио по треку»).
  void toggleAutoRadio() {
    final next = !state.autoRadio;
    state = state.copyWith(autoRadio: next);
    if (Hive.isBoxOpen('user_prefs')) {
      Hive.box('user_prefs').put('pref_auto_radio', next);
    }
    if (next && state.currentTrack != null) {
      final idx = _currentQueueIndex();
      if (idx >= 0 && idx >= state.queue.length - 1) {
        _appendRadioTracks(state.currentTrack!);
      }
    }
  }

  Future<List<Track>> _appendRadioTracks(Track seed) async {
    if (state.isFetchingRadio) return const [];
    state = state.copyWith(isFetchingRadio: true);
    try {
      final existingIds = state.queue.map((t) => t.id).toSet();
      existingIds.add(seed.id);
      final radioTracks = await _musicService.getRadioTracks(
        seed,
        excludeIds: existingIds.toList(),
        limit: 5,
      );
      if (radioTracks.isEmpty) {
        state = state.copyWith(isFetchingRadio: false);
        return const [];
      }
      final currentQueueIds = state.queue.map((t) => t.id).toSet();
      final fresh =
          radioTracks.where((t) => !currentQueueIds.contains(t.id)).toList();
      if (fresh.isNotEmpty) {
        state = state.copyWith(
          queue: [...state.queue, ...fresh],
          isFetchingRadio: false,
        );
      } else {
        state = state.copyWith(isFetchingRadio: false);
      }
      return fresh;
    } catch (_) {
      state = state.copyWith(isFetchingRadio: false);
      return const [];
    }
  }

  Future<void> skipPrevious() async {
    if (state.currentTrack == null) return;
    // Если прошло больше 3 секунд — перемотать в начало
    if (_player.position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      return;
    }
    final queue = state.queue;
    final currentIndex = _currentQueueIndex();
    if (currentIndex > 0) {
      await play(queue[currentIndex - 1], queue: queue);
    } else {
      await _player.seek(Duration.zero);
    }
  }

  // -----------------------------------------------------------
  // Перемотка
  // -----------------------------------------------------------
  Future<void> seek(Duration position) async {
    final maxMs = state.duration.inMilliseconds;
    final clampedMs = maxMs > 0
        ? position.inMilliseconds.clamp(0, maxMs)
        : (position.inMilliseconds < 0 ? 0 : position.inMilliseconds);
    final clamped = Duration(milliseconds: clampedMs);
    _ref.read(playerPositionProvider.notifier).state = clamped;
    await _player.seek(clamped);
  }

  Future<void> seekBy(Duration delta) async {
    if (!state.hasTrack) return;
    await seek(_player.position + delta);
  }

  // -----------------------------------------------------------
  // Управление очередью
  // -----------------------------------------------------------
  Future<void> playFromQueue(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    await play(state.queue[index], queue: state.queue);
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= state.queue.length) return;
    final target = state.queue[index];
    if (state.currentTrack?.id == target.id) return;
    final updated = List<Track>.from(state.queue)..removeAt(index);
    state = state.copyWith(queue: updated);
  }

  void clearUpNext() {
    final current = state.currentTrack;
    if (current == null) {
      state = state.copyWith(queue: const []);
      return;
    }
    final idx = _currentQueueIndex();
    if (idx < 0) {
      state = state.copyWith(queue: [current]);
      return;
    }
    state = state.copyWith(queue: state.queue.sublist(0, idx + 1));
  }

  // -----------------------------------------------------------
  // Воспроизвести список треков в перемешанном порядке
  // -----------------------------------------------------------
  Future<void> playShuffled(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    final shuffled = List<Track>.from(tracks)..shuffle();
    await play(shuffled.first, queue: shuffled);
  }

  // -----------------------------------------------------------
  // Добавить трек в очередь
  // -----------------------------------------------------------
  bool addToQueue(Track track) {
    if (state.queue.any((t) => t.id == track.id)) {
      return false;
    }
    state = state.copyWith(queue: [...state.queue, track]);
    return true;
  }

  // -----------------------------------------------------------
  // Переключение режима повтора
  // -----------------------------------------------------------
  Future<void> cycleLoopMode() async {
    final next = switch (state.loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    await _player.setLoopMode(next);
    state = state.copyWith(loopMode: next);
  }

  // -----------------------------------------------------------
  // Перемешать очередь
  // -----------------------------------------------------------
  Future<void> toggleShuffle() async {
    await _player.setShuffleModeEnabled(!state.isShuffled);
    state = state.copyWith(isShuffled: !state.isShuffled);
  }

  double _lastNonZeroVolume = 1.0;

  // -----------------------------------------------------------
  // Регулирование громкости (0.0 .. 1.0)
  // -----------------------------------------------------------
  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    if (clamped > 0.0) {
      _lastNonZeroVolume = clamped;
    }
    await _player.setVolume(clamped);
    state = state.copyWith(volume: clamped);
    if (Hive.isBoxOpen('user_prefs')) {
      final box = Hive.box('user_prefs');
      final remember = box.get('pref_remember_volume', defaultValue: true) as bool;
      if (remember) {
        box.put('pref_saved_volume', clamped);
      }
    }
  }

  // -----------------------------------------------------------
  // Включение / выключение звука (Mute)
  // -----------------------------------------------------------
  Future<void> toggleMute() async {
    if (state.volume > 0.0) {
      _lastNonZeroVolume = state.volume;
      await setVolume(0.0);
    } else {
      await setVolume(_lastNonZeroVolume > 0.0 ? _lastNonZeroVolume : 1.0);
    }
  }

  Future<void> setSpeed(double speed) async {
    await _player.setSpeed(speed.clamp(0.5, 2.0));
  }

  Future<void> setPitch(double pitch) async {
    if (kIsWeb) return;
    await _player.setPitch(pitch.clamp(0.5, 2.0));
  }

  @override
  void dispose() {
    _saveResumeProgress(force: true);
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _listeningTimer?.cancel();
    _listeningTimer = null;
    _player.dispose();
    super.dispose();
  }
}
