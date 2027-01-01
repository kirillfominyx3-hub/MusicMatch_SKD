// ============================================================
// ЕДИНЫЙ ПРОВАЙДЕР ЧАТА (WebSocket + Hive + Go Relay)
// ============================================================

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../core/domain/user.dart';
import '../../../core/presentation/app_lifecycle_provider.dart';
import '../../../core/presentation/user_provider.dart';
import '../../../core/services/api_config.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/e2e_service.dart';
import '../domain/chat_rich_payload.dart';

/// Санитизация контента сообщений (очистка управляющих символов и ограничение длины)
String sanitizeMessageContent(String input) {
  // Удаляем непечатные управляющие символы кроме переноса строки и табуляции
  var text = input.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F]'), '');
  // Для структурированных ::mm_msg:: карточек (например, плейлисты на 50+ треков)
  // нужен больший лимит, иначе JSON обрежется посередине и сломает рендер карточки.
  final maxLen = text.trimLeft().startsWith(ChatRichPayload.prefix) ? 200000 : 10000;
  if (text.length > maxLen) {
    text = text.substring(0, maxLen);
  }
  return text.trim();
}

ImageProvider? resolveChatAvatarProvider(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.startsWith('file:')) return null;
  if (trimmed.startsWith('data:image')) {
    final comma = trimmed.indexOf(',');
    if (comma != -1) {
      try {
        return MemoryImage(base64Decode(trimmed.substring(comma + 1)));
      } catch (_) {
        return null;
      }
    }
  }
  return CachedNetworkImageProvider(trimmed);
}

class RegisteredChatUser {
  final String id;
  final String username;
  final String displayName;
  final String avatarUrl;
  final String email;
  final String publicKey;
  final bool isOnline;

  const RegisteredChatUser({
    required this.id,
    required this.username,
    this.displayName = '',
    this.avatarUrl = '',
    required this.email,
    this.publicKey = '',
    required this.isOnline,
  });

  String get effectiveName =>
      displayName.trim().isNotEmpty ? displayName.trim() : username;

  factory RegisteredChatUser.fromJson(Map<String, dynamic> json) => RegisteredChatUser(
        id: json['id'] as String? ?? '',
        username: json['username'] as String? ?? 'Пользователь',
        displayName: json['display_name'] as String? ?? '',
        avatarUrl: json['avatar_url'] as String? ?? '',
        email: json['email'] as String? ?? '',
        publicKey: json['public_key'] as String? ?? '',
        isOnline: json['is_online'] as bool? ?? false,
      );
}

class ChatState {
  final Map<String, List<ChatMessage>> messagesByUserId;
  final Map<String, int> unreadByUserId;
  final List<RegisteredChatUser> availableUsers;
  final List<RegisteredChatUser>? searchResults;
  final Set<String> typingUserIds;
  final String searchQuery;
  final bool isConnected;
  final bool isAuthError;
  final bool isLoadingUsers;
  final bool isSearching;

  const ChatState({
    this.messagesByUserId = const {},
    this.unreadByUserId = const {},
    this.availableUsers = const [],
    this.searchResults,
    this.typingUserIds = const {},
    this.searchQuery = '',
    this.isConnected = false,
    this.isAuthError = false,
    this.isLoadingUsers = false,
    this.isSearching = false,
  });

  int get totalUnread => unreadByUserId.values.fold(0, (a, b) => a + b);

  ChatState copyWith({
    Map<String, List<ChatMessage>>? messagesByUserId,
    Map<String, int>? unreadByUserId,
    List<RegisteredChatUser>? availableUsers,
    List<RegisteredChatUser>? searchResults,
    bool clearSearchResults = false,
    Set<String>? typingUserIds,
    String? searchQuery,
    bool? isConnected,
    bool? isAuthError,
    bool? isLoadingUsers,
    bool? isSearching,
  }) {
    return ChatState(
      messagesByUserId: messagesByUserId ?? this.messagesByUserId,
      unreadByUserId: unreadByUserId ?? this.unreadByUserId,
      availableUsers: availableUsers ?? this.availableUsers,
      searchResults: clearSearchResults ? null : (searchResults ?? this.searchResults),
      typingUserIds: typingUserIds ?? this.typingUserIds,
      searchQuery: searchQuery ?? this.searchQuery,
      isConnected: isConnected ?? this.isConnected,
      isAuthError: isAuthError ?? this.isAuthError,
      isLoadingUsers: isLoadingUsers ?? this.isLoadingUsers,
      isSearching: isSearching ?? this.isSearching,
    );
  }
}

