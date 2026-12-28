part of '../playlists_screen.dart';

const _playlistColorPalette = [
  '#5E5CE6',
  '#30B0C7',
  '#FF4D6D',
  '#34D399',
  '#F59E0B',
  '#A78BFA',
  '#60A5FA',
  '#52525B',
];

const _playlistQuickTemplates = <(String label, String desc, String hex)>[
  ('Ночная поездка', 'Атмосферные треки для дороги ночью', '#5E5CE6'),
  ('Тренировка', 'Максимум энергии и ритма для зала', '#FF4D6D'),
  ('Фокус', 'Спокойный фон для работы и учёбы', '#30B0C7'),
  ('Релакс', 'Тёплая музыка для отдыха вечером', '#34D399'),
  ('В дорогу', 'Любимые треки в любое путешествие', '#F59E0B'),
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
                      icon: const Icon(Icons.add, size: 18, color: Colors.white),
                      label: const Text(
                        'Новый',
                        style: TextStyle(color: Colors.white),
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
                              ? const Icon(Icons.check_circle, color: Color(0xFF34D399))
                              : const Icon(Icons.add_circle_outline, color: Colors.white70),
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
  String? nameError;
  bool saving = false;

  Color parseHex(String hex) {
    try {
      final cleaned = hex.replaceFirst('#', '');
      return Color(int.parse('FF$cleaned', radix: 16));
    } catch (_) {
      return const Color(0xFF5E5CE6);
    }
  }

  return showDialog<Playlist?>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final accent = parseHex(selectedColor);
        final previewTitle = nameCtrl.text.trim().isEmpty
            ? 'Без названия'
            : nameCtrl.text.trim();
        final previewDesc = descCtrl.text.trim();

        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF111116),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.09),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: 32,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Заголовок + кнопка закрытия
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                existing == null
                                    ? 'Новый плейлист'
                                    : 'Редактировать плейлист',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                existing == null
                                    ? 'Соберите свою коллекцию треков'
                                    : 'Обновите название, описание и оформление',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.50),
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Закрыть',
                          onPressed: saving ? null : () => Navigator.pop(ctx, null),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white54,
                            size: 20,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Живое превью карточки плейлиста
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF17171D),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.07),
                        ),
                      ),
                      child: Row(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            width: 60,
                            height: 60,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  accent,
                                  Color.lerp(accent, const Color(0xFF0A0A0D), 0.45)!,
                                ],
                              ),
                            ),
                            child: const Icon(
                              Icons.queue_music_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  existing == null
                                      ? 'ПРЕВЬЮ ОБЛОЖКИ'
                                      : '${existing.trackCount} ТРЕКОВ',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.42),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  previewTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: nameCtrl.text.trim().isEmpty
                                        ? Colors.white54
                                        : Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  previewDesc.isEmpty
                                      ? 'Добавьте описание по желанию'
                                      : previewDesc,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.48),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Название
                    Text(
                      'Название',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      maxLength: 48,
                      enabled: !saving,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      onChanged: (_) => setDialogState(() {
                        if (nameError != null && nameCtrl.text.trim().isNotEmpty) {
                          nameError = null;
                        }
                      }),
                      decoration: InputDecoration(
                        hintText: 'Например: Ночная дорога',
                        hintStyle: const TextStyle(color: Colors.white30),
                        errorText: nameError,
                        counterStyle: TextStyle(
                          color: Colors.white.withValues(alpha: 0.35),
                          fontSize: 10.5,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF0B0B0F),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 12,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: Colors.white.withValues(alpha: 0.10),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: Colors.white.withValues(alpha: 0.42),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Описание
                    Text(
                      'Описание (необязательно)',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      maxLength: 140,
                      enabled: !saving,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      onChanged: (_) => setDialogState(() {}),
                      decoration: InputDecoration(
                        hintText: 'О чём этот плейлист или под какое настроение...',
                        hintStyle: const TextStyle(color: Colors.white30),
                        counterStyle: TextStyle(
                          color: Colors.white.withValues(alpha: 0.35),
                          fontSize: 10.5,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF0B0B0F),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 11,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: Colors.white.withValues(alpha: 0.10),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: Colors.white.withValues(alpha: 0.42),
                          ),
                        ),
                      ),
                    ),

                    if (existing == null) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Быстрые идеи',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.70),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          for (final tpl in _playlistQuickTemplates)
                            InkWell(
                              borderRadius: BorderRadius.circular(9),
                              onTap: saving
                                  ? null
                                  : () => setDialogState(() {
                                        nameCtrl.text = tpl.$1;
                                        descCtrl.text = tpl.$2;
                                        selectedColor = tpl.$3;
                                        nameError = null;
                                      }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF18181F),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.08),
                                  ),
                                ),
                                child: Text(
                                  tpl.$1,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.80),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 16),
                    Text(
                      'Цвет обложки',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: _playlistColorPalette.map((hex) {
                        final color = parseHex(hex);
                        final isSelected =
                            selectedColor.toUpperCase() == hex.toUpperCase();
                        return GestureDetector(
                          onTap: saving
                              ? null
                              : () => setDialogState(() => selectedColor = hex),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSelected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.14),
                                width: isSelected ? 2.5 : 1,
                              ),
                            ),
                            child: isSelected
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),

                    // Кнопки действий
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: OutlinedButton(
                              onPressed: saving
                                  ? null
                                  : () => Navigator.pop(ctx, null),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white70,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.14),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text(
                                'Отмена',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 44,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: const Color(0xFF0A0A0D),
                                disabledBackgroundColor: Colors.white24,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: saving
                                  ? null
                                  : () async {
                                      final name = nameCtrl.text.trim();
                                      if (name.isEmpty) {
                                        setDialogState(() {
                                          nameError =
                                              'Введите название плейлиста';
                                        });
                                        return;
                                      }
                                      setDialogState(() => saving = true);
                                      if (existing == null) {
                                        final created = await ref
                                            .read(playlistsProvider.notifier)
                                            .createPlaylist(
                                              name: name,
                                              description: descCtrl.text.trim(),
                                              coverColor: selectedColor,
                                            );
                                        if (ctx.mounted) {
                                          Navigator.pop(ctx, created);
                                        }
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
                                                    description:
                                                        descCtrl.text.trim(),
                                                    coverColor: selectedColor,
                                                  )
                                                : null,
                                          );
                                        }
                                      }
                                    },
                              child: saving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFF0A0A0D),
                                      ),
                                    )
                                  : Text(
                                      existing == null
                                          ? 'Создать плейлист'
                                          : 'Сохранить',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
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
