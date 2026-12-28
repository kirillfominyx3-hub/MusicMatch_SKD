import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/domain/track.dart';
import '../../../../core/presentation/app_toast.dart';
import '../../../player/presentation/player_provider.dart';
import '../playlists_provider.dart';

Future<void> showAiPlaylistGeneratorSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _AiPlaylistGeneratorSheet(),
  );
}

class _MoodPreset {
  final String emoji;
  final String label;
  final String prompt;
  final List<Color> colors;

  const _MoodPreset({
    required this.emoji,
    required this.label,
    required this.prompt,
    required this.colors,
  });
}

const _moodPresets = <_MoodPreset>[
  _MoodPreset(
    emoji: '🌙',
    label: 'Ночная поездка',
    prompt: 'ночная поездка по пустому городу, синтвейв и атмосферный фонк',
    colors: [Color(0xFF7C4DFF), Color(0xFF00C2FF)],
  ),
  _MoodPreset(
    emoji: '🔥',
    label: 'Зал и драйв',
    prompt: 'мощная энергичная музыка для тренировки в зале, бас и драйв',
    colors: [Color(0xFFFF2E63), Color(0xFFFF7A18)],
  ),
  _MoodPreset(
    emoji: '🌧️',
    label: 'Дождь и Lo-Fi',
    prompt: 'спокойный lo-fi и мягкая электроника для вечера под дождём',
    colors: [Color(0xFF14B8A6), Color(0xFF6366F1)],
  ),
  _MoodPreset(
    emoji: '🎧',
    label: 'Фокус и работа',
    prompt: 'ненавязчивая электроника и инструментал для глубокой концентрации',
    colors: [Color(0xFF06B6D4), Color(0xFF2563EB)],
  ),
  _MoodPreset(
    emoji: '☕',
    label: 'Утренний инди',
    prompt: 'лёгкий инди-рок и тёплый поп для хорошего утра',
    colors: [Color(0xFFF59E0B), Color(0xFFEC4899)],
  ),
  _MoodPreset(
    emoji: '🖤',
    label: 'Грустный пост-панк',
    prompt: 'атмосферный русский пост-панк и меланхоличная альтернатива',
    colors: [Color(0xFF64748B), Color(0xFF7C3AED)],
  ),
];

class _AiPlaylistGeneratorSheet extends ConsumerStatefulWidget {
  const _AiPlaylistGeneratorSheet();

  @override
  ConsumerState<_AiPlaylistGeneratorSheet> createState() =>
      _AiPlaylistGeneratorSheetState();
}

