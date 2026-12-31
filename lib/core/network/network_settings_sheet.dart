import 'package:flutter/material.dart';
import 'network_transport.dart';

/// Простой UI-блок «Сеть / Зеркала» для настроек приложения.
class NetworkSettingsSheet extends StatefulWidget {
  const NetworkSettingsSheet({super.key});

  @override
  State<NetworkSettingsSheet> createState() => _NetworkSettingsSheetState();
}

class _NetworkSettingsSheetState extends State<NetworkSettingsSheet> {
  late final TextEditingController _customCtrl;
  final Map<String, String> _statusMap = {};
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _customCtrl = TextEditingController(text: NetworkTransport.instance.customUrl);
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveCustom() async {
    await NetworkTransport.instance.setCustomUrl(_customCtrl.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('URL бэкенда сохранён')),
    );
  }

  Future<void> _checkAll() async {
    setState(() {
      _checking = true;
      _statusMap.clear();
    });
    for (final url in NetworkTransport.instance.mirrors) {
      final latency = await NetworkTransport.instance.checkHealth(url);
      if (!mounted) return;
      setState(() {
        _statusMap[url] = latency != null ? '${latency.inMilliseconds} ms' : 'Недоступно';
      });
    }
    if (mounted) {
      setState(() => _checking = false);
    }
  }

  Future<void> _refreshRemote() async {
    final ok = await NetworkTransport.instance.refreshRemoteMirrors();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? 'Список зеркал обновлён' : 'Не удалось обновить список зеркал'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: NetworkTransport.instance,
      builder: (context, _) {
        final t = NetworkTransport.instance;
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Сеть и зеркала API',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _customCtrl,
                decoration: InputDecoration(
                  labelText: 'Свой URL бэкенда (необязательно)',
                  hintText: 'https://mirror.example.com',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.save_rounded),
                    onPressed: _saveCustom,
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  ElevatedButton.icon(
                    onPressed: _checking ? null : _checkAll,
                    icon: const Icon(Icons.network_check_rounded, size: 18),
                    label: Text(_checking ? 'Проверка...' : 'Проверить'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _refreshRemote,
                    icon: const Icon(Icons.sync_rounded, size: 18),
                    label: const Text('Обновить список'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final url in t.mirrors)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    url == t.activeUrl ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: url == t.activeUrl ? const Color(0xFF00E5FF) : null,
                  ),
                  title: Text(url, style: const TextStyle(fontSize: 13)),
                  trailing: Text(
                    _statusMap[url] ?? (url == t.activeUrl ? 'Активно' : ''),
                    style: const TextStyle(fontSize: 12),
                  ),
                  onTap: () => t.setActiveUrl(url),
                ),
            ],
          ),
        );
      },
    );
  }
}