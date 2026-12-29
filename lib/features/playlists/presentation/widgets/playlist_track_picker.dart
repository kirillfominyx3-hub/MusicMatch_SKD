part of '../playlists_screen.dart';

class _PlaylistTrackAddPicker extends ConsumerStatefulWidget {
  final String playlistId;

  const _PlaylistTrackAddPicker({required this.playlistId});

  @override
  ConsumerState<_PlaylistTrackAddPicker> createState() =>
      _PlaylistTrackAddPickerState();
}

class _PlaylistTrackAddPickerState
    extends ConsumerState<_PlaylistTrackAddPicker> {
  final _ctrl = TextEditingController();
  List<Track> _results = [];
  bool _loading = false;
  bool _searched = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool get _looksLikeUrl {
    final s = _ctrl.text.trim();
    return s.startsWith('http://') || s.startsWith('https://');
  }

  Future<void> _search(String q) async {
    final trimmed = q.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _results = [];
        _searched = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _searched = true;
    });
    try {
      final list = await ref.read(musicServiceProvider).resolveOrSearch(trimmed);
      if (mounted) {
        setState(() {
          _results = list;
          _loading = false;
          if (list.isEmpty) {
            _error = _looksLikeUrl
                ? 'Не удалось найти трек по этой ссылке'
                : 'По запросу ничего не найдено';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Ошибка поиска — проверьте ссылку или запрос';
        });
      }
    }
  }

  Future<void> _pasteAndSearch() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _ctrl.text = text;
    _ctrl.selection = TextSelection.fromPosition(TextPosition(offset: text.length));
    setState(() {});
    await _search(text);
  }

  Future<void> _addAllVisible(List<Track> tracks, Set<String> existingIds) async {
    final toAdd = tracks.where((t) => !existingIds.contains(t.id)).toList();
    if (toAdd.isEmpty) return;
    for (final tr in toAdd) {
      await ref.read(playlistsProvider.notifier).addTrack(widget.playlistId, tr);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Добавлено треков: ${toAdd.length}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final liked = ref.watch(likedTracksProvider).tracks;
    final playlists = ref.watch(playlistsProvider).playlists;
    final currentPl = playlists.where((p) => p.id == widget.playlistId).firstOrNull;
    final existingIds = (currentPl?.tracks ?? []).map((t) => t.id).toSet();
    final showingResults = _searched && _results.isNotEmpty;
    final shown = showingResults ? _results : (_searched ? <Track>[] : liked);

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF0E0E14),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            10,
            18,
            MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.72,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.playlist_add_rounded, color: Colors.white, size: 19),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Добавить треки',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Поиск или ссылка YouTube / VK / Spotify / SoundCloud',
                            style: TextStyle(color: Colors.white38, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        style: const TextStyle(color: Colors.white, fontSize: 13.5),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: 'Название трека или ссылка...',
                          hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                          prefixIcon: Icon(
                            _looksLikeUrl ? Icons.link_rounded : Icons.search_rounded,
                            color: Colors.white54,
                            size: 19,
                          ),
                          suffixIcon: _ctrl.text.isEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.content_paste_rounded,
                                      color: Colors.white54, size: 18),
                                  tooltip: 'Вставить из буфера',
                                  onPressed: _pasteAndSearch,
                                )
                              : IconButton(
                                  icon: const Icon(Icons.close_rounded,
                                      color: Colors.white54, size: 18),
                                  tooltip: 'Очистить',
                                  onPressed: () {
                                    _ctrl.clear();
                                    setState(() {
                                      _results = [];
                                      _searched = false;
                                      _error = null;
                                    });
                                  },
                                ),
                          filled: true,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(vertical: 12),
                          fillColor: const Color(0xFF171721),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
                          ),
                        ),
                        textInputAction: TextInputAction.search,
                        onSubmitted: _search,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: _loading ? null : () => _search(_ctrl.text),
                        child: Text(
                          _looksLikeUrl ? 'Найти' : 'Поиск',
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      showingResults
                          ? 'Найдено: ${_results.length}'
                          : (_searched ? 'Результаты' : 'Из любимых треков'),
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    if (showingResults && _results.length > 1)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () => _addAllVisible(_results, existingIds),
                        icon: const Icon(Icons.done_all_rounded, size: 15),
                        label: const Text('Добавить всё', style: TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.2,
                          ),
                        )
                      : shown.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _error != null ? Icons.search_off_rounded : Icons.library_music_outlined,
                                    color: Colors.white24,
                                    size: 38,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    _error ?? 'Введите название или вставьте ссылку на трек',
                                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              itemCount: shown.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 4),
                              itemBuilder: (_, i) {
                                final track = shown[i];
                                final added = existingIds.contains(track.id);
                                return Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF15151E),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.05),
                                    ),
                                  ),
                                  child: ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                                    leading: _trackArt(track),
                                    title: Text(
                                      track.title,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      track.artist,
                                      style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: added
                                        ? Container(
                                            width: 32,
                                            height: 32,
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF34D399).withValues(alpha: 0.16),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: const Icon(
                                              Icons.check_rounded,
                                              color: Color(0xFF34D399),
                                              size: 18,
                                            ),
                                          )
                                        : InkWell(
                                            borderRadius: BorderRadius.circular(10),
                                            onTap: () => ref
                                                .read(playlistsProvider.notifier)
                                                .addTrack(widget.playlistId, track),
                                            child: Container(
                                              width: 32,
                                              height: 32,
                                              decoration: BoxDecoration(
                                                color: Colors.white,
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                              child: const Icon(
                                                Icons.add_rounded,
                                                color: Colors.black,
                                                size: 19,
                                              ),
                                            ),
                                          ),
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
