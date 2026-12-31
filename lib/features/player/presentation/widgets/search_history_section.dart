import 'package:musicmatch/core/presentation/app_colors.dart';
import 'package:flutter/material.dart';

/// Отображает сворачиваемую историю поисковых запросов с возможностью
/// повторного поиска, удаления отдельного запроса и полной очистки истории.
class SearchHistorySection extends StatefulWidget {
  final List<String> history;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onRemove;
  final VoidCallback onClearAll;
  final bool compact;
  final bool initiallyExpanded;

  const SearchHistorySection({
    super.key,
    required this.history,
    required this.onSelect,
    required this.onRemove,
    required this.onClearAll,
    this.compact = true,
    this.initiallyExpanded = true,
  });

  @override
  State<SearchHistorySection> createState() => _SearchHistorySectionState();
}

class _SearchHistorySectionState extends State<SearchHistorySection> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.history.isEmpty) return const SizedBox.shrink();

    if (widget.compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              InkWell(
                onTap: _toggleExpanded,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history, size: 14, color: context.textMuted),
                      const SizedBox(width: 5),
                      Text(
                        'История поиска',
                        style: TextStyle(
                          color: context.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: context.hoverBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${widget.history.length}',
                          style: TextStyle(
                            color: context.textMuted,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 16,
                          color: context.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_expanded)
                TextButton.icon(
                  onPressed: widget.onClearAll,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: Icon(Icons.delete_outline, size: 13, color: context.textMuted),
                  label: Text(
                    'Очистить',
                    style: TextStyle(color: context.textMuted, fontSize: 11),
                  ),
                ),
            ],
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            crossFadeState:
                _expanded ? CrossFadeState.showFirst : CrossFadeState.showSecond,
            firstChild: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.history.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, index) {
                    final item = widget.history[index];
                    return InputChip(
                      label: Text(
                        item,
                        style: TextStyle(color: context.textPrimary, fontSize: 12),
                      ),
                      avatar: Icon(Icons.history, size: 14, color: Color(0xFF00E5FF)),
                      backgroundColor: context.chipIdleBg,
                      side: BorderSide(color: context.borderStrong),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      deleteIcon: Icon(Icons.close, size: 14, color: context.textSecondary),
                      deleteButtonTooltipMessage: 'Удалить из истории',
                      onPressed: () => widget.onSelect(item),
                      onDeleted: () => widget.onRemove(item),
                    );
                  },
                ),
              ),
            ),
            secondChild: const SizedBox.shrink(),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              InkWell(
                onTap: _toggleExpanded,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history, size: 16, color: Color(0xFF00E5FF)),
                      const SizedBox(width: 6),
                      Text(
                        'История поиска',
                        style: TextStyle(
                          color: context.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: context.hoverBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${widget.history.length}',
                          style: TextStyle(
                            color: context.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_expanded)
                TextButton.icon(
                  onPressed: widget.onClearAll,
                  icon: Icon(Icons.delete_outline, size: 15, color: context.textSecondary),
                  label: Text(
                    'Очистить всё',
                    style: TextStyle(color: context.textSecondary, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        if (_expanded)
          Expanded(
            child: ListView.builder(
              itemCount: widget.history.length,
              itemBuilder: (context, index) {
                final item = widget.history[index];
                return ListTile(
                  dense: true,
                  leading: Icon(Icons.history, size: 18, color: context.textMuted),
                  title: Text(
                    item,
                    style: TextStyle(color: context.textPrimary, fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    icon: Icon(Icons.close, size: 17, color: context.textMuted),
                    tooltip: 'Удалить из истории',
                    onPressed: () => widget.onRemove(item),
                  ),
                  onTap: () => widget.onSelect(item),
                );
              },
            ),
          ),
      ],
    );
  }
}
