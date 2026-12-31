import '../../../core/presentation/app_colors.dart';
// ============================================================
// ЭКРАН ЧАТА — РАБОЧИЙ E2E ЧАТ НА GO WEBSOCKET
// ============================================================

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../../core/domain/track.dart';
import '../../../core/domain/user.dart';
import '../../../core/presentation/app_toast.dart';
import '../../../core/presentation/music_animations.dart';
import '../../../core/presentation/user_provider.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/e2e_service.dart';
import '../../../core/utils/web_actions.dart';
import '../../player/presentation/player_provider.dart';
import '../../player/presentation/track_actions_sheet.dart';
import '../../playlists/presentation/playlists_provider.dart';
import '../domain/chat_rich_payload.dart';
import 'chat_provider.dart';
import 'chat_rich_widgets.dart';

part 'widgets/message_bubble.dart';
part 'widgets/chat_input_bar.dart';

class ChatScreen extends ConsumerStatefulWidget {
  final String userId;
  final String userName;

  const ChatScreen({
    super.key,
    required this.userId,
    required this.userName,
  });

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  int _lastMsgCount = 0;
  bool _wasPeerTyping = false;
  ChatMessage? _replyToMessage;
  bool _isUploadingAttachment = false;
  Timer? _typingTimer;
  bool _isTypingSent = false;
  StreamSubscription<ChatRichPayload>? _botEventSub;
  late final ChatNotifier _chatNotifier;

