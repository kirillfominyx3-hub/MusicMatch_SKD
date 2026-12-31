// ============================================================
// ДИАЛОГ НАСТРОЙКИ СЕРВЕРА (ДЛЯ ТЕСТИРОВАНИЯ И CLOUDFLARE)
// ============================================================

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/api_config.dart';
import '../network/network_settings_sheet.dart';

Future<void> showServerSettingsDialog(BuildContext context, WidgetRef ref) async {
  final currentUrl = ref.read(apiBaseUrlProvider);
  final controller = TextEditingController(text: currentUrl);
  String? testStatus;
  bool isTesting = false;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        backgroundColor: const Color(0xFF161622),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.cloud_outlined, color: Color(0xFF7C4DFF), size: 22),
            SizedBox(width: 8),
            Text(
              'Подключение к серверу',
              style: TextStyle(fontSize: 16, color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Укажите адрес бэкенда (например, ваш Cloudflare Tunnel URL для друзей или localhost для локального теста):',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              style: const TextStyle(fontSize: 13, color: Colors.white),
              decoration: InputDecoration(
                hintText: 'https://xxxx.trycloudflare.com',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF0D0D14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF7C4DFF)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (testStatus != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  testStatus!,
                  style: TextStyle(
                    fontSize: 12,
                    color: testStatus!.contains('✓') ? const Color(0xFF03DAC6) : Colors.redAccent,
                  ),
                ),
              ),
            Row(
              children: [
                OutlinedButton(
                  onPressed: isTesting
                      ? null
                      : () async {
                          setState(() {
                            isTesting = true;
                            testStatus = 'Проверка...';
                          });
                          try {
                            final target = ApiConfig.cleanUrl(controller.text);
                            final resp = await Dio(
                              BaseOptions(connectTimeout: const Duration(seconds: 4)),
                            ).get('$target/health');
                            if (!context.mounted) return;
                            if (resp.statusCode == 200) {
                              setState(() {
                                testStatus = 'Связь установлена ✓ (status: 200)';
                                isTesting = false;
                              });
                            } else {
                              setState(() {
                                testStatus = 'Ответ: ${resp.statusCode}';
                                isTesting = false;
                              });
                            }
                          } catch (e) {
                            if (!context.mounted) return;
                            setState(() {
                              testStatus = 'Ошибка подключения к серверу';
                              isTesting = false;
                            });
                          }
                        },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    side: const BorderSide(color: Colors.white24),
                  ),
                  child: const Text('Проверить', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () {
                    controller.text = ApiConfig.defaultUrl;
                  },
                  child: const Text('localhost', style: TextStyle(fontSize: 11, color: Colors.white54)),
                ),
                TextButton(
                  onPressed: () {
                    showModalBottomSheet(
                      context: ctx,
                      isScrollControlled: true,
                      backgroundColor: const Color(0xFF161622),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                      ),
                      builder: (_) => const SafeArea(child: NetworkSettingsSheet()),
                    );
                  },
                  child: const Text('Зеркала', style: TextStyle(fontSize: 11, color: Color(0xFF00E5FF))),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () async {
              final newUrl = controller.text.trim();
              if (newUrl.isNotEmpty) {
                await ref.read(apiBaseUrlProvider.notifier).setUrl(newUrl);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7C4DFF),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
            child: const Text('Сохранить', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    ),
  );
}