class _AiPlaylistGeneratorSheetState
    extends ConsumerState<_AiPlaylistGeneratorSheet>
    with SingleTickerProviderStateMixin {
  final _promptCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  late final AnimationController _pulseCtrl;

  bool _useTastes = false;
  bool _generating = false;
  bool _saving = false;
  int _remainingToday = 10;
  int _dailyLimit = 10;
  String? _error;

  String _description = '';
  bool _aiPowered = false;
  List<Track> _tracks = [];

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _loadQuota();
  }

  Future<void> _loadQuota() async {
    final (rem, lim) =
        await ref.read(playlistsProvider.notifier).fetchAiPlaylistQuota();
    if (mounted) {
      setState(() {
        _remainingToday = rem;
        _dailyLimit = lim;
      });
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _promptCtrl.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _generate([String? overridePrompt]) async {
    final prompt = (overridePrompt ?? _promptCtrl.text).trim();
    if (prompt.isEmpty) {
      AppToast.show(
        context,
        'Опишите настроение или выберите готовый вайб',
        type: AppToastType.info,
      );
      return;
    }
    if (overridePrompt != null) {
      _promptCtrl.text = overridePrompt;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _generating = true;
      _error = null;
    });

    final draft = await ref.read(playlistsProvider.notifier).generateAiPlaylist(
          prompt: prompt,
          count: 10,
          useTastes: _useTastes,
        );
    if (!mounted) return;

    setState(() {
      _generating = false;
      if (draft.remainingToday != null) {
        _remainingToday = draft.remainingToday!;
      }
      if (draft.dailyLimit != null) {
        _dailyLimit = draft.dailyLimit!;
      }
      if (draft.hasError) {
        _error = draft.error;
      } else {
        _titleCtrl.text = draft.title;
        _description = draft.description;
        _aiPowered = draft.aiPowered;
        _tracks = List<Track>.from(draft.tracks);
        if (_tracks.isEmpty) {
          _error = 'Не удалось найти треки по этому запросу. Попробуйте иначе.';
        }
      }
    });
  }

  Future<void> _savePlaylist() async {
    if (_saving || _tracks.isEmpty) return;
    setState(() => _saving = true);
    try {
      final created =
          await ref.read(playlistsProvider.notifier).saveAiPlaylistDraft(
                title: _titleCtrl.text.trim(),
                description: _description,
                tracks: _tracks,
              );
      if (!mounted) return;
      if (created != null) {
        AppToast.success(context, 'Плейлист «${created.name}» сохранён!');
        Navigator.of(context).pop();
      } else {
        AppToast.error(context, 'Не удалось сохранить плейлист');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _playAll() {
    if (_tracks.isEmpty) return;
    ref.read(playerProvider.notifier).play(_tracks.first, queue: _tracks);
    AppToast.success(context, 'Запущена ИИ-подборка (${_tracks.length} треков)');
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.88;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 640, maxHeight: maxH),
          child: Container(
            margin: const EdgeInsets.fromLTRB(10, 12, 10, 0),
            decoration: BoxDecoration(
              color: const Color(0xFF111116),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 28,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  _buildHeader(),
                  Flexible(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildPromptSection(),
                          const SizedBox(height: 14),
                          _buildMoodPresets(),
                          const SizedBox(height: 14),
                          _buildTastesToggle(),
                          if (_error != null) ...[
                            const SizedBox(height: 14),
                            _buildErrorBanner(_error!),
                          ],
                          if (_generating) ...[
                            const SizedBox(height: 20),
                            _buildLoadingCard(),
                          ] else if (_tracks.isNotEmpty) ...[
                            const SizedBox(height: 20),
                            _buildResultSection(),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_tracks.isNotEmpty && !_generating)
                    _buildResultActionDock(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: const Color(0xFF1C1C23),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.10),
              ),
            ),
            child: const Icon(
              Icons.auto_awesome_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ИИ-подбор плейлиста',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Опишите вайб — соберём готовую подборку треков',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.58),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
              ),
            ),
            child: Text(
              '$_remainingToday/$_dailyLimit',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Закрыть',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, color: Colors.white54),
          ),
        ],
      ),
    );
  }

  Widget _buildPromptSection() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _promptCtrl,
            maxLength: 160,
            enabled: !_generating,
            style: const TextStyle(color: Colors.white, fontSize: 14),
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _generate(),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'Например: ночной город, неон и лёгкая электроника...',
              hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
              filled: true,
              fillColor: const Color(0xFF0B0B0F),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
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
          height: 46,
          child: ElevatedButton(
            onPressed: _generating ? null : () => _generate(),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF0A0A0D),
              disabledBackgroundColor: Colors.white24,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Icon(Icons.auto_awesome_rounded, size: 19),
          ),
        ),
      ],
    );
  }

  Widget _buildMoodPresets() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final preset in _moodPresets)
          GestureDetector(
            onTap: _generating ? null : () => _generate(preset.prompt),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF18181F),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(preset.emoji, style: const TextStyle(fontSize: 13)),
                  const SizedBox(width: 6),
                  Text(
                    preset.label,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.88),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTastesToggle() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.tune_rounded,
            size: 17,
            color: Colors.white60,
          ),
          const SizedBox(width: 9),
          const Expanded(
            child: Text(
              'Учитывать мои музыкальные вкусы',
              style: TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ),
          Switch(
            value: _useTastes,
            activeTrackColor: Colors.white,
            activeThumbColor: const Color(0xFF0A0A0D),
            inactiveTrackColor: Colors.white.withValues(alpha: 0.12),
            inactiveThumbColor: Colors.white70,
            onChanged: _generating
                ? null
                : (v) => setState(() => _useTastes = v),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String text) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded,
              color: Colors.redAccent, size: 18),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingCard() {
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, __) {
        final glow = 0.04 + 0.05 * _pulseCtrl.value;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: glow),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.10),
            ),
          ),
          child: const Column(
            children: [
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
              ),
              SizedBox(height: 14),
              Text(
                'ИИ подбирает треки под настроение…',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'Отфильтровываем 30с превью и длинные миксы',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildResultSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _titleCtrl,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'Название плейлиста',
                  labelStyle: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                  ),
                  filled: true,
                  fillColor: const Color(0xFF0B0B0F),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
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
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Сгенерировать заново',
              onPressed: _generating ? null : () => _generate(),
              icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
            ),
          ],
        ),
        if (_description.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                _aiPowered ? Icons.auto_awesome_rounded : Icons.music_note_rounded,
                size: 14,
                color: Colors.white60,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _description,
                  style: const TextStyle(color: Colors.white60, fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        for (var i = 0; i < _tracks.length; i++)
          _buildPreviewTrackTile(_tracks[i], i),
      ],
    );
  }

  Widget _buildPreviewTrackTile(Track track, int index) {
    final thumb = track.thumbnailUrl ?? '';
    final hasThumb = thumb.startsWith('http');
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.fromLTRB(10, 2, 6, 2),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: hasThumb
              ? CachedNetworkImage(
                  imageUrl: thumb,
                  width: 44,
                  height: 44,
                  memCacheWidth: 96,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => _thumbPlaceholder(),
                )
              : _thumbPlaceholder(),
        ),
        title: Text(
          track.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          track.artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        onTap: () => ref
            .read(playerProvider.notifier)
            .play(track, queue: _tracks),
        trailing: IconButton(
          tooltip: 'Убрать из подборки',
          icon: const Icon(Icons.close_rounded, color: Colors.white38, size: 18),
          onPressed: () => setState(() => _tracks.removeAt(index)),
        ),
      ),
    );
  }

  Widget _thumbPlaceholder() {
    return Container(
      width: 44,
      height: 44,
      color: const Color(0xFF1F2235),
      child: const Icon(Icons.music_note_rounded,
          color: Colors.white38, size: 20),
    );
  }

  Widget _buildResultActionDock() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      decoration: BoxDecoration(
        color: const Color(0xFF0E0E12),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 46,
              child: OutlinedButton.icon(
                onPressed: _saving ? null : _playAll,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text(
                  'Слушать',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _saving ? null : _savePlaylist,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF0A0A0D),
                  disabledBackgroundColor: Colors.white24,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF0A0A0D),
                        ),
                      )
                    : const Icon(Icons.playlist_add_check_rounded, size: 20),
                label: Text(
                  'Сохранить (${_tracks.length})',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
