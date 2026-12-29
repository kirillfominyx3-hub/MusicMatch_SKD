import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

enum AppToastType { success, error, info, like, unlike }

class _ToastItemData {
  final int id;
  final String message;
  final AppToastType type;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;

  _ToastItemData({
    required this.id,
    required this.message,
    required this.type,
    required this.duration,
    this.actionLabel,
    this.onAction,
  });
}

/// Элегантные всплывающие toast-уведомления в стиле Diary_appv2:
/// — с полоской прогресса автозакрытия внизу;
/// — с плавным стекингом (при появлении нового старые красиво уезжают вверх).
class AppToast {
  AppToast._();

  static OverlayEntry? _hostEntry;
  static _ToastStackHostState? _hostState;
  static int _nextId = 1;

  static void show(
    BuildContext context,
    String message, {
    AppToastType type = AppToastType.info,
    Duration duration = const Duration(milliseconds: 3000),
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final item = _ToastItemData(
      id: _nextId++,
      message: message,
      type: type,
      duration: duration,
      actionLabel: actionLabel,
      onAction: onAction,
    );

    if (_hostEntry == null || !_hostEntry!.mounted || _hostState == null) {
      _hostEntry = OverlayEntry(
        builder: (_) => _ToastStackHost(
          onMount: (state) {
            _hostState = state;
            state.addItem(item);
          },
          onEmpty: () {
            final entry = _hostEntry;
            _hostEntry = null;
            _hostState = null;
            if (entry != null && entry.mounted) {
              entry.remove();
            }
          },
        ),
      );
      overlay.insert(_hostEntry!);
    } else {
      _hostState!.addItem(item);
    }
  }

  static void success(BuildContext context, String message) =>
      show(context, message, type: AppToastType.success);

  static void error(BuildContext context, String message) =>
      show(context, message, type: AppToastType.error);

  static void info(BuildContext context, String message) =>
      show(context, message, type: AppToastType.info);

  static void like(
    BuildContext context,
    String message, {
    required bool isLiked,
  }) =>
      show(
        context,
        message,
        type: isLiked ? AppToastType.like : AppToastType.unlike,
      );
}

class _ToastStackHost extends StatefulWidget {
  final ValueChanged<_ToastStackHostState> onMount;
  final VoidCallback onEmpty;

  const _ToastStackHost({
    required this.onMount,
    required this.onEmpty,
  });

  @override
  State<_ToastStackHost> createState() => _ToastStackHostState();
}

class _ToastStackHostState extends State<_ToastStackHost> {
  static const int _maxVisible = 3;
  static const double _stackStep = 68.0;

