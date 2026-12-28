part of '../playlists_screen.dart';

const _playlistColorPalette = [
  '#7C4DFF',
  '#00E5FF',
  '#FF4081',
  '#00E676',
  '#FF9100',
  '#E040FB',
  '#2979FF',
  '#FF5252',
];

Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  ref.read(playlistsProvider.notifier).refresh();
  await showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    backgroundColor: const Color(0xFF141419),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => Consumer(
      builder: (ctx, cRef, _) {
        final plState = cRef.watch(playlistsProvider);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Добавить в плейлист',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final created = await showPlaylistEditorDialog(context, cRef);
                        if (created != null) {
                          final ok = await cRef
                              .read(playlistsProvider.notifier)
                              .addTrack(created.id, track);
                          if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok
                                      ? 'Добавлено в «${created.name}»'
                                      : 'Не удалось добавить трек',
                                ),
                              ),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.add, size: 18, color: Color(0xFF00E5FF)),
                      label: const Text(
                        'Новый',
                        style: TextStyle(color: Color(0xFF00E5FF)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (plState.playlists.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text(
                      'У вас пока нет плейлистов. Нажмите «+ Новый», чтобы создать первый и сразу добавить трек.',
                      style: TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 300),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: plState.playlists.length,
                      itemBuilder: (_, idx) {
                        final pl = plState.playlists[idx];
                        final alreadyIn = pl.tracks.any((t) => t.id == track.id);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [pl.colorValue, pl.colorValue.withValues(alpha: 0.45)],
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.queue_music, color: Colors.white, size: 20),
                          ),
                          title: Text(
                            pl.name,
                            style: const TextStyle(color: Colors.white, fontSize: 14),
                          ),
                          subtitle: Text(
                            '${pl.trackCount} треков',
                            style: const TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                          trailing: alreadyIn
                              ? const Icon(Icons.check_circle, color: Color(0xFF00E676))
                              : const Icon(Icons.add_circle_outline, color: Color(0xFF00E5FF)),
                          onTap: () async {
                            final ok = await cRef
                                .read(playlistsProvider.notifier)
                                .addTrack(pl.id, track);
                            if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    ok
                                        ? 'Трек добавлен в «${pl.name}»'
                                        : 'Не удалось добавить трек',
                                  ),
                                ),
                              );
                            }
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<Playlist?> showPlaylistEditorDialog(
  BuildContext context,
  WidgetRef ref, {
  Playlist? existing,
}) async {
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  final descCtrl = TextEditingController(text: existing?.description ?? '');
  String selectedColor = existing?.coverColor ?? _playlistColorPalette.first;

  return showDialog<Playlist?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        backgroundColor: const Color(0xFF18162A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        title: Text(
          existing == null ? 'Новый плейлист' : 'Редактировать плейлист',
          style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 300, maxWidth: 400),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: const InputDecoration(
                    labelText: 'Название плейлиста',
                    hintText: 'Например: Ночная дорога',
                    labelStyle: TextStyle(color: Colors.white60),
                    hintStyle: TextStyle(color: Colors.white30),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Описание (необязательно)',
                    labelStyle: TextStyle(color: Colors.white60),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Цвет обложки',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _playlistColorPalette.map((hex) {
                    final color = Color(int.parse('FF${hex.substring(1)}', radix: 16));
                    final isSelected = selectedColor.toUpperCase() == hex.toUpperCase();
                    return GestureDetector(
                      onTap: () => setDialogState(() => selectedColor = hex),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: isSelected
                              ? Border.all(color: Colors.white, width: 2.5)
                              : null,
                        ),
                        child: isSelected
                            ? const Icon(Icons.check, size: 16, color: Colors.white)
                            : null,
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7C4DFF),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) return;
              if (existing == null) {
                final created = await ref
                    .read(playlistsProvider.notifier)
                    .createPlaylist(
                      name: name,
                      description: descCtrl.text.trim(),
                      coverColor: selectedColor,
                    );
                if (ctx.mounted) Navigator.pop(ctx, created);
              } else {
                final ok = await ref
                    .read(playlistsProvider.notifier)
                    .updatePlaylist(
                      playlistId: existing.id,
                      name: name,
                      description: descCtrl.text.trim(),
                      coverColor: selectedColor,
                    );
                if (ctx.mounted) {
                  Navigator.pop(
                    ctx,
                    ok
                        ? existing.copyWith(
                            name: name,
                            description: descCtrl.text.trim(),
                            coverColor: selectedColor,
                          )
                        : null,
                  );
                }
              }
            },
            child: Text(existing == null ? 'Создать' : 'Сохранить'),
          ),
        ],
      ),
    ),
  );
}

