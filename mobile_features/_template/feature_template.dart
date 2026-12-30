// ============================================================
// ШАБЛОН НОВОЙ МОБИЛЬНОЙ ФИЧИ ДЛЯ MusicMatch
// ============================================================
// Скопируй эту папку в `mobile_features/<feature_name>/`,
// переименуй классы и добавь export в `mobile_features/index.dart`.
//
// Требования:
// - Чистая тёмная тема (#0A0A0D / #141419 / Colors.white*).
// - Без BackdropFilter / ImageFilter.blur (GPU-фризы на Android).
// - Для CachedNetworkImage — только memCacheWidth (НЕ memCacheHeight).
// - Для dart:io / path_provider — делай *_io.dart и *_stub.dart (Web-безопасно).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Пример провайдера состояния фичи.
final sampleFeatureEnabledProvider = StateProvider<bool>((ref) => false);

/// Пример экрана / виджета фичи.
class SampleFeatureScreen extends ConsumerWidget {
  const SampleFeatureScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(sampleFeatureEnabledProvider);
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Новая фича',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: Center(
        child: SwitchListTile(
          value: enabled,
          activeThumbColor: Colors.white,
          title: const Text(
            'Пример переключателя',
            style: TextStyle(color: Colors.white),
          ),
          onChanged: (v) =>
              ref.read(sampleFeatureEnabledProvider.notifier).state = v,
        ),
      ),
    );
  }
}
