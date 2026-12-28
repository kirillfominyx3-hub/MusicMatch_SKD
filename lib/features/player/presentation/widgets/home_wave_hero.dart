import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:palette_generator/palette_generator.dart';

import '../../../playlists/presentation/playlists_provider.dart';
import '../../../playlists/presentation/widgets/ai_playlist_sheet.dart';
import '../player_provider.dart';

/// Дефолтный спокойный акцент, когда трек не играет или обложка недоступна.
const Color kDefaultEditorialAccent = Color(0xFF9EA4B8);

/// Извлекает и кэширует акцентный цвет обложки текущего трека.
final currentTrackAccentProvider = FutureProvider<Color>((ref) async {
  final thumb = ref.watch(
    playerProvider.select((s) => s.currentTrack?.thumbnailUrl),
  );
  if (thumb == null ||
      (!thumb.startsWith('https://') && !thumb.startsWith('http://'))) {
    return kDefaultEditorialAccent;
  }
  try {
    final palette = await PaletteGenerator.fromImageProvider(
      CachedNetworkImageProvider(thumb, maxWidth: 96, maxHeight: 96),
      size: const Size(64, 64),
      maximumColorCount: 8,
    ).timeout(const Duration(seconds: 3));
    final raw = palette.vibrantColor?.color ??
        palette.lightVibrantColor?.color ??
        palette.dominantColor?.color ??
        kDefaultEditorialAccent;
    final hsl = HSLColor.fromColor(raw);
    // Нормализуем яркость и насыщенность, чтобы цвет всегда гармонировал с тёмным фоном
    return hsl
        .withSaturation(hsl.saturation.clamp(0.18, 0.58))
        .withLightness(hsl.lightness.clamp(0.42, 0.62))
        .toColor();
  } catch (_) {
    return kDefaultEditorialAccent;
  }
});

/// Editorial dark Hero-блок «Моя Волна» + компактная сетка быстрого доступа.
/// Без неоновых рамок и лишнего визуального шума — фокус на типографике,
/// обложке/акценте текущего трека и быстром запуске.
class HomeWaveHeroSection extends ConsumerWidget {
  final VoidCallback onStartWave;
  final ValueChanged<String> onMoodTap;
  final VoidCallback onOpenLiked;
  final VoidCallback onOpenTastes;

  const HomeWaveHeroSection({
    super.key,
    required this.onStartWave,
    required this.onMoodTap,
    required this.onOpenLiked,
    required this.onOpenTastes,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider.select((s) => s.playlists));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    final currentTrack = ref.watch(playerProvider.select((s) => s.currentTrack));
    final accent =
        ref.watch(currentTrackAccentProvider).valueOrNull ??
            kDefaultEditorialAccent;
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Editorial Hero-карточка «Моя Волна»
          AnimatedContainer(
            duration: const Duration(milliseconds: 520),
            curve: Curves.easeOutCubic,
            width: double.infinity,
            padding: EdgeInsets.all(isWide ? 24 : 18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    accent.withValues(alpha: 0.22),
                    const Color(0xFF17171D),
                  ),
                  const Color(0xFF131318),
                  const Color(0xFF101014),
                ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.06),
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 350),
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isPlaying
                                      ? const Color(0xFF1ED760)
                                      : accent,
                                ),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                isPlaying ? 'СЕЙЧАС В ЭФИРЕ' : 'ПЕРСОНАЛЬНЫЙ МИКС',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.52),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1.1,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Моя Волна',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: isWide ? 28 : 23,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.7,
                              height: 1.1,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            currentTrack != null && isPlaying
                                ? '${currentTrack.title} · ${currentTrack.artist}'
                                : 'Непрерывный поток треков под ваше настроение',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.58),
                              fontSize: 13,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    _WavePlayButton(
                      onTap: onStartWave,
                      accent: accent,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _MoodChip(
                      label: 'Бодрое',
                      onTap: () => onMoodTap('энергичная музыка драйв'),
                    ),
                    _MoodChip(
                      label: 'Ночной вайб',
                      onTap: () => onMoodTap('ночной синтвейв атмосфера'),
                    ),
                    _MoodChip(
                      label: 'Фокус',
                      onTap: () => onMoodTap('lo-fi chill beats'),
                    ),
                    _MoodChip(
                      label: 'Собрать с ИИ',
                      icon: Icons.auto_awesome_rounded,
                      onTap: () => showAiPlaylistGeneratorSheet(context),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (playlists.isNotEmpty) ...[
            const SizedBox(height: 14),
            // 2. Компактная сетка быстрого доступа к плейлистам (Spotify editorial style)
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 680 ? 3 : 2;
                const spacing = 8.0;
                final tileWidth =
                    (constraints.maxWidth - spacing * (cols - 1)) / cols;
                final shown = playlists.take(cols == 3 ? 6 : 4).toList();

                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final pl in shown)
                      _QuickAccessTile(
                        width: tileWidth,
                        title: pl.name,
                        subtitle: '${pl.tracks.length} треков',
                        coverUrl: pl.tracks.isNotEmpty
                            ? pl.tracks.first.thumbnailUrl
                            : null,
                        onTap: () {
                          if (pl.tracks.isNotEmpty) {
                            ref
                                .read(playerProvider.notifier)
                                .play(pl.tracks.first, queue: pl.tracks);
                          } else {
                            context.go('/playlists');
                          }
                        },
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _WavePlayButton extends StatefulWidget {
  final VoidCallback onTap;
  final Color accent;

  const _WavePlayButton({required this.onTap, required this.accent});

  @override
  State<_WavePlayButton> createState() => _WavePlayButtonState();
}

class _WavePlayButtonState extends State<_WavePlayButton> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.94 : (_hovered ? 1.05 : 1.0),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.play_arrow_rounded,
                  color: Color(0xFF0A0A0D),
                  size: 22,
                ),
                SizedBox(width: 4),
                Text(
                  'Слушать',
                  style: TextStyle(
                    color: Color(0xFF0A0A0D),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MoodChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback onTap;

  const _MoodChip({
    required this.label,
    this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: Colors.white.withValues(alpha: 0.85)),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAccessTile extends StatefulWidget {
  final double width;
  final String title;
  final String subtitle;
  final String? coverUrl;
  final VoidCallback onTap;

  const _QuickAccessTile({
    required this.width,
    required this.title,
    required this.subtitle,
    this.coverUrl,
    required this.onTap,
  });

  @override
  State<_QuickAccessTile> createState() => _QuickAccessTileState();
}

class _QuickAccessTileState extends State<_QuickAccessTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final hasCover = widget.coverUrl != null &&
        (widget.coverUrl!.startsWith('https://') ||
            widget.coverUrl!.startsWith('http://'));

    return SizedBox(
      width: widget.width,
      height: 54,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: _hovered
                  ? const Color(0xFF1F1F26)
                  : const Color(0xFF15151A),
              borderRadius: BorderRadius.circular(10),
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                SizedBox(
                  width: 54,
                  height: 54,
                  child: hasCover
                      ? CachedNetworkImage(
                          imageUrl: widget.coverUrl!,
                          fit: BoxFit.cover,
                          memCacheWidth: 108,
                          memCacheHeight: 108,
                          errorWidget: (_, __, ___) => _tilePlaceholder(),
                        )
                      : _tilePlaceholder(),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.44),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tilePlaceholder() {
    return Container(
      color: const Color(0xFF202028),
      child: Icon(
        Icons.queue_music_rounded,
        color: Colors.white.withValues(alpha: 0.45),
        size: 20,
      ),
    );
  }
}
