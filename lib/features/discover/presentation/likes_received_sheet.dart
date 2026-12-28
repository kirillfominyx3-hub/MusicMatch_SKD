import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/domain/user.dart';
import '../../../core/services/api_config.dart';
import '../../../core/services/auth_service.dart';
import '../../chat/presentation/chat_rich_widgets.dart';

class InboundLikeEntry {
  final MatchProfile profile;
  final String swipeAction; // like | superlike
  final bool isMatched;
  final bool isOnline;

  const InboundLikeEntry({
    required this.profile,
    required this.swipeAction,
    required this.isMatched,
    required this.isOnline,
  });

  factory InboundLikeEntry.fromJson(Map<String, dynamic> json) {
    return InboundLikeEntry(
      profile: MatchProfile.fromJson(json),
      swipeAction: json['swipe_action']?.toString() ?? 'like',
      isMatched: json['is_matched'] == true,
      isOnline: json['is_online'] == true,
    );
  }
}

Future<void> showLikesReceivedSheet(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onUpdated,
}) async {
  await showModalBottomSheet(
    context: context,
    backgroundColor: const Color(0xFF141224),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _LikesReceivedSheetBody(onUpdated: onUpdated),
  );
}

class _LikesReceivedSheetBody extends ConsumerStatefulWidget {
  final VoidCallback? onUpdated;

  const _LikesReceivedSheetBody({this.onUpdated});

  @override
  ConsumerState<_LikesReceivedSheetBody> createState() =>
      _LikesReceivedSheetBodyState();
}

