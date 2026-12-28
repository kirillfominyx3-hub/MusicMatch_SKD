import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Плавная кнопка переключения треков (изолирована в RepaintBoundary,
/// чтобы синхронная перестройка плеера при смене трека не рвала анимацию нажатия).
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

class _TransportBounceButtonState extends State<TransportBounceButton> {
  bool _pressed = false;
  bool _hovered = false;

  void _handleTap() {
    HapticFeedback.selectionClick();
    // Лёгкий визуальный отскок, чтобы кадр нажатия гарантированно отрисовался до смены трека
    setState(() => _pressed = true);
    widget.onPressed();
    Future<void>.delayed(const Duration(milliseconds: 110), () {
      if (mounted) {
        setState(() => _pressed = false);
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
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: _handleTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOutCubic,
              width: widget.buttonSize,
              height: widget.buttonSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _pressed
                    ? Colors.white.withValues(alpha: 0.14)
                    : _hovered
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.transparent,
              ),
              child: AnimatedScale(
                scale: _pressed ? 0.82 : (_hovered ? 1.06 : 1.0),
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                child: Icon(
                  widget.icon,
                  size: widget.size,
                  color: _pressed ? Colors.white : widget.color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
