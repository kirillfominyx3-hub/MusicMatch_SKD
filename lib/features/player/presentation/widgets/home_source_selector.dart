part of '../home_screen.dart';

// -----------------------------------------------------------
// Фирменный бейдж стриминг-платформы (Spotify, SoundCloud, YouTube Music)
// -----------------------------------------------------------
class _PlatformBadge extends StatelessWidget {
  final String source;
  final bool isMini;

  const _PlatformBadge({required this.source, this.isMini = false});

  @override
  Widget build(BuildContext context) {
    Color color;
    String label;

    if (source == 'vk') {
      color = const Color(0xFF0077FF);
      label = 'VK Музыка';
    } else if (source == 'soundcloud') {
      color = const Color(0xFFFF5500);
      label = 'SoundCloud';
    } else if (source == 'spotify') {
      color = const Color(0xFF1ED760);
      label = 'Spotify';
    } else {
      color = const Color(0xFFFF4444);
      label = 'YouTube';
    }

    if (isMini) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.8), width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreamingLogo(source: source, size: 10),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 8.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      margin: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.55), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StreamingLogo(source: source, size: 10),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------
// Селектор стримингов (Все стриминги, Spotify, SoundCloud, YouTube Music)
// -----------------------------------------------------------
class _StreamingSourceSelector extends StatelessWidget {
  final String selectedSource;
  final ValueChanged<String> onSourceChanged;

  const _StreamingSourceSelector({
    required this.selectedSource,
    required this.onSourceChanged,
  });

  static const _sources = [
    ('Все стриминги (Микс)', 'all'),
    ('Любимые', 'liked'),
    ('VK Музыка', 'vk'),
    ('Spotify Hits', 'spotify'),
    ('SoundCloud', 'soundcloud'),
    ('YouTube Music', 'youtube'),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 10),
      child: SizedBox(
        height: 42,
        child: _HorizontalScrollControls(
          arrowTop: 7,
          arrowSize: 28,
          builder: (controller) => ListView.builder(
            controller: controller,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _sources.length,
            itemBuilder: (context, index) {
              final item = _sources[index];
              final isSelected = selectedSource == item.$2;

              return GestureDetector(
                onTap: () => onSourceChanged(item.$2),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF7C4DFF).withValues(alpha: 0.32)
                        : Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: isSelected
                          ? const Color(0xFF00E5FF)
                          : Colors.white.withValues(alpha: 0.12),
                      width: isSelected ? 1.5 : 1.0,
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: const Color(0xFF7C4DFF).withValues(alpha: 0.35),
                              blurRadius: 10,
                              offset: const Offset(0, 2),
                            )
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      StreamingLogo(source: item.$2, size: 17),
                      const SizedBox(width: 8),
                      Text(
                        item.$1,
                        style: TextStyle(
                          color: isSelected ? Colors.white : Colors.white70,
                          fontSize: 12.5,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