  @override
  void initState() {
    super.initState();
    _chatNotifier = ref.read(chatProvider.notifier);
    _messageController.addListener(_handleTypingChanged);
    if (widget.userId == 'bot') {
      _botEventSub = _chatNotifier.botEvents.listen(_handleBotEvent);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final myUserId = ref.read(myUserIdProvider);
      if (myUserId.isNotEmpty) {
        _chatNotifier.syncMessages(myUserId);
      }
      _chatNotifier.setActiveChatPeer(widget.userId);
    });
  }

  void _handleBotEvent(ChatRichPayload payload) {
    if (!mounted) return;
    if (payload.kind == 'playlist' && payload.playlist != null) {
      ref.read(playlistsProvider.notifier).refresh();
      final name = payload.playlist!['name']?.toString() ?? 'Плейлист';
      AppToast.success(context, 'Плейлист «$name» сохранён в Плейлисты');
      return;
    }
    if (payload.kind == 'action' && payload.action != null) {
      final action = payload.action!;
      final type = action['type']?.toString() ?? '';
      if (type == 'play_track' && action['track'] is Map) {
        final track = Track.fromBackendJson(Map<String, dynamic>.from(action['track'] as Map));
        ref.read(playerProvider.notifier).play(track, queue: [track]);
        AppToast.info(context, 'Включаю: ${track.title}');
      } else if (type == 'player_control') {
        final cmd = action['command']?.toString() ?? '';
        final notifier = ref.read(playerProvider.notifier);
        final player = ref.read(playerProvider);
        if (cmd == 'pause' && player.isPlaying) {
          notifier.togglePlayPause();
        } else if (cmd == 'resume' && !player.isPlaying && player.hasTrack) {
          notifier.togglePlayPause();
        } else if (cmd == 'next') {
          notifier.skipNext();
        } else if (cmd == 'prev') {
          notifier.skipPrevious();
        } else if (cmd == 'shuffle' && player.queue.isNotEmpty) {
          notifier.playShuffled(player.queue);
        }
      } else if (type == 'telegram_sent' || type == 'discord_queued') {
        final label = action['label']?.toString() ?? '';
        if (label.isNotEmpty) {
          AppToast.success(context, label);
        }
      }
    }
  }

  void _handleTypingChanged() {
    if (widget.userId == 'bot') return;
    final allowTyping = Hive.isBoxOpen('user_prefs')
        ? (Hive.box('user_prefs').get('pref_send_typing', defaultValue: true) as bool)
        : true;
    if (!allowTyping) return;
    final hasText = _messageController.text.trim().isNotEmpty;
    if (hasText && !_isTypingSent) {
      _isTypingSent = true;
      ref.read(chatProvider.notifier).sendTyping(widget.userId, true);
    }
    _typingTimer?.cancel();
    if (hasText) {
      _typingTimer = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        if (_isTypingSent) {
          _isTypingSent = false;
          ref.read(chatProvider.notifier).sendTyping(widget.userId, false);
        }
      });
    } else if (_isTypingSent) {
      _isTypingSent = false;
      ref.read(chatProvider.notifier).sendTyping(widget.userId, false);
    }
  }

  @override
  void dispose() {
    Future.microtask(() => _chatNotifier.setActiveChatPeer(null));
    _botEventSub?.cancel();
    _typingTimer?.cancel();
    if (_isTypingSent && widget.userId != 'bot') {
      _chatNotifier.sendTyping(widget.userId, false);
    }
    _messageController.removeListener(_handleTypingChanged);
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  ChatReplyRef? _buildReplyRef() {
    final reply = _replyToMessage;
    if (reply == null) return null;
    final senderLabel = reply.senderId == 'me' ? 'Вы' : widget.userName;
    return ChatReplyRef(
      id: reply.id,
      senderName: senderLabel,
      preview: ChatRichPayload.previewLabel(reply.content),
    );
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    final replyRef = _buildReplyRef();
    _messageController.clear();
    if (_replyToMessage != null) {
      setState(() => _replyToMessage = null);
    }
    if (replyRef != null) {
      await ref.read(chatProvider.notifier).sendRichMessage(
            toUserId: widget.userId,
            payload: ChatRichPayload(
              kind: 'text',
              text: text,
              replyTo: replyRef,
            ),
          );
    } else {
      await ref.read(chatProvider.notifier).sendMessage(
            toUserId: widget.userId,
            text: text,
          );
    }
    _scrollToBottom();
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(chatProvider);
    final messages = chatState.messagesByUserId[widget.userId] ?? [];
    final isBot = widget.userId == 'bot';

    // Авто-прокрутка вниз при новых сообщениях
    if (messages.length != _lastMsgCount) {
      _lastMsgCount = messages.length;
      _scrollToBottom();
    }

    final isPeerTyping = chatState.typingUserIds.contains(widget.userId);
    if (isPeerTyping != _wasPeerTyping) {
      _wasPeerTyping = isPeerTyping;
      if (isPeerTyping) {
        _scrollToBottom();
      }
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: isBot
              ? () => _showSafetyNumberModal(context)
              : () => _openPeerProfile(context),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
            child: Builder(
              builder: (context) {
                RegisteredChatUser? peerUser;
                for (final u in chatState.availableUsers) {
                  if (u.id == widget.userId) {
                    peerUser = u;
                    break;
                  }
                }
                final avatarImg = (!isBot && peerUser != null)
                    ? resolveChatAvatarProvider(peerUser.avatarUrl)
                    : null;
                final titleName = (!isBot && peerUser != null)
                    ? peerUser.effectiveName
                    : widget.userName;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor:
                          isBot ? const Color(0xFF03DAC6) : const Color(0xFF7C4DFF),
                      backgroundImage: avatarImg,
                      child: isBot
                          ? Icon(
                              Icons.smart_toy_outlined,
                              color: Colors.black,
                              size: 18,
                            )
                          : (avatarImg == null
                              ? Text(
                                  titleName.isNotEmpty
                                      ? titleName[0].toUpperCase()
                                      : '?',
                                  style: TextStyle(
                                    color: context.textPrimary,
                                    fontSize: 14,
                                  ),
                                )
                              : null),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          titleName,
                          style: TextStyle(fontSize: 14),
                        ),
                    Row(
                      children: [
                        if (isPeerTyping) ...[
                          const Text(
                            'печатает',
                            style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF00E5FF),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const TypingDotsIndicator(),
                        ] else ...[
                          Icon(
                            chatState.isConnected ? Icons.lock : Icons.lock_open,
                            size: 9,
                            color: chatState.isConnected ? const Color(0xFF03DAC6) : Colors.orange,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            chatState.isConnected
                                ? 'E2E зашифровано'
                                : (chatState.isAuthError
                                    ? 'Сессия истекла'
                                    : 'Подключение...'),
                            style: TextStyle(
                              fontSize: 10,
                              color: chatState.isConnected
                                  ? const Color(0xFF03DAC6)
                                  : (chatState.isAuthError ? Colors.orange : context.textMuted),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ],
            );
              },
            ),
          ),
        ),
        actions: [
          if (!isBot)
            IconButton(
              icon: Icon(Icons.person_outline, size: 20),
              tooltip: 'Профиль собеседника',
              onPressed: () => _openPeerProfile(context),
            ),
          IconButton(
            icon: Icon(Icons.verified_user_outlined, size: 20),
            tooltip: 'Код безопасности (Safety Number)',
            onPressed: () => _showSafetyNumberModal(context),
          ),
          IconButton(
            icon: Icon(Icons.music_note_outlined, size: 20),
            tooltip: 'Поделиться треком',
            onPressed: () => _shareTrack(context),
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, size: 20),
            tooltip: 'Ещё',
            color: context.surfaceAlt,
            onSelected: (value) {
              if (value == 'clear') {
                _confirmClearHistory(context, isBot: isBot);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'clear',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                    SizedBox(width: 10),
                    Text(
                      'Очистить историю',
                      style: TextStyle(color: Colors.redAccent, fontSize: 13.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            children: [
              // Информационный баннер E2E / истёкшей сессии
              if (chatState.isAuthError)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
                  color: Colors.orange.withValues(alpha: 0.14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.lock_reset, size: 14, color: Colors.orange),
                      const SizedBox(width: 8),
                      const Flexible(
                        child: Text(
                          'Сессия устарела после обновления сервера. Войдите в аккаунт заново.',
                          style: TextStyle(color: Colors.orange, fontSize: 11.5),
                        ),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.orange.withValues(alpha: 0.2),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          minimumSize: Size.zero,
                        ),
                        onPressed: () {
                          ref.read(authServiceProvider).logout();
                          ref.read(authUserProvider.notifier).state = null;
                          context.go('/login');
                        },
                        child: Text(
                          'Войти',
                          style: TextStyle(color: context.textPrimary, fontSize: 11.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                )
              else if (chatState.isConnected)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                  color: context.surfaceColor,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 11,
                        color: context.textMuted,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          isBot
                              ? 'Тестовый чат с ботом через Go WebSocket relay'
                              : 'Сообщения передаются в реальном времени (E2E)',
                          style: TextStyle(
                            color: context.textMuted,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Список сообщений
              Expanded(
                child: messages.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isBot ? Icons.smart_toy_outlined : Icons.chat_bubble_outline,
                              size: 40,
                              color: context.borderStrong,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              isBot
                                  ? 'Напиши «Привет», чтобы проверить чат!'
                                  : 'Начни разговор с ${widget.userName}!',
                              style: TextStyle(color: context.textMuted, fontSize: 13),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemCount: messages.length + (isPeerTyping ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (isPeerTyping && index == messages.length) {
                            return AnimatedMessageEntrance(
                              key: ValueKey('typing_${widget.userId}'),
                              isMe: false,
                              child: BotTypingBubble(
                                isBot: isBot,
                                peerName: widget.userName,
                              ),
                            );
                          }
                          final msg = messages[index];
                          return AnimatedMessageEntrance(
                            key: ValueKey('anim_${msg.id}'),
                            isMe: msg.senderId == 'me',
                            child: _MessageBubble(
                              message: msg,
                              peerName: widget.userName,
                              onReply: () => setState(() => _replyToMessage = msg),
                            ),
                          );
                        },
                      ),
              ),

              if (_isUploadingAttachment)
                const LinearProgressIndicator(
                  color: Color(0xFF00E5FF),
                  backgroundColor: Colors.transparent,
                  minHeight: 2,
                ),

              if (_replyToMessage != null)
                Container(
                  color: context.surfaceColor,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      Container(
                        width: 3,
                        height: 32,
                        decoration: BoxDecoration(
                          color: const Color(0xFF00E5FF),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _replyToMessage!.senderId == 'me'
                                  ? 'Ответ себе'
                                  : 'Ответ ${widget.userName}',
                              style: TextStyle(
                                color: Color(0xFF00E5FF),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              ChatRichPayload.previewLabel(_replyToMessage!.content),
                              style: TextStyle(color: context.textSecondary, fontSize: 12),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close, size: 18, color: context.textMuted),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        onPressed: () => setState(() => _replyToMessage = null),
                      ),
                    ],
                  ),
                ),

              // Поле ввода
              _ChatInputBar(
                controller: _messageController,
                isConnected: chatState.isConnected,
                isAuthError: chatState.isAuthError,
                isUploading: _isUploadingAttachment,
                onAttach: () => _openAttachmentMenu(context),
                onSend: _sendMessage,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmClearHistory(BuildContext context, {required bool isBot}) async {
    bool deleteForEveryone = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: context.surfaceColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Очистить историю переписки?',
            style: TextStyle(color: context.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Все сообщения в этом чате будут удалены.',
                style: TextStyle(color: context.textSecondary, fontSize: 13.5),
              ),
              if (!isBot) ...[
                const SizedBox(height: 12),
                InkWell(
                  onTap: () => setDialogState(() => deleteForEveryone = !deleteForEveryone),
                  borderRadius: BorderRadius.circular(8),
                  child: Row(
                    children: [
                      Checkbox(
                        value: deleteForEveryone,
                        activeColor: const Color(0xFFFF4D9D),
                        onChanged: (val) => setDialogState(() => deleteForEveryone = val ?? false),
                      ),
                      Expanded(
                        child: Text(
                          'Также удалить для ${widget.userName}',
                          style: TextStyle(color: context.textPrimary, fontSize: 13.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text('Отмена', style: TextStyle(color: context.textSecondary)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text(
                'Очистить',
                style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await ref
        .read(chatProvider.notifier)
        .clearChatHistory(widget.userId, forEveryone: !isBot && deleteForEveryone);
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? ((!isBot && deleteForEveryone)
                  ? 'История переписки удалена для вас и собеседника'
                  : 'История переписки очищена')
              : 'Не удалось очистить историю',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openPeerProfile(BuildContext context) {
    showPeerProfileSheet(
      context,
      ref,
      userId: widget.userId,
      fallbackName: widget.userName,
      onOpenSafetyNumber: () => _showSafetyNumberModal(context),
    );
  }

  void _openAttachmentMenu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.surfaceColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0x337C4DFF),
                  child: Icon(Icons.photo_outlined, color: Color(0xFF00E5FF)),
                ),
                title: Text('Фотография', style: TextStyle(color: context.textPrimary)),
                subtitle: Text(
                  'JPG, PNG, WEBP, GIF до 10 МБ',
                  style: TextStyle(color: context.textMuted, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickAndSendFile(accept: 'image/*', forceKind: 'image');
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0x3300E5FF),
                  child: Icon(Icons.insert_drive_file_outlined, color: Color(0xFF00E5FF)),
                ),
                title: Text('Документ или аудио', style: TextStyle(color: context.textPrimary)),
                subtitle: Text(
                  'PDF, DOC, DOCX, TXT, ZIP, MP3, M4A до 10 МБ',
                  style: TextStyle(color: context.textMuted, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickAndSendFile(
                    accept: '.pdf,.txt,.doc,.docx,.zip,.mp3,.m4a,.ogg,.wav,image/*',
                    forceKind: 'file',
                  );
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0x33FF4081),
                  child: Icon(Icons.music_note, color: Colors.pinkAccent),
                ),
                title: Text('Поделиться треком', style: TextStyle(color: context.textPrimary)),
                subtitle: Text(
                  'Текущий, любимый или найти в поиске',
                  style: TextStyle(color: context.textMuted, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _shareTrack(context);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0x3303DAC6),
                  child: Icon(Icons.badge_outlined, color: Color(0xFF03DAC6)),
                ),
                title: Text('Отправить свою анкету', style: TextStyle(color: context.textPrimary)),
                subtitle: Text(
                  'Карточка с возрастом, вкусами и целью знакомства',
                  style: TextStyle(color: context.textMuted, fontSize: 12),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _sendMyDatingCard();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndSendFile({
    required String accept,
    required String forceKind,
  }) async {
    final picked = await pickFileBytes(accept: accept);
    if (picked == null || !mounted) return;
    if (picked.bytes.length > 10 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Файл больше 10 МБ — выберите файл меньшего размера'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isUploadingAttachment = true);
    final uploaded = await ref.read(chatProvider.notifier).uploadChatAttachment(
          filename: picked.name,
          bytes: picked.bytes,
        );
    if (!mounted) return;
    setState(() => _isUploadingAttachment = false);

    if (uploaded == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось загрузить файл. Проверьте формат (фото или документ до 10 МБ).'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final isImage = uploaded['is_image'] == true || forceKind == 'image';
    final replyRef = _buildReplyRef();
    if (_replyToMessage != null) setState(() => _replyToMessage = null);

    await ref.read(chatProvider.notifier).sendRichMessage(
          toUserId: widget.userId,
          payload: ChatRichPayload(
            kind: isImage ? 'image' : 'file',
            replyTo: replyRef,
            attachment: uploaded,
          ),
        );
    _scrollToBottom();
  }

  Future<void> _sendMyDatingCard() async {
    final authUser = ref.read(authUserProvider);
    final prof = await ref.read(chatProvider.notifier).fetchMyProfileForShare();
    if (!mounted) return;

    final card = <String, dynamic>{
      'user_id': prof?['user_id']?.toString() ?? authUser?.userId ?? ref.read(myUserIdProvider),
      'username': prof?['username']?.toString() ?? authUser?.username ?? '',
      'display_name': prof?['display_name']?.toString() ?? authUser?.effectiveName ?? '',
      'age': prof?['age'] ?? 0,
      'city': prof?['city']?.toString() ?? '',
      'bio': prof?['bio']?.toString() ?? authUser?.bio ?? '',
      'goal': prof?['goal']?.toString() ?? '',
      'avatar_url': prof?['avatar_url']?.toString() ?? authUser?.avatarUrl ?? '',
      'genres': (prof?['genres'] as List?) ?? const [],
      'artists': (prof?['artists'] as List?) ?? const [],
    };

    final replyRef = _buildReplyRef();
    if (_replyToMessage != null) setState(() => _replyToMessage = null);

    await ref.read(chatProvider.notifier).sendRichMessage(
          toUserId: widget.userId,
          payload: ChatRichPayload(
            kind: 'profile',
            replyTo: replyRef,
            profile: card,
          ),
        );
    _scrollToBottom();
  }

  void _shareTrack(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.surfaceColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => ChatTrackPickerSheet(
        onSelectTrack: (track) async {
          final replyRef = _buildReplyRef();
          if (_replyToMessage != null && mounted) {
            setState(() => _replyToMessage = null);
          }
          await ref.read(chatProvider.notifier).sendRichMessage(
                toUserId: widget.userId,
                payload: ChatRichPayload(
                  kind: 'track',
                  replyTo: replyRef,
                  track: trackToChatCardMap(track),
                ),
              );
          _scrollToBottom();
        },
      ),
    );
  }

  void _showSafetyNumberModal(BuildContext context) async {
    final myUserId = ref.read(myUserIdProvider);
    final e2eService = ref.read(e2eServiceProvider);
    final myPubKey = await e2eService.getOrCreatePublicKey();
    final peerPubKey = await ref.read(chatProvider.notifier).getPeerPublicKey(widget.userId);
    final safetyNumber = await e2eService.computeSafetyNumber(
      myUserId,
      widget.userId,
      myPublicKey: myPubKey,
      peerPublicKey: peerPubKey,
    );

    if (!context.mounted) return;

    final parts = safetyNumber.split(' ');
    final topHalf = parts.length >= 3 ? parts.sublist(0, 3).join('   ') : safetyNumber;
    final bottomHalf = parts.length >= 6 ? parts.sublist(3, 6).join('   ') : '';

    showModalBottomSheet(
      context: context,
      backgroundColor: context.surfaceColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Индикатор свайпа
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // Иконка щита E2E
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF03DAC6).withValues(alpha: 0.15),
                ),
                child: Icon(
                  Icons.verified_user_rounded,
                  color: Color(0xFF03DAC6),
                  size: 28,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Код безопасности (Safety Number)',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: context.textPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Сравните этот код с кодом на устройстве ${widget.userName}, чтобы подтвердить сквозное шифрование сообщений.',
                style: TextStyle(fontSize: 12, color: context.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              // Карточка с кодом (детерминированный SHA-256 отпечаток)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                decoration: BoxDecoration(
                  color: context.bgColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF7C4DFF).withValues(alpha: 0.3)),
                ),
                child: Column(
                  children: [
                    Text(
                      topHalf,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 16,
                        letterSpacing: 2,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF03DAC6),
                      ),
                    ),
                    if (bottomHalf.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        bottomHalf,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 16,
                          letterSpacing: 2,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF03DAC6),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              // Кнопка копирования
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: safetyNumber));
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Код безопасности скопирован'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                  icon: Icon(Icons.copy, size: 16),
                  label: const Text('Скопировать код'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF7C4DFF),
                    side: BorderSide(color: Color(0xFF7C4DFF)),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Технические детали шифрования
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: context.hoverBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.lock_clock, size: 16, color: context.textMuted),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Протокол: X25519 (ECDH) + AES-GCM 256-bit. Сервер видит только зашифрованные пакеты (Zero Knowledge).',
                        style: TextStyle(fontSize: 10, color: context.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