final chatProvider = StateNotifierProvider<ChatNotifier, ChatState>((ref) {
  final baseUrl = ref.watch(apiBaseUrlProvider);
  final notifier = ChatNotifier(
    baseUrl: baseUrl,
    onSessionExpired: (reason) {
      Future.microtask(() {
        if (reason != null && reason.isNotEmpty) {
          ref.read(forcedLogoutReasonProvider.notifier).state = reason;
        }
        ref.read(authServiceProvider).logout();
        ref.read(authUserProvider.notifier).state = null;
      });
    },
  );
  ref.listen<bool>(appInBackgroundProvider, (_, inBackground) {
    notifier.setBackgroundPaused(inBackground);
  });
  final myUserId = ref.watch(myUserIdProvider);
  if (myUserId.isNotEmpty) {
    notifier.connect(myUserId);
    notifier.fetchUsers(myUserId);
  }
  return notifier;
});

class ChatNotifier extends StateNotifier<ChatState> {
  final String baseUrl;
  final void Function(String? reason)? onSessionExpired;
  final E2EService _e2e = E2EService();
  final Map<String, String> _peerPublicKeys = {};
  final Map<String, Timer> _typingTimers = {};
  final StreamController<ChatRichPayload> _botEventController =
      StreamController<ChatRichPayload>.broadcast();
  WebSocketChannel? _channel;
  String? _activeChatPeerId;

  Stream<ChatRichPayload> get botEvents => _botEventController.stream;

  void setActiveChatPeer(String? peerId) {
    _activeChatPeerId = peerId;
    if (peerId != null && state.unreadByUserId.containsKey(peerId)) {
      final nextUnread = Map<String, int>.from(state.unreadByUserId);
      nextUnread.remove(peerId);
      state = state.copyWith(unreadByUserId: nextUnread);
    }
  }
  String? _myUserId;
  String? _lastSyncTimestamp;
  Timer? _reconnectTimer;
  Timer? _syncTimer;
  Timer? _pingTimer;
  bool _isSyncing = false;
  bool _handledExpiry = false;
  bool _backgroundPaused = false;
  int _reconnectAttempt = 0;