  final List<_ToastItemData> _items = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onMount(this);
    });
  }

  void addItem(_ToastItemData item) {
    if (!mounted) return;
    setState(() {
      _items.insert(0, item);
      if (_items.length > _maxVisible) {
        _items.removeRange(_maxVisible, _items.length);
      }
    });
  }

  void removeItem(int id) {
    if (!mounted) return;
    setState(() {
      _items.removeWhere((e) => e.id == id);
    });
    if (_items.isEmpty) {
      widget.onEmpty();
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final isDesktop = screenWidth > 640;
    final baseBottom = 78.0 + bottomInset;

    return Stack(
      children: [
        for (int i = 0; i < _items.length; i++)
          AnimatedPositioned(
            key: ValueKey(_items[i].id),
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            right: isDesktop ? 22 : 16,
            left: isDesktop ? null : 16,
            bottom: baseBottom + i * _stackStep,
            child: AnimatedScale(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              scale: (1.0 - i * 0.035).clamp(0.88, 1.0),
              alignment: Alignment.bottomCenter,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 250),
                opacity: (1.0 - i * 0.12).clamp(0.65, 1.0),
                child: _ToastCard(
                  item: _items[i],
                  isDesktop: isDesktop,
                  onDismissed: () => removeItem(_items[i].id),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ToastCard extends StatefulWidget {
  final _ToastItemData item;
  final bool isDesktop;
  final VoidCallback onDismissed;

  const _ToastCard({
    required this.item,
    required this.isDesktop,
    required this.onDismissed,
  });

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard> with TickerProviderStateMixin {
  late final AnimationController _enterCtrl;
  late final Animation<double> _opacity;
  late final Animation<double> _scale;
  late final Animation<Offset> _slide;

  late final AnimationController _progressCtrl;
  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();

    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 220),
    );

    _opacity = CurvedAnimation(
      parent: _enterCtrl,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );

    _scale = Tween<double>(begin: 0.94, end: 1.0).animate(
      CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOutCubic),
    );

    _slide = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOutCubic),
    );

    _progressCtrl = AnimationController(
      vsync: this,
      duration: widget.item.duration,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _dismiss();
        }
      });

    _enterCtrl.forward();
    _progressCtrl.forward();
  }

  void _dismiss() {
    if (_isDismissing || !mounted) return;
    _isDismissing = true;
    _progressCtrl.stop();
    _enterCtrl.reverse().then((_) {
      if (mounted) widget.onDismissed();
    });
  }

  @override
  void dispose() {
    _progressCtrl.dispose();
    _enterCtrl.dispose();
    super.dispose();
  }

  (Color, IconData) _styleForType(AppToastType type) {
    switch (type) {
      case AppToastType.success:
        return (const Color(0xFF10B981), Icons.check_rounded);
      case AppToastType.error:
        return (const Color(0xFFEF4444), Icons.error_outline_rounded);
      case AppToastType.like:
        return (const Color(0xFFFF4D8D), Icons.favorite_rounded);
      case AppToastType.unlike:
        return (const Color(0xFF94A3B8), Icons.heart_broken_rounded);
      case AppToastType.info:
        return (const Color(0xFF00E5FF), Icons.info_outline_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (accent, icon) = _styleForType(widget.item.type);

    return IgnorePointer(
      ignoring: _isDismissing,
      child: MouseRegion(
        onEnter: (_) {
          if (!_isDismissing) _progressCtrl.stop();
        },
        onExit: (_) {
          if (!_isDismissing && _progressCtrl.status != AnimationStatus.completed) {
            _progressCtrl.forward();
          }
        },
        child: Material(
          color: Colors.transparent,
          child: FadeTransition(
            opacity: _opacity,
            child: SlideTransition(
              position: _slide,
              child: ScaleTransition(
                scale: _scale,
                child: SizedBox(
                  width: widget.isDesktop ? 340 : null,
                  child: RepaintBoundary(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(
                          sigmaX: kIsWeb ? 0.01 : 12,
                          sigmaY: kIsWeb ? 0.01 : 12,
                        ),
                        child: Container(
                          decoration: BoxDecoration(
                            color: kIsWeb
                                ? const Color(0xF2141226)
                                : const Color(0xE8141226),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: accent.withValues(alpha: 0.35),
                              width: 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: kIsWeb ? 0.30 : 0.45),
                                blurRadius: kIsWeb ? 10 : 20,
                                offset: const Offset(0, 6),
                              ),
                              if (!kIsWeb)
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.12),
                                  blurRadius: 14,
                                  offset: const Offset(0, 2),
                                ),
                            ],
                          ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 11, 10, 10),
                              child: Row(
                                children: [
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(icon, color: accent, size: 17),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Text(
                                      widget.item.message,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        height: 1.3,
                                      ),
                                    ),
                                  ),
                                  if (widget.item.actionLabel != null &&
                                      widget.item.onAction != null) ...[
                                    const SizedBox(width: 10),
                                    TextButton(
                                      onPressed: () {
                                        _dismiss();
                                        widget.item.onAction?.call();
                                      },
                                      style: TextButton.styleFrom(
                                        backgroundColor: const Color(0xFF7C4DFF)
                                            .withValues(alpha: 0.25),
                                        foregroundColor:
                                            const Color(0xFF00E5FF),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                      ),
                                      child: Text(
                                        widget.item.actionLabel!,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: _dismiss,
                                    borderRadius: BorderRadius.circular(6),
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.close_rounded,
                                        color: Colors.white38,
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Полоска обратного отсчёта внизу карточки
                            AnimatedBuilder(
                              animation: _progressCtrl,
                              builder: (context, _) {
                                final remaining =
                                    (1.0 - _progressCtrl.value).clamp(0.0, 1.0);
                                return Container(
                                  height: 2.5,
                                  width: double.infinity,
                                  color: accent.withValues(alpha: 0.14),
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: remaining,
                                    child: Container(
                                      height: 2.5,
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [
                                            accent.withValues(alpha: 0.75),
                                            accent,
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
