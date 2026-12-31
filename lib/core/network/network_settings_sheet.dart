import 'package:flutter/material.dart';
import 'embedded_transport.dart';

/// Упрощённый экран настройки сети для пользователя:
/// вся работа с зеркалами и серверами управляется с панели владельца.
class NetworkSettingsSheet extends StatefulWidget {
  const NetworkSettingsSheet({super.key});

  @override
  State<NetworkSettingsSheet> createState() => _NetworkSettingsSheetState();
}

class _NetworkSettingsSheetState extends State<NetworkSettingsSheet> {
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: EmbeddedTransport.instance,
      builder: (context, _) {
        final e = EmbeddedTransport.instance;
        final activeName = e.activeServer?.name;

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Режим сети',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Для Wi-Fi используйте обычный режим. Если мобильный интернет не открывает треки — включите «Белые списки».',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<TransportNetworkMode>(
                    segments: const [
                      ButtonSegment(
                        value: TransportNetworkMode.wifi,
                        label: Text('Wi-Fi'),
                        icon: Icon(Icons.wifi_rounded, size: 18),
                      ),
                      ButtonSegment(
                        value: TransportNetworkMode.whitelist,
                        label: Text('Белые списки'),
                        icon: Icon(Icons.cell_tower_rounded, size: 18),
                      ),
                    ],
                    selected: {e.networkMode},
                    onSelectionChanged: (s) async {
                      final next = s.first;
                      await e.setNetworkMode(next);
                      if (next == TransportNetworkMode.whitelist) {
                        await e.start();
                      } else {
                        await e.stop();
                      }
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                if (e.filteredServers.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: e.filteredServers.any((s) => s.id == e.activeServerId)
                        ? e.activeServerId
                        : e.filteredServers.first.id,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Сервер',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: e.filteredServers
                        .map((s) => DropdownMenuItem(
                              value: s.id,
                              child: Text(s.name, overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (id) async {
                      if (id == null) return;
                      await e.selectServer(id, restartIfRunning: true);
                      if (e.networkMode == TransportNetworkMode.whitelist && !e.isRunning) {
                        await e.start();
                      }
                      if (mounted) setState(() {});
                    },
                  ),
                ] else if (activeName != null && activeName.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Активный сервер: $activeName',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}