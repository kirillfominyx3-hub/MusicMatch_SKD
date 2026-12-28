part of '../home_screen.dart';

// -----------------------------------------------------------
// Тихий бейдж платформы (точка цвета источника + название без рамок)
// -----------------------------------------------------------
class _PlatformBadge extends StatelessWidget {
  final String source;
  final bool isMini;

  const _PlatformBadge({required this.source, this.isMini = false});

  static Color _sourceColor(String source) {
    switch (source) {
      case 'vk':
        return const Color(0xFF4C9BFF);
      case 'soundcloud':
        return const Color(0xFFFF7A33);
      case 'spotify':
        return const Color(0xFF1ED760);
      default:
        return const Color(0xFFFF5A5A);
    }
  }

  static String _sourceLabel(String source) {
    switch (source) {
      case 'vk':
        return 'VK';
      case 'soundcloud':
        return 'SoundCloud';
      case 'spotify':
        return 'Spotify';
      default:
        return 'YouTube';
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _sourceColor(source);
    final label = _sourceLabel(source);

    if (isMini) {
      return Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.45),
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------
// Минималистичные фильтры-чипы источников (editorial dark)
// -----------------------------------------------------------
class _StreamingSourceSelector extends StatelessWidget {
  final String selectedSource;
  final ValueChanged<String> onSourceChanged;

  const _StreamingSourceSelector({
    required this.selectedSource,
    required this.onSourceChanged,
  });

  static const _sources = [
    ('Все', 'all'),
    ('Любимые', 'liked'),
    ('VK Музыка', 'vk'),
    ('Spotify', 'spotify'),
    ('SoundCloud', 'soundcloud'),
    ('YouTube', 'youtube'),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: _HorizontalScrollControls(
        arrowTop: 4,
        arrowSize: 28,
        builder: (controller) => ListView.builder(
          controller: controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: _sources.length,
          itemBuilder: (context, index) {
            final item = _sources[index];
            final isSelected = selectedSource == item.$2;

            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Material(
                color: isSelected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  onTap: () => onSourceChanged(item.$2),
                  borderRadius: BorderRadius.circular(999),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 8,
                    ),
                    child: Center(
                      child: Text(
                        item.$1,
                        style: TextStyle(
                          color: isSelected
                              ? const Color(0xFF0A0A0D)
                              : Colors.white.withValues(alpha: 0.85),
                          fontSize: 12.5,
                          fontWeight:
                              isSelected ? FontWeight.w700 : FontWeight.w500,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
