import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Плавная кнопка переключения треков с собственным AnimationController,
/// полностью независимым от перестройки плеера при смене трека.
class TransportBounceButton extends StatefulWidget {
  final IconData icon;
  final double size;
  final double buttonSize;
  final Color color;
  final String tooltip;
  final VoidCallback onPressed;

  const TransportBounceButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.size = 22,
    this.buttonSize = 36,
    this.color = Colors.white,
    this.tooltip = '',
  });

  @override
  State<TransportBounceButton> createState() => _TransportBounceButtonState();
}

class _TransportBounceButtonState extends State<TransportBounceButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  late final Animation<double> _bgAlpha;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _scale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.80)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 38,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.80, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 62,
      ),
    ]).animate(_ctrl);
    _bgAlpha = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 0.16),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.16, end: 0.0),
        weight: 65,
      ),
    ]).animate(_ctrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _handleTap() {
    HapticFeedback.selectionClick();
    _ctrl.forward(from: 0.0);
    // Даём браузеру/движку отрисовать первый кадр нажатия до синхронного ребилда плеера
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onPressed();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _handleTap,
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, child) {
                final hoverAlpha = _hovered ? 0.08 : 0.0;
                final alpha = (_bgAlpha.value > hoverAlpha
                        ? _bgAlpha.value
                        : hoverAlpha)
                    .clamp(0.0, 1.0);
                return Container(
                  width: widget.buttonSize,
                  height: widget.buttonSize,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: alpha),
                  ),
                  child: Transform.scale(
                    scale: _scale.value,
                    child: child,
                  ),
                );
              },
              child: Icon(
                widget.icon,
                size: widget.size,
                color: widget.color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