  /// Единый переиспользуемый HTTP-клиент (keep-alive) вместо создания нового Dio на каждый опрос.
  late final Dio _dio = Dio(
    BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 4),
    ),
  )..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (!options.headers.containsKey('Authorization')) {
            final token = _getAuthToken();
            if (token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          handler.next(options);
        },
      ),
    );

  ChatNotifier({String? baseUrl, this.onSessionExpired})
      : baseUrl = baseUrl ?? ApiConfig.resolveBaseUrl(),
        super(const ChatState());

  /// Приостанавливает/возобновляет фоновый HTTP-опрос чата при уходе приложения в фон.
  void setBackgroundPaused(bool paused) {
    if (_backgroundPaused == paused) return;
    _backgroundPaused = paused;
    if (paused) {
      _stopSyncTimer();
    } else {
      _ensureSyncTimer();
      final userId = _myUserId;
      if (userId != null && userId.isNotEmpty && !state.isConnected) {
        fetchUsers(userId, isBackground: true);
        syncMessages(userId);
      }
    }
  }

  void _triggerSessionExpired([String? reason]) {
    if (_handledExpiry) return;
    _handledExpiry = true;
    _reconnectTimer?.cancel();
    _syncTimer?.cancel();
    _pingTimer?.cancel();
    _channel?.sink.close();
    _channel = null;
    onSessionExpired?.call(reason);
  }

  String _hiveKey(String peerId) {
    final me = _myUserId ?? '';
    return me.isNotEmpty ? '${me}_$peerId' : peerId;
  }

  Future<void> _loadHistoryFromHive(String myUserId) async {
    try {
      if (!Hive.isBoxOpen('chat_messages')) {
        await Hive.openBox('chat_messages');
      }
      final box = Hive.box('chat_messages');
      final map = <String, List<ChatMessage>>{};
      final prefix = '${myUserId}_';
      DateTime? maxTs;

      for (final key in box.keys) {
        final keyStr = key.toString();
        if (!keyStr.startsWith(prefix)) continue;
        final peerId = keyStr.substring(prefix.length);
        final raw = box.get(key);
        if (raw is List) {
          final msgs = raw.map((item) {
            try {
              if (item is Map) {
                return ChatMessage.fromJson(Map<String, dynamic>.from(item));
              } else if (item is String) {
                return ChatMessage.fromJson(json.decode(item));
              }
            } catch (_) {}
            return null;
          }).whereType<ChatMessage>().toList();

          if (msgs.isNotEmpty) {
            map[peerId] = msgs;
            for (final m in msgs) {
              if (maxTs == null || m.timestamp.isAfter(maxTs)) {
                maxTs = m.timestamp;
              }
            }
          }
        }
      }

      if (maxTs != null) {
        _lastSyncTimestamp = maxTs.toUtc().toIso8601String();
      }
      state = state.copyWith(messagesByUserId: map);
    } catch (_) {}
  }

  Future<void> _saveMessagesForUser(String userId, List<ChatMessage> messages) async {
    try {
      if (!Hive.isBoxOpen('chat_messages')) {
        await Hive.openBox('chat_messages');
      }
      final box = Hive.box('chat_messages');
      final serialized = messages.map((m) => json.encode(m.toJson())).toList();
      await box.put(_hiveKey(userId), serialized);
    } catch (_) {}
  }

  Future<String?> getPeerPublicKey(String peerId) async {
    if (peerId == 'bot' || peerId.isEmpty) return null;
    final cached = _peerPublicKeys[peerId];
    if (cached != null && cached.isNotEmpty) return cached;

    try {
      final token = _getAuthToken();
      if (token.isEmpty) return null;
      final resp = await _dio.get('/auth/public-key', queryParameters: {'user_id': peerId});
      dynamic data = resp.data;
      if (data is String && data.isNotEmpty) {
        data = json.decode(data);
      }
      if (data is Map && data['public_key'] is String) {
        final pk = (data['public_key'] as String).trim();
        if (pk.isNotEmpty) {
          _peerPublicKeys[peerId] = pk;
          return pk;
        }
      }
    } catch (_) {}
    return null;
  }

  void connect(String myUserId) {
    final userChanged = _myUserId != myUserId;
    _myUserId = myUserId;
    if (userChanged) {
      _lastSyncTimestamp = null;
      _loadHistoryFromHive(myUserId);
    }
    _startTimers(myUserId);

    if (_channel != null && state.isConnected) {
      return;
    }
    _reconnectTimer?.cancel();
    final prevChannel = _channel;
    _channel = null;
    prevChannel?.sink.close();

    try {
      final token = Hive.isBoxOpen('user_prefs')
          ? (Hive.box('user_prefs').get('token') as String? ?? '')
          : '';
      if (token.isEmpty) return;
      // Безопасный WebSocket путь: токен НЕ передается в URL параметрах (защита от утечки через серверные и прокси логи)
      const wsPath = '/messaging/ws';
      final wsUrl = ApiConfig.toWebSocketUrl(baseUrl, wsPath);
      final uri = Uri.parse(wsUrl);
      final channel = WebSocketChannel.connect(uri);
      _channel = channel;

      // На Android/iOS IOWebSocketChannel.ready может выбросить SocketException асинхронно
      channel.ready.catchError((_) {
        if (identical(_channel, channel)) {
          _channel = null;
          state = state.copyWith(isConnected: false);
          _ensureSyncTimer();
          _scheduleReconnect();
        }
      });

      // Отправляем аутентификационный handshake в первом сообщении
      channel.sink.add(json.encode({'type': 'auth', 'token': token}));

      channel.stream.listen(
        (event) {
          if (!identical(_channel, channel)) return;
          try {
            final data = json.decode(event as String) as Map<String, dynamic>;
            final type = data['type'] as String?;

            if (type == 'auth_ok') {
              _reconnectAttempt = 0;
              state = state.copyWith(isConnected: true, isAuthError: false);
              // WebSocket активен — периодический HTTP-опрос не нужен
              _stopSyncTimer();
              return;
            } else if (type == 'force_logout' || type == 'auth_error') {
              final reason = data['payload']?.toString() ?? data['message']?.toString();
              state = state.copyWith(isConnected: false, isAuthError: true);
              _triggerSessionExpired(reason);
              return;
            }

            if (type == 'message') {
              final fromId = data['from'] as String?;
              final rawPayload = data['payload'] as String? ?? '';
              final id = data['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString();
              final timestampStr = data['timestamp'] as String?;
              final timestamp = DateTime.tryParse(timestampStr ?? '') ?? DateTime.now();

              if (fromId != null && fromId.isNotEmpty) {
                _e2e.tryDecryptMessage(payload: rawPayload, isFromMe: false).then((decrypted) {
                  final content = sanitizeMessageContent(decrypted);
                  if (content.isNotEmpty) {
                    _onMessageReceived(
                      fromId: fromId,
                      message: ChatMessage(
                        id: id,
                        senderId: fromId,
                        content: content,
                        timestamp: timestamp,
                        status: MessageStatus.delivered,
                      ),
                    );
                  }
                });
              }
            } else if (type == 'ack') {
              final ackId = data['id'] as String?;
              final statusStr = data['status'] as String?;
              if (ackId != null) {
                _onAckReceived(
                  ackId: ackId,
                  status: statusStr == 'delivered'
                      ? MessageStatus.delivered
                      : MessageStatus.sent,
                );
              }
            } else if (type == 'typing') {
              final fromId = data['from'] as String?;
              final isTyping = data['is_typing'] == true;
              if (fromId != null && fromId.isNotEmpty) {
                _setTyping(fromId, isTyping);
              }
            } else if (type == 'chat_cleared') {
              final fromId = data['from'] as String?;
              if (fromId != null && fromId.isNotEmpty) {
                _clearLocalChat(fromId);
              }
            }
          } catch (_) {}
        },
        onDone: () {
          if (!identical(_channel, channel)) return;
          _channel = null;
          state = state.copyWith(isConnected: false);
          _ensureSyncTimer();
          _scheduleReconnect();
        },
        onError: (_) {
          if (!identical(_channel, channel)) return;
          _channel = null;
          state = state.copyWith(isConnected: false);
          _ensureSyncTimer();
          _scheduleReconnect();
        },
      );
    } catch (_) {
      state = state.copyWith(isConnected: false);
      _ensureSyncTimer();
      _scheduleReconnect();
    }
  }

  void _startTimers(String myUserId) {
    _pingTimer?.cancel();

    // 1. Пинг WebSocket каждые 20 сек — предотвращает разрыв соединения по таймауту
    _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (state.isConnected && _channel != null) {
        try {
          _channel!.sink.add(json.encode({'type': 'ping'}));
        } catch (_) {}
      }
    });

    // 2. Фоновая автосинхронизация — только когда WebSocket не подключён
    _ensureSyncTimer();
  }

  // _syncTimer управляется отдельно: он не нужен при активном WebSocket
  // и приостанавливается, когда приложение в фоне.
  void _ensureSyncTimer() {
    if (_backgroundPaused || state.isConnected) {
      _stopSyncTimer();
      return;
    }
    if (_syncTimer != null) return;
    _syncTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_backgroundPaused || state.isConnected) {
        _stopSyncTimer();
        return;
      }
      final userId = _myUserId;
      if (userId != null && userId.isNotEmpty) {
        fetchUsers(userId, isBackground: true);
        syncMessages(userId);
      }
    });
  }

  void _stopSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    final token = _getAuthToken();
    if (token.isEmpty) return;
    // Экспоненциальный backoff: 3, 6, 12, 24, 48, 60 сек (максимум 60 сек)
    final attempt = _reconnectAttempt > 5 ? 5 : _reconnectAttempt;
    final delaySec = (3 * (1 << attempt)).clamp(3, 60);
    _reconnectAttempt++;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (_myUserId != null && _myUserId!.isNotEmpty) {
        connect(_myUserId!);
      }
    });
  }

  void _onMessageReceived({required String fromId, required ChatMessage message}) {
    final currentList = state.messagesByUserId[fromId] ?? [];
    // Избегаем дубликатов по ID
    if (currentList.any((m) => m.id == message.id)) return;

    final updatedList = [...currentList, message];
    final updatedMap = Map<String, List<ChatMessage>>.from(state.messagesByUserId);
    updatedMap[fromId] = updatedList;

    Map<String, int>? nextUnread;
    if (fromId != _activeChatPeerId) {
      nextUnread = Map<String, int>.from(state.unreadByUserId);
      nextUnread[fromId] = (nextUnread[fromId] ?? 0) + 1;
    }

    state = state.copyWith(
      messagesByUserId: updatedMap,
      unreadByUserId: nextUnread,
    );
    _setTyping(fromId, false);
    _saveMessagesForUser(fromId, updatedList);

    if (fromId == 'bot') {
      final parsed = ChatRichPayload.tryParse(message.content);
      if (parsed.kind == 'playlist' || parsed.kind == 'action') {
        _botEventController.add(parsed);
      }
    }

    // Если отправителя еще нет в контактах, сразу запрашиваем список пользователей
    if (_myUserId != null && !state.availableUsers.any((u) => u.id == fromId)) {
      fetchUsers(_myUserId!, isBackground: true);
    }
  }

  void _onAckReceived({required String ackId, required MessageStatus status}) {
    final updatedMap = Map<String, List<ChatMessage>>.from(state.messagesByUserId);
    bool changed = false;

    for (final entry in updatedMap.entries) {
      final list = entry.value;
      final idx = list.indexWhere((m) => m.id == ackId);
      if (idx != -1) {
        final existing = list[idx];
        final updatedList = List<ChatMessage>.from(list);
        updatedList[idx] = ChatMessage(
          id: existing.id,
          senderId: existing.senderId,
          content: existing.content,
          timestamp: existing.timestamp,
          status: status,
        );
        updatedMap[entry.key] = updatedList;
        changed = true;
        _saveMessagesForUser(entry.key, updatedList);
        break;
      }
    }

    if (changed) {
      state = state.copyWith(messagesByUserId: updatedMap);
    }
  }

  Future<void> fetchUsers(String myUserId, {bool isBackground = false}) async {
    if (!isBackground) {
      state = state.copyWith(isLoadingUsers: true);
    }
    try {
      final token = _getAuthToken();
      if (token.isEmpty) {
        if (!isBackground) state = state.copyWith(isLoadingUsers: false);
        return;
      }
      final resp = await _dio.get('/chat/users', queryParameters: {'me': myUserId});
      dynamic raw = resp.data;
      if (raw is String && raw.isNotEmpty) {
        try { raw = json.decode(raw); } catch (_) {}
      }
      final list = (raw is List ? raw : [])
          .map((u) => RegisteredChatUser.fromJson(Map<String, dynamic>.from(u as Map)))
          .toList();

      for (final u in list) {
        if (u.publicKey.isNotEmpty) {
          _peerPublicKeys[u.id] = u.publicKey;
        }
      }

      final bot = const RegisteredChatUser(
        id: 'bot',
        username: 'MusicMatch Бот 🤖',
        email: 'bot@musicmatch.app',
        isOnline: true,
      );

      final users = [bot, ...list.where((u) => u.id != 'bot')];

      // Добавляем пользователей, с которыми уже есть история сообщений
      final knownUserIds = users.map((u) => u.id).toSet();
      for (final peerId in state.messagesByUserId.keys) {
        if (!knownUserIds.contains(peerId) && peerId != 'me') {
          users.add(RegisteredChatUser(
            id: peerId,
            username: peerId.length > 8 ? '@${peerId.substring(0, 8)}...' : '@$peerId',
            email: '',
            isOnline: false,
          ));
        }
      }

      state = state.copyWith(availableUsers: users, isLoadingUsers: false);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401) {
        _triggerSessionExpired();
        return;
      }
      if (!isBackground) {
        final bot = const RegisteredChatUser(
          id: 'bot',
          username: 'MusicMatch Бот 🤖',
          email: 'bot@musicmatch.app',
          isOnline: true,
        );
        state = state.copyWith(availableUsers: [bot], isLoadingUsers: false);
      }
    } catch (_) {
      if (!isBackground) {
        final bot = const RegisteredChatUser(
          id: 'bot',
          username: 'MusicMatch Бот 🤖',
          email: 'bot@musicmatch.app',
          isOnline: true,
        );
        state = state.copyWith(availableUsers: [bot], isLoadingUsers: false);
      }
    }
  }

  /// Автосинхронизация сообщений с бэкенда (вытягивает новые сообщения без участия пользователя)
  Future<void> syncMessages(String myUserId) async {
    if (_isSyncing) return;
    _isSyncing = true;
    try {
      final token = _getAuthToken();
      if (token.isEmpty) return;
      final queryParams = <String, dynamic>{'me': myUserId};
      if (_lastSyncTimestamp != null && _lastSyncTimestamp!.isNotEmpty) {
        queryParams['since'] = _lastSyncTimestamp;
      }
      final resp = await _dio.get('/chat/sync', queryParameters: queryParams);
      dynamic raw = resp.data;
      if (raw is String && raw.isNotEmpty) {
        try { raw = json.decode(raw); } catch (_) {}
      }
      if (raw is List) {
        final updatedMap = Map<String, List<ChatMessage>>.from(state.messagesByUserId);
        final nextUnread = Map<String, int>.from(state.unreadByUserId);
        bool hasChanges = false;
        bool unreadChanged = false;

        for (final item in raw) {
          if (item is! Map) continue;
          final msgId = item['id']?.toString() ?? '';
          final senderId = item['sender_id']?.toString() ?? '';
          final toId = item['to_id']?.toString() ?? '';
          final rawPayload = item['payload']?.toString() ?? '';
          final timestampStr = item['timestamp']?.toString();
          final timestamp = DateTime.tryParse(timestampStr ?? '') ?? DateTime.now();
          final statusStr = item['status']?.toString();

          if (msgId.isEmpty || rawPayload.isEmpty) continue;
          if (timestampStr != null && timestampStr.isNotEmpty) {
            _lastSyncTimestamp = timestampStr;
          }

          final isFromMe = senderId == myUserId;
          final peerId = isFromMe ? toId : senderId;
          if (peerId.isEmpty) continue;

          final decrypted = await _e2e.tryDecryptMessage(
            payload: rawPayload,
            isFromMe: isFromMe,
          );
          final payload = sanitizeMessageContent(decrypted);
          if (payload.isEmpty) continue;

          final currentList = updatedMap[peerId] ?? [];
          final existingIdx = currentList.indexWhere((m) => m.id == msgId);

          if (existingIdx == -1) {
            // Новое входящее или отправленное сообщение
            final newMsg = ChatMessage(
              id: msgId,
              senderId: isFromMe ? 'me' : senderId,
              content: payload,
              timestamp: timestamp,
              status: statusStr == 'delivered' ? MessageStatus.delivered : MessageStatus.sent,
            );
            final newList = [...currentList, newMsg];
            newList.sort((a, b) => a.timestamp.compareTo(b.timestamp));
            updatedMap[peerId] = newList;
            _saveMessagesForUser(peerId, newList);
            hasChanges = true;
            if (!isFromMe && peerId != _activeChatPeerId) {
              nextUnread[peerId] = (nextUnread[peerId] ?? 0) + 1;
              unreadChanged = true;
            }
          }
        }

        if (hasChanges) {
          state = state.copyWith(
            messagesByUserId: updatedMap,
            unreadByUserId: unreadChanged ? nextUnread : state.unreadByUserId,
          );
        }
      }
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        _triggerSessionExpired();
      }
    } catch (_) {
      // Игнорируем временные сетевые сбои
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> searchUsers(String query, String myUserId) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(clearSearchResults: true, searchQuery: '', isSearching: false);
      return;
    }

    state = state.copyWith(searchQuery: trimmed, isSearching: true);
    try {
      final token = _getAuthToken();
      if (token.isEmpty) {
        state = state.copyWith(isSearching: false);
        return;
      }
      final resp = await _dio.get('/chat/users', queryParameters: {
        'me': myUserId,
        'q': trimmed,
      });
      dynamic raw = resp.data;
      if (raw is String && raw.isNotEmpty) {
        try { raw = json.decode(raw); } catch (_) {}
      }
      final list = (raw is List ? raw : [])
          .map((u) => RegisteredChatUser.fromJson(Map<String, dynamic>.from(u as Map)))
          .toList();

      for (final u in list) {
        if (u.publicKey.isNotEmpty) {
          _peerPublicKeys[u.id] = u.publicKey;
        }
      }

      state = state.copyWith(searchResults: list, isSearching: false);
    } catch (_) {
      state = state.copyWith(searchResults: [], isSearching: false);
    }
  }

  void clearSearch() {
    state = state.copyWith(clearSearchResults: true, searchQuery: '', isSearching: false);
  }

  void _setTyping(String peerId, bool isTyping) {
    _typingTimers[peerId]?.cancel();
    _typingTimers.remove(peerId);
    final updated = Set<String>.from(state.typingUserIds);
    if (isTyping) {
      updated.add(peerId);
      final ttl = peerId == 'bot' ? const Duration(seconds: 35) : const Duration(seconds: 5);
      _typingTimers[peerId] = Timer(ttl, () {
        if (!mounted) return;
        final next = Set<String>.from(state.typingUserIds)..remove(peerId);
        state = state.copyWith(typingUserIds: next);
      });
    } else {
      updated.remove(peerId);
    }
    state = state.copyWith(typingUserIds: updated);
  }

  void sendTyping(String toUserId, bool isTyping) {
    if (!state.isConnected || _channel == null || toUserId == 'bot') return;
    try {
      _channel!.sink.add(json.encode({
        'type': 'typing',
        'to': toUserId,
        'is_typing': isTyping,
      }));
    } catch (_) {}
  }

  Future<void> _clearLocalChat(String peerId) async {
    final updatedMsgs = Map<String, List<ChatMessage>>.from(state.messagesByUserId);
    updatedMsgs.remove(peerId);
    final updatedUnread = Map<String, int>.from(state.unreadByUserId);
    updatedUnread.remove(peerId);
    state = state.copyWith(
      messagesByUserId: updatedMsgs,
      unreadByUserId: updatedUnread,
    );
    try {
      if (!Hive.isBoxOpen('chat_messages')) {
        await Hive.openBox('chat_messages');
      }
      await Hive.box('chat_messages').delete(_hiveKey(peerId));
    } catch (_) {}
  }

  /// Очищает историю переписки с собеседником (локально и на сервере).
  /// Если [forEveryone] == true, удаляет переписку также и у собеседника.
  Future<bool> clearChatHistory(String peerId, {required bool forEveryone}) async {
    final token = _getAuthToken();
    if (token.isNotEmpty) {
      try {
        await _dio.post(
          '/chat/clear',
          data: {
            'peer_id': peerId,
            'for_everyone': forEveryone,
          },
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (code == 401 || code == 403) {
          _triggerSessionExpired();
        }
        return false;
      } catch (_) {
        return false;
      }
    }
    await _clearLocalChat(peerId);
    return true;
  }

  Future<void> sendRichMessage({
    required String toUserId,
    required ChatRichPayload payload,
  }) async {
    await sendMessage(toUserId: toUserId, text: payload.encode());
  }

  Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = json.decode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  Future<Map<String, dynamic>?> uploadChatAttachment({
    required String filename,
    required Uint8List bytes,
    bool encrypt = true,
  }) async {
    final token = _getAuthToken();
    if (token.isEmpty) return null;
    try {
      Uint8List uploadBytes = bytes;
      String uploadFilename = filename;
      String? fileKeyBase64;

      if (encrypt) {
        final enc = await _e2e.encryptFileBytes(bytes);
        uploadBytes = enc.encryptedBytes;
        uploadFilename = '${const Uuid().v4()}.enc';
        fileKeyBase64 = enc.keyBase64;
      }

      final formData = FormData.fromMap({
        'file': MultipartFile.fromBytes(uploadBytes, filename: uploadFilename),
      });
      final resp = await _dio.post(
        '/chat/upload',
        data: formData,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final result = _decodeJsonMap(resp.data);
      if (result != null && encrypt && fileKeyBase64 != null) {
        result['name'] = filename;
        result['size'] = bytes.length;
        result['e2e'] = true;
        result['e2e_key'] = fileKeyBase64;
      }
      return result;
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> _fetchProfileMap({String? userId}) async {
    final token = _getAuthToken();
    if (token.isEmpty) return null;
    try {
      final resp = await _dio.get(
        '/matching/profile',
        queryParameters: userId != null ? {'user_id': userId} : null,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      return _decodeJsonMap(resp.data);
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> fetchPeerProfile(String userId) async {
    if (userId.isEmpty || userId == 'bot') return null;
    return _fetchProfileMap(userId: userId);
  }

  Future<Map<String, dynamic>?> fetchMyProfileForShare() async {
    return _fetchProfileMap();
  }

  String _getAuthToken() {
    if (Hive.isBoxOpen('user_prefs')) {
      return Hive.box('user_prefs').get('token') as String? ?? '';
    }
    return '';
  }

  Future<void> sendMessage({required String toUserId, required String text}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final sanitized = sanitizeMessageContent(trimmed);
    if (sanitized.isEmpty) return;

    final msgId = const Uuid().v4();
    final newMsg = ChatMessage(
      id: msgId,
      senderId: 'me',
      content: sanitized,
      timestamp: DateTime.now(),
      status: state.isConnected ? MessageStatus.sent : MessageStatus.sending,
    );

    final currentList = state.messagesByUserId[toUserId] ?? [];
    final updatedList = [...currentList, newMsg];
    final updatedMap = Map<String, List<ChatMessage>>.from(state.messagesByUserId);
    updatedMap[toUserId] = updatedList;
    state = state.copyWith(messagesByUserId: updatedMap);

    await _saveMessagesForUser(toUserId, updatedList);

    if (state.isConnected && _channel != null) {
      final activeChannel = _channel!;
      String wirePayload = sanitized;
      if (toUserId != 'bot') {
        final peerPubKey = await getPeerPublicKey(toUserId);
        if (peerPubKey != null && peerPubKey.isNotEmpty) {
          try {
            final myPubKey = await _e2e.getOrCreatePublicKey();
            wirePayload = await _e2e.encryptDualEnvelope(
              plaintext: sanitized,
              recipientPublicKeyBase64: peerPubKey,
              senderPublicKeyBase64: myPubKey,
            );
          } catch (_) {
            wirePayload = sanitized;
          }
        }
      }
      if (!mounted || !identical(_channel, activeChannel) || !state.isConnected) {
        return;
      }
      activeChannel.sink.add(json.encode({
        'type': 'message',
        'id': msgId,
        'to': toUserId,
        'payload': wirePayload,
      }));
      if (toUserId == 'bot') {
        _setTyping('bot', true);
      }
    }
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _syncTimer?.cancel();
    _syncTimer = null;
    _pingTimer?.cancel();
    for (final timer in _typingTimers.values) {
      timer.cancel();
    }
    _typingTimers.clear();
    _botEventController.close();
    _channel?.sink.close();
    _dio.close();
    super.dispose();
  }
}
