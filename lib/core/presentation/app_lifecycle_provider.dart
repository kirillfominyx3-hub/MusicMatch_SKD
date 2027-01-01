import 'package:flutter_riverpod/flutter_riverpod.dart';

/// true, когда приложение ушло в фон (AppLifecycleState != resumed).
/// Используется фоновыми таймерами (опрос чата и т.п.), чтобы не тратить батарею.
final appInBackgroundProvider = StateProvider<bool>((ref) => false);
