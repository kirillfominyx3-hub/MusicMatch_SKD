import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/auth_service.dart';
import '../../../core/services/leaderboard_service.dart';

/// Экран рейтинга пользователей по времени прослушивания музыки.
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  String _period = 'all'; // 'all' | 'week'
  bool _loading = true;
  String? _error;
  LeaderboardData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      final token = ref.read(authUserProvider)?.token;
      final res = await ref
          .read(leaderboardServiceProvider)
          .fetchLeaderboard(period: _period, token: token);
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Не удалось загрузить рейтинг слушателей';
        _loading = false;
      });
    }
  }

  void _setPeriod(String next) {
    if (_period == next) return;
    setState(() => _period = next);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final entries = data?.entries ?? const <LeaderboardEntry>[];
    final top3 = entries.take(3).toList();
    final rest = entries.length > 3 ? entries.sublist(3) : const <LeaderboardEntry>[];

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: Colors.white,
          backgroundColor: const Color(0xFF1A1A1A),
          onRefresh: _load,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.12),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.leaderboard_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Рейтинг слушателей',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                      ),
                                    ),
                                    Text(
                                      'Топ пользователей по часам прослушивания',
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.55),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: _load,
                                tooltip: 'Обновить рейтинг',
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  color: Colors.white70,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          // Переключатель периода
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF141414),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _PeriodTab(
                                    label: 'За всё время',
                                    selected: _period == 'all',
                                    onTap: () => _setPeriod('all'),
                                  ),
                                ),
                                Expanded(
                                  child: _PeriodTab(
                                    label: 'За 7 дней',
                                    selected: _period == 'week',
                                    onTap: () => _setPeriod('week'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (_loading)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      ),
                    )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.cloud_off_rounded,
                              color: Colors.white38, size: 42),
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 14),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Повторить'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else ...[
                // Карточка текущей позиции пользователя
                if (data?.me != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                      child: _MyRankCard(
                        me: data!.me!,
                        nextRankGapSeconds: data.nextRankGapSeconds,
                        totalListeners: data.totalListeners,
                      ),
                    ),
                  ),

                // Подиум Топ-3
                if (top3.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: _TopThreePodium(entries: top3),
                    ),
                  ),

                // Остальные участники
                if (rest.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 110),
                    sliver: SliverList.separated(
                      itemCount: rest.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, idx) =>
                          _LeaderboardRow(entry: rest[idx]),
                    ),
                  )
                else
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
                      child: Text(
                        'Слушайте музыку в MusicMatch — время учитывается автоматически каждые 30 секунд.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.42),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
  }
}