class _LikesReceivedSheetBodyState
    extends ConsumerState<_LikesReceivedSheetBody> {
  List<InboundLikeEntry> _pendingLikes = [];
  List<InboundLikeEntry> _mutualMatches = [];
  final Set<String> _inFlightUserIds = {};
  DateTime? _lastActionAt;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String get _token {
    final user =
        ref.read(authUserProvider) ?? ref.read(authServiceProvider).getSaved();
    return user?.token ?? '';
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final baseUrl = ref.read(apiBaseUrlProvider);
      final resp = await Dio(
        BaseOptions(connectTimeout: const Duration(seconds: 8)),
      ).get(
        '$baseUrl/matching/likes-received',
        options: Options(headers: {'Authorization': 'Bearer $_token'}),
      );
      if (resp.statusCode == 200 && resp.data is Map) {
        final map = Map<String, dynamic>.from(resp.data as Map);
        final rawLikes = (map['likes'] as List?) ?? [];
        final rawMatches = (map['matches'] as List?) ?? [];
        if (mounted) {
          setState(() {
            _pendingLikes = rawLikes
                .whereType<Map>()
                .map((m) => InboundLikeEntry.fromJson(Map<String, dynamic>.from(m)))
                .toList();
            _mutualMatches = rawMatches
                .whereType<Map>()
                .map((m) => InboundLikeEntry.fromJson(Map<String, dynamic>.from(m)))
                .toList();
            _loading = false;
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _error = 'Не удалось загрузить симпатии';
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Ошибка сети при загрузке симпатий';
          _loading = false;
        });
      }
    }
  }

  Future<void> _respond(InboundLikeEntry entry, String action) async {
    final uid = entry.profile.user.id;
    final now = DateTime.now();
    if (_inFlightUserIds.contains(uid)) return;
    if (_lastActionAt != null &&
        now.difference(_lastActionAt!) < const Duration(milliseconds: 500)) {
      return;
    }
    _lastActionAt = now;
    setState(() => _inFlightUserIds.add(uid));

    try {
      final baseUrl = ref.read(apiBaseUrlProvider);
      final resp = await Dio(
        BaseOptions(connectTimeout: const Duration(seconds: 6)),
      ).post(
        '$baseUrl/matching/swipe',
        data: {'target_id': uid, 'action': action},
        options: Options(headers: {'Authorization': 'Bearer $_token'}),
      );
      if (resp.statusCode == 200 && mounted) {
        setState(() {
          _pendingLikes.removeWhere((e) => e.profile.user.id == uid);
          if (action == 'like') {
            _mutualMatches.removeWhere((e) => e.profile.user.id == uid);
            _mutualMatches.insert(
              0,
              InboundLikeEntry(
                profile: entry.profile,
                swipeAction: entry.swipeAction,
                isMatched: true,
                isOnline: entry.isOnline,
              ),
            );
          }
        });
        widget.onUpdated?.call();
        if (action == 'like') {
          final router = GoRouter.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF7C4DFF),
              content: Text('🔥 Взаимный лайк с ${entry.profile.user.effectiveName}!'),
              action: SnackBarAction(
                label: 'Написать',
                textColor: const Color(0xFF00E5FF),
                onPressed: () {
                  Navigator.of(context).pop();
                  router.push(
                    '/chat/${entry.profile.user.id}?name=${Uri.encodeComponent(entry.profile.user.effectiveName)}',
                  );
                },
              ),
            ),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text('Не удалось отправить ответ'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _inFlightUserIds.remove(uid));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      expand: false,
      builder: (_, scrollCtrl) => DefaultTabController(
        length: 2,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
              child: Row(
                children: [
                  const Icon(Icons.favorite, color: Color(0xFFFF4081), size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Симпатии и пары',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh, color: Colors.white60, size: 20),
                    onPressed: _load,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white60, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            TabBar(
              indicatorColor: const Color(0xFFFF4081),
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white54,
              tabs: [
                Tab(text: 'Лайкнули вас (${_pendingLikes.length})'),
                Tab(text: 'Взаимные пары (${_mutualMatches.length})'),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: Color(0xFFFF4081)),
                    )
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, style: const TextStyle(color: Colors.white60)),
                              const SizedBox(height: 10),
                              ElevatedButton(
                                onPressed: _load,
                                child: const Text('Повторить'),
                              ),
                            ],
                          ),
                        )
                      : TabBarView(
                          children: [
                            _buildLikesList(_pendingLikes, scrollCtrl, isPending: true),
                            _buildLikesList(_mutualMatches, scrollCtrl, isPending: false),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLikesList(
    List<InboundLikeEntry> items,
    ScrollController scrollCtrl, {
    required bool isPending,
  }) {
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isPending ? Icons.favorite_border : Icons.people_outline,
                color: Colors.white24,
                size: 48,
              ),
              const SizedBox(height: 12),
              Text(
                isPending ? 'Пока нет новых лайков' : 'Пока нет взаимных пар',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isPending
                    ? 'Когда кто-то поставит вам лайк в Знакомствах, анкета появится здесь!'
                    : 'Ставьте взаимные лайки, чтобы начать переписку.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white38, fontSize: 12.5),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      controller: scrollCtrl,
      padding: const EdgeInsets.all(14),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final entry = items[idx];
        final user = entry.profile.user;
        final isSuper = entry.swipeAction == 'superlike';

        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSuper
                  ? const Color(0xFFFFD700).withValues(alpha: 0.45)
                  : Colors.white.withValues(alpha: 0.12),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => showPeerProfileSheet(
                      context,
                      ref,
                      userId: user.id,
                      fallbackName: user.effectiveName,
                    ),
                    child: CircleAvatar(
                      radius: 26,
                      backgroundColor: const Color(0xFF7C4DFF),
                      backgroundImage: (user.avatarUrl != null &&
                              user.avatarUrl!.isNotEmpty)
                          ? CachedNetworkImageProvider(user.avatarUrl!)
                          : null,
                      child: (user.avatarUrl == null || user.avatarUrl!.isEmpty)
                          ? Text(
                              user.effectiveName.isNotEmpty
                                  ? user.effectiveName[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '${user.effectiveName}${user.age > 0 ? ', ${user.age}' : ''}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isSuper) ...[
                              const SizedBox(width: 6),
                              const Icon(Icons.star, color: Color(0xFFFFD700), size: 16),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Совпадение ${entry.profile.scorePercent}${user.city != null && user.city!.isNotEmpty ? ' • ${user.city}' : ''}',
                          style: const TextStyle(
                            color: Color(0xFF00E5FF),
                            fontSize: 12,
                          ),
                        ),
                        if (entry.profile.commonGenres.isNotEmpty)
                          Text(
                            'Общее: ${entry.profile.commonGenres.take(3).join(", ")}',
                            style: const TextStyle(color: Colors.white54, fontSize: 11),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (user.bio != null && user.bio!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  user.bio!,
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 10),
              if (isPending)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white70,
                          side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: _inFlightUserIds.contains(user.id)
                            ? null
                            : () => _respond(entry, 'pass'),
                        icon: const Icon(Icons.close, size: 16),
                        label: const Text('Пропустить'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFF4081),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: _inFlightUserIds.contains(user.id)
                            ? null
                            : () => _respond(entry, 'like'),
                        icon: const Icon(Icons.favorite, size: 16),
                        label: const Text('Взаимно'),
                      ),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white70,
                          side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () => showPeerProfileSheet(
                          context,
                          ref,
                          userId: user.id,
                          fallbackName: user.effectiveName,
                        ),
                        icon: const Icon(Icons.person_outline, size: 16),
                        label: const Text('Анкета'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF7C4DFF),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () {
                          Navigator.pop(context);
                          context.push(
                            '/chat/${user.id}?name=${Uri.encodeComponent(user.effectiveName)}',
                          );
                        },
                        icon: const Icon(Icons.chat_bubble_outline, size: 16),
                        label: const Text('Написать'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
