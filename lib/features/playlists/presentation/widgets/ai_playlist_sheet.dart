import '../../../../core/presentation/app_colors.dart';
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
              color: context.surfaceColor,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border.all(
                color: context.borderColor,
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
                      color: context.borderStrong,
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
              color: context.surfaceAlt,
              border: Border.all(
                color: context.borderColor,
              ),
            ),
            child: Icon(
              Icons.auto_awesome_rounded,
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
                  'ИИ-подбор плейлиста',
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Опишите вайб — соберём готовую подборку треков',
                  style: TextStyle(
                    color: context.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: context.borderColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: context.borderStrong,
              ),
            ),
            child: Text(
              '$_remainingToday/$_dailyLimit',
              style: TextStyle(
                color: context.textSecondary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Закрыть',
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(Icons.close_rounded, color: context.textMuted),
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
            style: TextStyle(color: context.textPrimary, fontSize: 14),
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _generate(),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'Например: ночной город, неон и лёгкая электроника...',
              hintStyle: TextStyle(color: context.textMuted, fontSize: 13),
              filled: true,
              fillColor: context.bgColor,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: context.borderColor,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: context.textMuted,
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
              backgroundColor: context.chipSelectedBg,
              foregroundColor: context.chipSelectedFg,
              disabledBackgroundColor: context.borderStrong,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Icon(Icons.auto_awesome_rounded, size: 19),
          ),
        ),
      ],
    );
  }

  Widget _buildTastesToggle() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: context.hoverBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.borderColor),
      ),
      child: Row(
        children: [
          Icon(
            Icons.tune_rounded,
            size: 17,
            color: context.textSecondary,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              'Учитывать мои музыкальные вкусы',
              style: TextStyle(color: context.textSecondary, fontSize: 12.5),
            ),
          ),
          Switch(
            value: _useTastes,
            activeTrackColor: context.chipSelectedBg,
            activeThumbColor: context.chipSelectedFg,
            inactiveTrackColor: context.borderStrong,
            inactiveThumbColor: context.textSecondary,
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
          Icon(Icons.info_outline_rounded,
              color: Colors.redAccent, size: 18),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: context.textPrimary, fontSize: 12.5),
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
              color: context.borderColor,
            ),
          ),
          child: Column(
            children: [
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: context.textPrimary,
                ),
              ),
              SizedBox(height: 14),
              Text(
                'ИИ подбирает треки под настроение…',
                style: TextStyle(
                  color: context.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'Отфильтровываем 30с превью и длинные миксы',
                style: TextStyle(color: context.textSecondary, fontSize: 12),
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
                style: TextStyle(
                  color: context.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'Название плейлиста',
                  labelStyle: TextStyle(
                    color: context.textMuted,
                    fontSize: 12,
                  ),
                  filled: true,
                  fillColor: context.bgColor,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: context.borderColor,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: context.textMuted,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Сгенерировать заново',
              onPressed: _generating ? null : () => _generate(),
              icon: Icon(Icons.refresh_rounded, color: context.textSecondary),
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
                color: context.textSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _description,
                  style: TextStyle(color: context.textSecondary, fontSize: 12.5),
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
        color: context.hoverBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.chipIdleBg),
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
          style: TextStyle(
            color: context.textPrimary,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          track.artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.textMuted, fontSize: 12),
        ),
        onTap: () => ref
            .read(playerProvider.notifier)
            .play(track, queue: _tracks),
        trailing: IconButton(
          tooltip: 'Убрать из подборки',
          icon: Icon(Icons.close_rounded, color: context.textMuted, size: 18),
          onPressed: () => setState(() => _tracks.removeAt(index)),
        ),
      ),
    );
  }

  Widget _thumbPlaceholder() {
    return Container(
      width: 44,
      height: 44,
      color: context.surfaceAlt,
      child: Icon(Icons.music_note_rounded,
          color: context.textMuted, size: 20),
    );
  }

  Widget _buildResultActionDock() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      decoration: BoxDecoration(
        color: context.bgColor,
        border: Border(
          top: BorderSide(color: context.borderColor),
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
                  foregroundColor: context.textPrimary,
                  side: BorderSide(
                    color: context.borderStrong,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: Icon(Icons.play_arrow_rounded, size: 20),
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
                  backgroundColor: context.chipSelectedBg,
                  foregroundColor: context.chipSelectedFg,
                  disabledBackgroundColor: context.borderStrong,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _saving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.chipSelectedFg,
                        ),
                      )
                    : Icon(Icons.playlist_add_check_rounded, size: 20),
                label: Text(
                  'Сохранить (${_tracks.length})',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