class _PeriodTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PeriodTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected
                ? Colors.white.withValues(alpha: 0.18)
                : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white54,
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _MyRankCard extends StatelessWidget {
  final LeaderboardEntry me;
  final int nextRankGapSeconds;
  final int totalListeners;

  const _MyRankCard({
    required this.me,
    required this.nextRankGapSeconds,
    required this.totalListeners,
  });

  @override
  Widget build(BuildContext context) {
    final timeStr = LeaderboardEntry.formatListeningTime(me.listeningSeconds);
    final gapStr = nextRankGapSeconds > 0
        ? 'До #${me.rank - 1} осталось ${LeaderboardEntry.formatListeningTime(nextRankGapSeconds)}'
        : (me.rank == 1
            ? 'Вы лидируете в рейтинге!'
            : 'Всего участников: $totalListeners');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141414),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Text(
              '#${me.rank}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ваша позиция · ${me.visibleName}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  gapStr,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.56),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              timeStr,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopThreePodium extends StatelessWidget {
  final List<LeaderboardEntry> entries;

  const _TopThreePodium({required this.entries});

  @override
  Widget build(BuildContext context) {
    final first = entries.isNotEmpty ? entries[0] : null;
    final second = entries.length > 1 ? entries[1] : null;
    final third = entries.length > 2 ? entries[2] : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: second != null
              ? _PodiumCard(
                  entry: second,
                  accent: const Color(0xFFB8C4D4),
                  elevationPad: 16,
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: first != null
              ? _PodiumCard(
                  entry: first,
                  accent: const Color(0xFFFFC857),
                  elevationPad: 0,
                  isWinner: true,
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: third != null
              ? _PodiumCard(
                  entry: third,
                  accent: const Color(0xFFCD8B62),
                  elevationPad: 24,
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _PodiumCard extends StatelessWidget {
  final LeaderboardEntry entry;
  final Color accent;
  final double elevationPad;
  final bool isWinner;

  const _PodiumCard({
    required this.entry,
    required this.accent,
    required this.elevationPad,
    this.isWinner = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: elevationPad),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        decoration: BoxDecoration(
          color: isWinner ? const Color(0xFF181818) : const Color(0xFF141414),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: entry.isMe
                ? Colors.white.withValues(alpha: 0.35)
                : accent.withValues(alpha: isWinner ? 0.38 : 0.18),
            width: isWinner ? 1.2 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isWinner ? Icons.workspace_premium_rounded : Icons.military_tech_rounded,
              color: accent,
              size: isWinner ? 24 : 20,
            ),
            const SizedBox(height: 6),
            _UserAvatar(
              name: entry.visibleName,
              avatarUrl: entry.avatarUrl,
              radius: isWinner ? 26 : 22,
              ringColor: accent,
            ),
            const SizedBox(height: 8),
            Text(
              entry.visibleName,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
            if (entry.topGenre.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                entry.topGenre,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: 10.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                LeaderboardEntry.formatListeningTime(entry.listeningSeconds),
                style: TextStyle(
                  color: accent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LeaderboardRow extends StatelessWidget {
  final LeaderboardEntry entry;

  const _LeaderboardRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: entry.isMe
            ? const Color(0xFF1A1A1A)
            : const Color(0xFF121212),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: entry.isMe
              ? Colors.white.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text(
              '#${entry.rank}',
              style: TextStyle(
                color: entry.isMe ? Colors.white : Colors.white54,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          _UserAvatar(
            name: entry.visibleName,
            avatarUrl: entry.avatarUrl,
            radius: 19,
            ringColor: Colors.white24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.isMe ? '${entry.visibleName} (вы)' : entry.visibleName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (entry.topGenre.isNotEmpty)
                  Text(
                    entry.topGenre,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.45),
                      fontSize: 11.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          Text(
            LeaderboardEntry.formatListeningTime(entry.listeningSeconds),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _UserAvatar extends StatelessWidget {
  final String name;
  final String avatarUrl;
  final double radius;
  final Color ringColor;

  const _UserAvatar({
    required this.name,
    required this.avatarUrl,
    required this.radius,
    required this.ringColor,
  });

  Uint8List? _tryDecodeDataUri(String raw) {
    if (!raw.startsWith('data:image')) return null;
    final comma = raw.indexOf(',');
    if (comma == -1) return null;
    try {
      return base64Decode(raw.substring(comma + 1));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final letter = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'M';
    final dataBytes = _tryDecodeDataUri(avatarUrl);

    Widget child;
    if (dataBytes != null) {
      child = Image.memory(
        dataBytes,
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
      );
    } else if (avatarUrl.startsWith('http')) {
      child = CachedNetworkImage(
        imageUrl: avatarUrl,
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
        errorWidget: (_, __, ___) => _fallback(letter),
      );
    } else {
      child = _fallback(letter);
    }

    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ringColor.withValues(alpha: 0.7), width: 1.5),
      ),
      child: ClipOval(
        child: SizedBox(
          width: radius * 2,
          height: radius * 2,
          child: child,
        ),
      ),
    );
  }

  Widget _fallback(String letter) {
    return Container(
      color: const Color(0xFF1F2335),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          color: Colors.white,
          fontSize: radius * 0.78,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
