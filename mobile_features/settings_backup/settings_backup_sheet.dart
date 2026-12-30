import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';

const _kBackupPrefixes = <String>[
  'pref_',
  'mobile_listening_history_v1',
  'mobile_timecode_bookmarks_v1',
  'offline_cache_limit_mb',
];

Future<void> showSettingsBackupSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF141419),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _SettingsBackupSheet(),
  );
}

class _SettingsBackupSheet extends StatefulWidget {
  const _SettingsBackupSheet();

  @override
  State<_SettingsBackupSheet> createState() => _SettingsBackupSheetState();
}

class _SettingsBackupSheetState extends State<_SettingsBackupSheet> {
  final _importCtrl = TextEditingController();

  @override
  void dispose() {
    _importCtrl.dispose();
    super.dispose();
  }

  String _exportJson() {
    if (!Hive.isBoxOpen('user_prefs')) return '{}';
    final box = Hive.box('user_prefs');
    final out = <String, dynamic>{};
    for (final k in box.keys) {
      final ks = k.toString();
      final match = _kBackupPrefixes.any(
        (p) => ks == p || ks.startsWith(p),
      );
      if (match) {
        out[ks] = box.get(k);
      }
    }
    return const JsonEncoder.withIndent('  ').convert(out);
  }

  Future<void> _copyBackup() async {
    final jsonStr = _exportJson();
    await Clipboard.setData(ClipboardData(text: jsonStr));
    if (mounted) {
      AppToast.success(context, 'Бэкап настроек скопирован в буфер');
    }
  }

  Future<void> _restoreBackup() async {
    if (!Hive.isBoxOpen('user_prefs')) return;
    final raw = _importCtrl.text.trim();
    if (raw.isEmpty) {
      AppToast.error(context, 'Вставьте JSON бэкапа');
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        AppToast.error(context, 'Неверный формат JSON');
        return;
      }
      final box = Hive.box('user_prefs');
      var count = 0;
      for (final entry in decoded.entries) {
        final ks = entry.key.toString();
        final allowed = _kBackupPrefixes.any(
          (p) => ks == p || ks.startsWith(p),
        );
        if (allowed) {
          await box.put(ks, entry.value);
          count++;
        }
      }
      if (mounted) {
        Navigator.pop(context);
        AppToast.success(context, 'Восстановлено ключей: $count');
      }
    } catch (_) {
      if (mounted) {
        AppToast.error(context, 'Не удалось разобрать JSON');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          14,
          16,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Бэкап настроек (JSON)',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Сохраняет переключатели плеера, лимит оффлайн-памяти, историю и закладки (без токенов и паролей).',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF0A0A0D),
                ),
                onPressed: _copyBackup,
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Скопировать экспорт JSON'),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _importCtrl,
              minLines: 3,
              maxLines: 5,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
              decoration: InputDecoration(
                hintText: 'Вставьте JSON для восстановления...',
                hintStyle: const TextStyle(color: Colors.white38),
                filled: true,
                fillColor: const Color(0xFF1E1E26),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                ),
                onPressed: _restoreBackup,
                icon: const Icon(Icons.restore_rounded, size: 18),
                label: const Text('Восстановить из JSON'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}