Future<void> showImportVKPlaylistDialog(BuildContext context, WidgetRef ref) async {
  final urlCtrl = TextEditingController();
  final nameCtrl = TextEditingController();
  bool isLoading = false;
  String? errorMsg;

  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: !isLoading,
      builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) => AlertDialog(
        backgroundColor: const Color(0xFF18162A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.download_rounded, color: Color(0xFF60A5FA), size: 22),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Импорт из VK Музыки',
                style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Вставьте публичную ссылку на плейлист, альбом или трек VK (vk.com / vk.ru):',
                style: TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: urlCtrl,
                enabled: !isLoading,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Ссылка VK Музыки',
                  hintText: 'https://vk.com/music/playlist/...',
                  labelStyle: TextStyle(color: Colors.white60),
                  hintStyle: TextStyle(color: Colors.white24),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Colors.white24),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                enabled: !isLoading,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Название плейлиста (опционально)',
                  hintText: 'Возьмём из VK автоматически',
                  labelStyle: TextStyle(color: Colors.white60),
                  hintStyle: TextStyle(color: Colors.white24),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Colors.white24),
                  ),
                ),
              ),
              if (errorMsg != null) ...[
                const SizedBox(height: 10),
                Text(
                  errorMsg!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ],
              if (isLoading) ...[
                const SizedBox(height: 14),
                const Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF60A5FA)),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Загружаем и подбираем треки...',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: isLoading ? null : () => Navigator.pop(ctx),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0077FF),
              foregroundColor: Colors.white,
            ),
            onPressed: isLoading
                ? null
                : () async {
                    final rawUrl = urlCtrl.text.trim();
                    if (rawUrl.isEmpty) {
                      setDlgState(() => errorMsg = 'Вставьте ссылку на плейлист VK.');
                      return;
                    }
                    setDlgState(() {
                      isLoading = true;
                      errorMsg = null;
                    });
                    try {
                      final resolved = await ref.read(musicServiceProvider).resolveVKUrl(rawUrl, limit: 25);
                      if (resolved.tracks.isEmpty) {
                        setDlgState(() {
                          isLoading = false;
                          errorMsg = 'По ссылке не найдено доступных треков (возможно, плейлист закрытый).';
                        });
                        return;
                      }
                      final finalName = nameCtrl.text.trim().isNotEmpty
                          ? nameCtrl.text.trim()
                          : (resolved.title.isNotEmpty ? resolved.title : 'VK Плейлист');
                      final created = await ref.read(playlistsProvider.notifier).createPlaylist(
                            name: finalName,
                            description: 'Импортировано из VK Музыки',
                            coverColor: '#2979FF',
                          );
                      if (created == null) {
                        setDlgState(() {
                          isLoading = false;
                          errorMsg = 'Войдите в аккаунт, чтобы сохранять плейлисты.';
                        });
                        return;
                      }
                      var added = 0;
                      for (final t in resolved.tracks) {
                        final ok = await ref.read(playlistsProvider.notifier).addTrack(created.id, t);
                        if (ok) added++;
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Импортировано $added треков в «$finalName»'),
                          ),
                        );
                      }
                    } catch (e) {
                      setDlgState(() {
                        isLoading = false;
                        errorMsg = 'Ошибка импорта VK: $e';
                      });
                    }
                  },
            child: const Text('Импортировать'),
          ),
        ],
      ),
    ),
  );
  } finally {
    urlCtrl.dispose();
    nameCtrl.dispose();
  }
}
