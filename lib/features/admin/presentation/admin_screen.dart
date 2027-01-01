import '../../../core/presentation/app_colors.dart';
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../../core/presentation/app_toast.dart';
import '../../../core/presentation/liquid_glass.dart';
import '../../../core/services/api_config.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/utils/web_actions.dart';

class AdminScreen extends ConsumerStatefulWidget {
  const AdminScreen({super.key});

  @override
  ConsumerState<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends ConsumerState<AdminScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final TextEditingController _keyCtrl = TextEditingController();
  final TextEditingController _userSearchCtrl = TextEditingController();
  final TextEditingController _dbSearchCtrl = TextEditingController();

  bool _checkingAccess = true;
  bool _isAdmin = false;
  bool _verifyingKey = false;
  String? _accessError;

  // Metrics
  Map<String, dynamic>? _metrics;
  bool _loadingMetrics = false;
  String? _metricsError;
  bool _autoRefresh = true;
  Timer? _refreshTimer;

  // Users
  List<Map<String, dynamic>> _users = [];
  bool _loadingUsers = false;

  // Database explorer
  List<Map<String, dynamic>> _tables = [];
  String? _selectedTable;
  List<String> _dbCols = [];
  List<Map<String, dynamic>> _dbRows = [];
  int _dbTotalRows = 0;
  int _dbOffset = 0;
  static const int _dbLimit = 50;
  bool _loadingDB = false;

  // Live logs
  final TextEditingController _logSearchCtrl = TextEditingController();
  List<String> _logs = [];
  bool _loadingLogs = false;
  Timer? _logAutoTimer;
  bool _logAutoRefresh = false;
  final TextEditingController _consoleCtrl = TextEditingController();
  final List<String> _consoleHistory = [];
  bool _consoleBusy = false;
  final TextEditingController _inspectCtrl = TextEditingController();
  Map<String, dynamic> _inspectData = const {};
  Map<String, dynamic> _integrityData = const {};
  List<dynamic> _historyPoints = const [];
  List<String> _persistedLogs = const [];
  List<dynamic> _activeUsers = const [];
  Map<String, dynamic> _activeCounts = const {};
  String _activeFilter = 'all';
  Map<String, dynamic> _logStats = const {};
  Map<String, dynamic> _sensors = const {};

  // Runtime config & broadcast
  final TextEditingController _proxyCtrl = TextEditingController();
  final TextEditingController _transportServersCtrl = TextEditingController();
  bool _transportEnabled = false;
  int _transportVersion = 0;
  bool _savingTransport = false;
  final TextEditingController _ytCookiesCtrl = TextEditingController();
  final TextEditingController _geminiKeyCtrl = TextEditingController();
  final TextEditingController _groqKeyCtrl = TextEditingController();
  final TextEditingController _openRouterKeyCtrl = TextEditingController();
  Map<String, dynamic> _configStatus = {};
  bool _savingConfig = false;

  final TextEditingController _broadcastCtrl = TextEditingController();
  bool _broadcastInApp = true;
  bool _broadcastTelegram = false;
  bool _sendingBroadcast = false;

  // Cache files & actions
  List<Map<String, dynamic>> _cacheFiles = [];
  bool _loadingCacheFiles = false;
  bool _refreshingFeeds = false;
  bool _downloadingBackup = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 8, vsync: this);
    _checkAdminAccess();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _tabCtrl.dispose();
    _keyCtrl.dispose();
    _userSearchCtrl.dispose();
    _dbSearchCtrl.dispose();
    _logSearchCtrl.dispose();
    _proxyCtrl.dispose();
    _transportServersCtrl.dispose();
    _ytCookiesCtrl.dispose();
    _geminiKeyCtrl.dispose();
    _groqKeyCtrl.dispose();
    _openRouterKeyCtrl.dispose();
    _broadcastCtrl.dispose();
    _logAutoTimer?.cancel();
    _consoleCtrl.dispose();
    _inspectCtrl.dispose();
    super.dispose();
  }

  String _getToken() {
    final user = ref.read(authUserProvider);
    if (user != null && user.token.isNotEmpty) return user.token;
    if (Hive.isBoxOpen('user_prefs')) {
      return Hive.box('user_prefs').get('token') as String? ?? '';
    }
    return '';
  }

  String _getSavedAdminKey() {
    if (Hive.isBoxOpen('user_prefs')) {
      return Hive.box('user_prefs').get('admin_access_key') as String? ?? '';
    }
    return '';
  }

  void _saveAdminKey(String key) {
    if (Hive.isBoxOpen('user_prefs')) {
      Hive.box('user_prefs').put('admin_access_key', key);
    }
  }

  Dio _buildDio() {
    final baseUrl = ref.read(apiBaseUrlProvider);
    return Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
    ));
  }

  Options _adminOptions() {
    final token = _getToken();
    final adminKey = _getSavedAdminKey();
    return Options(headers: {
      'Authorization': 'Bearer $token',
      if (adminKey.isNotEmpty) 'X-Admin-Key': adminKey,
    });
  }

  Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.isNotEmpty) {
      try {
        final d = json.decode(raw);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return {};
  }

  Future<void> _checkAdminAccess() async {
    setState(() {
      _checkingAccess = true;
      _accessError = null;
    });
    try {
      final resp = await _buildDio().get('/admin/me', options: _adminOptions());
      final data = _asMap(resp.data);
      final ok = data['is_admin'] == true;
      if (!mounted) return;
      setState(() {
        _isAdmin = ok;
        _checkingAccess = false;
      });
      if (ok) {
        _startAutoRefresh();
        _loadAllAdminData();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAdmin = false;
        _checkingAccess = false;
      });
    }
  }

  Future<void> _verifyKey() async {
    final k = _keyCtrl.text.trim();
    if (k.isEmpty) return;
    setState(() {
      _verifyingKey = true;
      _accessError = null;
    });
    try {
      final resp = await _buildDio().post(
        '/admin/verify',
        data: {'admin_key': k},
        options: Options(headers: {'Authorization': 'Bearer ${_getToken()}'}),
      );
      final data = _asMap(resp.data);
      if (data['ok'] == true) {
        _saveAdminKey(k);
        if (!mounted) return;
        setState(() {
          _isAdmin = true;
          _verifyingKey = false;
        });
        _startAutoRefresh();
        _loadAllAdminData();
      } else {
        final detail = data['detail']?.toString();
        if (mounted) {
          setState(() {
            _verifyingKey = false;
            _accessError = detail != null && detail.isNotEmpty
                ? detail
                : 'Неверный ключ владельца';
          });
        }
      }
    } on DioException catch (e) {
      final detail = _asMap(e.response?.data)['detail']?.toString();
      final msg = detail != null && detail.isNotEmpty
          ? detail
          : (e.response == null
              ? 'Нет ответа от сервера (таймаут или ошибка сети)'
              : 'Неверный ключ владельца');
      if (mounted) {
        setState(() {
          _verifyingKey = false;
          _accessError = msg;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _verifyingKey = false;
          _accessError = 'Ошибка проверки ключа';
        });
      }
    }
  }

  void _startAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_autoRefresh || !mounted || !_isAdmin) return;
      if (_tabCtrl.index == 0) {
        _loadMetrics(silent: true);
        _loadSensors();
      } else if (_tabCtrl.index == 1) {
        _loadLogs(silent: true);
      }
    });
  }

  Future<void> _loadAllAdminData() async {
    await Future.wait([
      _loadMetrics(),
      _loadSensors(),
      _loadActive(),
      _loadLogs(),
      _loadConfig(),
      _loadCacheFiles(),
      _loadUsers(),
      _loadTables(),
    ]);
  }

  Future<void> _loadMetrics({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loadingMetrics = true;
        _metricsError = null;
      });
    }
    try {
      final resp = await _buildDio().get('/admin/metrics', options: _adminOptions());
      final data = _asMap(resp.data);
      if (mounted) {
        setState(() {
          _metrics = data.isEmpty ? null : data;
          _metricsError = data.isEmpty ? 'Пустой ответ от /admin/metrics' : null;
          _loadingMetrics = false;
        });
      }
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      final detail = _asMap(e.response?.data)['detail']?.toString();
      final msg = detail != null && detail.isNotEmpty
          ? 'HTTP ${code ?? '?'}: $detail'
          : (code != null
              ? 'Ошибка сервера (HTTP $code)'
              : 'Нет ответа от сервера (сеть или таймаут)');
      if (mounted && !silent) {
        setState(() {
          _metricsError = msg;
          _loadingMetrics = false;
        });
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _metricsError = 'Ошибка загрузки метрик: $e';
          _loadingMetrics = false;
        });
      }
    }
  }

  Future<void> _loadUsers() async {
    if (mounted) setState(() => _loadingUsers = true);
    try {
      final q = _userSearchCtrl.text.trim();
      final resp = await _buildDio().get(
        '/admin/users',
        queryParameters: q.isNotEmpty ? {'q': q} : null,
        options: _adminOptions(),
      );
      final data = _asMap(resp.data);
      final list = (data['users'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (mounted) {
        setState(() {
          _users = list;
          _loadingUsers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingUsers = false);
    }
  }

  Future<void> _loadTables() async {
    try {
      final resp = await _buildDio().get('/admin/db/tables', options: _adminOptions());
      final data = _asMap(resp.data);
      final list = (data['tables'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      setState(() {
        _tables = list;
        if (_selectedTable == null && list.isNotEmpty) {
          _selectedTable = list.first['name']?.toString();
        }
      });
      if (_selectedTable != null) {
        await _loadTableRows();
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось загрузить список таблиц БД');
    }
  }

  Future<void> _loadTableRows() async {
    final tbl = _selectedTable;
    if (tbl == null || tbl.isEmpty) return;
    if (mounted) setState(() => _loadingDB = true);
    try {
      final q = _dbSearchCtrl.text.trim();
      final resp = await _buildDio().get(
        '/admin/db/rows',
        queryParameters: {
          'table': tbl,
          'limit': _dbLimit,
          'offset': _dbOffset,
          if (q.isNotEmpty) 'q': q,
        },
        options: _adminOptions(),
      );
      final data = _asMap(resp.data);
      final cols = (data['columns'] as List? ?? []).map((e) => e.toString()).toList();
      final rows = (data['rows'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final total = (data['total_rows'] as num?)?.toInt() ?? rows.length;
      if (mounted) {
        setState(() {
          _dbCols = cols;
          _dbRows = rows;
          _dbTotalRows = total;
          _loadingDB = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingDB = false);
    }
  }

  Future<void> _toggleBan(Map<String, dynamic> user) async {
    final uid = user['id']?.toString() ?? '';
    final uname = user['username']?.toString() ?? uid;
    final currentlyBanned = user['is_banned'] == true;

    String reason = '';
    if (!currentlyBanned) {
      final reasonCtrl = TextEditingController(text: 'Нарушение правил');
      bool? confirmed;
      try {
        confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: context.surfaceColor,
            title: Text('Забанить @$uname?', style: TextStyle(color: context.textPrimary)),
            content: TextField(
              controller: reasonCtrl,
              style: TextStyle(color: context.textPrimary),
              decoration: InputDecoration(
                labelText: 'Причина бана',
                labelStyle: TextStyle(color: context.textSecondary),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Забанить'),
              ),
            ],
          ),
        );
        reason = reasonCtrl.text.trim();
      } finally {
        reasonCtrl.dispose();
      }
      if (confirmed != true) return;
    }

    try {
      await _buildDio().post(
        '/admin/users/ban',
        data: {'user_id': uid, 'banned': !currentlyBanned, 'reason': reason},
        options: _adminOptions(),
      );
      if (mounted) {
        AppToast.show(
          context,
          !currentlyBanned ? 'Пользователь @$uname заблокирован' : 'Пользователь @$uname разблокирован',
          type: AppToastType.success,
        );
      }
      await _loadUsers();
      await _loadMetrics(silent: true);
    } on DioException catch (e) {
      final msg = _asMap(e.response?.data)['detail']?.toString() ?? 'Ошибка операции';
      if (mounted) AppToast.error(context, msg);
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> user) async {
    final uid = user['id']?.toString() ?? '';
    final uname = user['username']?.toString() ?? uid;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.surfaceColor,
        title: Text('Удалить аккаунт @$uname?', style: TextStyle(color: Colors.redAccent)),
        content: Text(
          'Аккаунт и все его данные (плейлисты, лайки, сообщения, анкета) будут удалены безвозвратно.',
          style: TextStyle(color: context.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить навсегда'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _buildDio().post(
        '/admin/users/delete',
        data: {'user_id': uid},
        options: _adminOptions(),
      );
      if (mounted) {
        AppToast.show(context, 'Аккаунт @$uname удалён', type: AppToastType.success);
      }
      await _loadAllAdminData();
    } on DioException catch (e) {
      final msg = _asMap(e.response?.data)['detail']?.toString() ?? 'Ошибка удаления';
      if (mounted) AppToast.error(context, msg);
    }
  }

  Future<void> _cleanupCache() async {
    try {
      await _buildDio().post('/admin/cache/cleanup', options: _adminOptions());
      if (mounted) AppToast.show(context, 'Кэш очищен', type: AppToastType.success);
      await Future.wait([_loadMetrics(),
      _loadSensors(),
      _loadActive(), _loadCacheFiles()]);
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось очистить кэш');
    }
  }

  Future<void> _loadActive() async {
    try {
      final resp = await _buildDio().get('/admin/active', options: _adminOptions());
      final m = _asMap(resp.data);
      if (mounted) {
        setState(() {
          _activeUsers = (m['users'] as List?) ?? [];
          _activeCounts = _asMap(m['counts']);
        });
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось загрузить список онлайн-пользователей');
    }
  }
  Future<void> _loadSensors() async {
    try {
      final resp = await _buildDio().get('/admin/sensors', options: _adminOptions());
      if (mounted) {
        setState(() => _sensors = _asMap(resp.data));
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось загрузить данные сенсоров сервера');
    }
  }
  Future<void> _loadLogs({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loadingLogs = true);
    try {
      final q = _logSearchCtrl.text.trim();
      final resp = await _buildDio().get(
        '/admin/logs',
        queryParameters: {'limit': 300, if (q.isNotEmpty) 'q': q},
        options: _adminOptions(),
      );
      final data = _asMap(resp.data);
      final rawList = (data['lines'] ?? data['logs']) as List? ?? [];
      final list = rawList.map((e) => e.toString()).toList();
      final stats = _computeLogStats(list);
      if (mounted) {
        setState(() {
          _logs = list;
          _logStats = stats;
          _loadingLogs = false;
        });
      }
    } catch (_) {
      if (mounted && !silent) setState(() => _loadingLogs = false);
    }
  }

  Map<String, dynamic> _computeLogStats(List<String> lines) {
    var panic = 0;
    var http5xx = 0;
    var s3Err = 0;
    var streamErr = 0;
    var ytdlpErr = 0;
    var proxyErr = 0;
    var timeout = 0;
    for (final line in lines) {
      final low = line.toLowerCase();
      if (low.contains('panic')) panic++;
      if (line.contains(' -> 5')) http5xx++;
      if (low.contains('s3') &&
          (low.contains('error') || low.contains('ошибка') || low.contains('status='))) {
        s3Err++;
      }
      if (low.contains('[stream]') &&
          (low.contains('error') || low.contains('ошибка') || low.contains('fail'))) {
        streamErr++;
      }
      if (low.contains('yt-dlp') &&
          (low.contains('error') || low.contains('ошибка') || low.contains('fail'))) {
        ytdlpErr++;
      }
      if (low.contains('proxy') &&
          (low.contains('error') ||
              low.contains('ошибка') ||
              low.contains('fail') ||
              low.contains('dead'))) {
        proxyErr++;
      }
      if (low.contains('timeout') || low.contains('deadline exceeded')) timeout++;
    }
    return {
      'panic': panic,
      'http_5xx': http5xx,
      's3_err': s3Err,
      'stream_err': streamErr,
      'ytdlp_err': ytdlpErr,
      'proxy_err': proxyErr,
      'timeout': timeout,
    };
  }

  /// Копирует в буфер обмена ВЕСЬ лог сервера (до лимита кольцевого буфера),
  /// с учётом активного фильтра поиска.
  Future<void> _copyAllLogs() async {
    try {
      final q = _logSearchCtrl.text.trim();
      final resp = await _buildDio().get(
        '/admin/logs',
        queryParameters: {'limit': 400, if (q.isNotEmpty) 'q': q},
        options: _adminOptions(),
      );
      final data = _asMap(resp.data);
      final rawList = (data['lines'] ?? data['logs']) as List? ?? [];
      final list = rawList.map((e) => e.toString()).toList();
      if (list.isEmpty) {
        if (mounted) AppToast.show(context, 'Лог пуст — нечего копировать', type: AppToastType.info);
        return;
      }
      await Clipboard.setData(ClipboardData(text: list.join('\n')));
      if (mounted) {
        AppToast.show(context, 'Скопировано строк: ${list.length}', type: AppToastType.success);
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось скопировать лог');
    }
  }

  Future<void> _loadConfig() async {
    try {
      final resp = await _buildDio().get('/admin/config', options: _adminOptions());
      if (mounted) {
        setState(() => _configStatus = _asMap(resp.data));
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось загрузить статус конфигурации');
    }
    await _loadTransportConfig();
  }

  Future<void> _loadTransportConfig() async {
    try {
      final resp = await _buildDio().get('/admin/transport/config', options: _adminOptions());
      final data = _asMap(resp.data);
      final rawList = data['servers'];
      final lines = <String>[];
      if (rawList is List) {
        for (final item in rawList) {
          if (item is Map) {
            final name = (item['name'] ?? '').toString().trim();
            final link = (item['link'] ?? '').toString().trim();
            if (link.isEmpty) continue;
            lines.add(name.isNotEmpty ? '$name | $link' : link);
          }
        }
      }
      if (mounted) {
        setState(() {
          _transportEnabled = data['enabled'] == true;
          _transportVersion = (data['version'] is num) ? (data['version'] as num).toInt() : 0;
          _transportServersCtrl.text = lines.join('\n');
        });
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось загрузить настройки транспорта');
    }
  }

  Future<void> _saveTransportConfig() async {
    setState(() => _savingTransport = true);
    try {
      final servers = [];
      final rawLines = _transportServersCtrl.text.split(RegExp(r'\r?\n'));
      var idx = 1;
      for (final raw in rawLines) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        String name = 'Server $idx';
        String link = line;
        if (line.contains('|')) {
          final parts = line.split('|');
          name = parts.first.trim();
          link = parts.sublist(1).join('|').trim();
          if (name.isEmpty) name = 'Server $idx';
        }
        if (link.isEmpty) continue;
        servers.add({'id': 'srv-$idx', 'name': name, 'link': link});
        idx++;
      }
      final resp = await _buildDio().put(
        '/admin/transport/config',
        data: {'enabled': _transportEnabled, 'servers': servers},
        options: _adminOptions(),
      );
      final data = _asMap(resp.data);
      if (mounted) {
        setState(() {
          _transportEnabled = data['enabled'] == true;
          _transportVersion = (data['version'] is num) ? (data['version'] as num).toInt() : _transportVersion;
        });
        AppToast.show(context, 'Транспорт сохранён (v$_transportVersion)', type: AppToastType.success);
      }
    } on DioException catch (e) {
      if (mounted) AppToast.error(context, 'Ошибка сохранения: ${e.message ?? e.type.name}');
    } finally {
      if (mounted) setState(() => _savingTransport = false);
    }
  }

  Future<void> _saveConfig() async {
    setState(() => _savingConfig = true);
    try {
      final payload = <String, dynamic>{};
      if (_proxyCtrl.text.trim().isNotEmpty) {
        payload['stream_proxy_url'] = _proxyCtrl.text.trim();
      }
      if (_ytCookiesCtrl.text.trim().isNotEmpty) {
        payload['youtube_cookies'] = _ytCookiesCtrl.text.trim();
      }
      if (_geminiKeyCtrl.text.trim().isNotEmpty) {
        payload['GEMINI_API_KEY'] = _geminiKeyCtrl.text.trim();
      }
      if (_groqKeyCtrl.text.trim().isNotEmpty) {
        payload['GROQ_API_KEY'] = _groqKeyCtrl.text.trim();
      }
      if (_openRouterKeyCtrl.text.trim().isNotEmpty) {
        payload['OPENROUTER_API_KEY'] = _openRouterKeyCtrl.text.trim();
      }
      if (payload.isEmpty) {
        if (mounted) AppToast.show(context, 'Заполните хотя бы одно поле для сохранения', type: AppToastType.info);
        return;
      }
      await _buildDio().post('/admin/config', data: payload, options: _adminOptions());
      _proxyCtrl.clear();
      _ytCookiesCtrl.clear();
      _geminiKeyCtrl.clear();
      _groqKeyCtrl.clear();
      _openRouterKeyCtrl.clear();
      await _loadConfig();
      if (mounted) AppToast.show(context, 'Настройки применены без перезапуска', type: AppToastType.success);
    } on DioException catch (e) {
      final msg = _asMap(e.response?.data)['detail']?.toString() ?? 'Ошибка сохранения';
      if (mounted) AppToast.error(context, msg);
    } finally {
      if (mounted) setState(() => _savingConfig = false);
    }
  }

  Future<void> _clearProxy() async {
    try {
      await _buildDio().post(
        '/admin/config',
        data: {'stream_proxy_url': ''},
        options: _adminOptions(),
      );
      await _loadConfig();
      if (mounted) AppToast.show(context, 'Прокси отключён', type: AppToastType.success);
    } catch (_) {
      if (mounted) AppToast.error(context, 'Ошибка сброса прокси');
    }
  }

  Future<void> _clearYouTubeCookies() async {
    try {
      await _buildDio().post(
        '/admin/config',
        data: {'youtube_cookies': ''},
        options: _adminOptions(),
      );
      await _loadConfig();
      if (mounted) AppToast.show(context, 'YouTube Cookies очищены', type: AppToastType.success);
    } catch (_) {
      if (mounted) AppToast.error(context, 'Ошибка сброса cookies');
    }
  }

  Future<void> _loadCacheFiles() async {
    if (mounted) setState(() => _loadingCacheFiles = true);
    try {
      final resp = await _buildDio().get('/admin/cache/files', options: _adminOptions());
      final data = _asMap(resp.data);
      final files = (data['files'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (mounted) {
        setState(() {
          _cacheFiles = files;
          _loadingCacheFiles = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingCacheFiles = false);
    }
  }

  Future<void> _deleteCacheFile(String filename) async {
    try {
      await _buildDio().post(
        '/admin/cache/delete-file',
        data: {'filename': filename},
        options: _adminOptions(),
      );
      if (mounted) AppToast.show(context, 'Удалено: $filename', type: AppToastType.success);
      await Future.wait([_loadCacheFiles(), _loadMetrics(silent: true)]);
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось удалить файл');
    }
  }

  Future<void> _refreshFeeds() async {
    setState(() => _refreshingFeeds = true);
    try {
      await _buildDio().post('/admin/feeds/refresh', options: _adminOptions());
      if (mounted) AppToast.show(context, 'Обновление лент запущено в фоне', type: AppToastType.success);
    } catch (_) {
      if (mounted) AppToast.error(context, 'Не удалось запустить обновление лент');
    } finally {
      if (mounted) setState(() => _refreshingFeeds = false);
    }
  }

  Future<void> _downloadDbBackup() async {
    setState(() => _downloadingBackup = true);
    try {
      final opts = _adminOptions().copyWith(responseType: ResponseType.bytes);
      final resp = await _buildDio().get('/admin/db/backup', options: opts);
      final bytes = Uint8List.fromList(List<int>.from(resp.data as List));
      final ok = await triggerBytesDownload(bytes, 'musicmatch_backup.db');
      if (mounted) {
        if (ok) {
          AppToast.show(context, 'Бэкап БД скачан (${(bytes.length / 1024).toStringAsFixed(0)} KB)', type: AppToastType.success);
        } else {
          AppToast.show(context, 'Скачивание поддерживается в Web-версии', type: AppToastType.info);
        }
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'Ошибка выгрузки бэкапа БД');
    } finally {
      if (mounted) setState(() => _downloadingBackup = false);
    }
  }

  Future<void> _sendBroadcast() async {
    final text = _broadcastCtrl.text.trim();
    if (text.isEmpty) {
      AppToast.error(context, 'Введите текст рассылки');
      return;
    }
    if (!_broadcastInApp && !_broadcastTelegram) {
      AppToast.error(context, 'Выберите хотя бы один канал');
      return;
    }
    setState(() => _sendingBroadcast = true);
    try {
      final resp = await _buildDio().post(
        '/admin/broadcast',
        data: {
          'text': text,
          'in_app': _broadcastInApp,
          'telegram': _broadcastTelegram,
        },
        options: _adminOptions(),
      );
      final d = _asMap(resp.data);
      _broadcastCtrl.clear();
      if (mounted) {
        AppToast.show(
          context,
          'Отправлено: в чат ${d['in_app'] ?? 0}, в Telegram ${d['telegram'] ?? 0}',
          type: AppToastType.success,
        );
      }
    } on DioException catch (e) {
      final msg = _asMap(e.response?.data)['detail']?.toString() ?? 'Ошибка рассылки';
      if (mounted) AppToast.error(context, msg);
    } finally {
      if (mounted) setState(() => _sendingBroadcast = false);
    }
  }

  Future<void> _kickUser(Map<String, dynamic> user) async {
    final uid = user['id']?.toString() ?? '';
    final uname = user['username']?.toString() ?? uid;
    try {
      await _buildDio().post(
        '/admin/users/kick',
        data: {'user_id': uid},
        options: _adminOptions(),
      );
      if (mounted) AppToast.show(context, 'Сессии @$uname отключены', type: AppToastType.success);
      await _loadUsers();
    } catch (_) {
      if (mounted) AppToast.error(context, 'Ошибка отключения сессий');
    }
  }

  Future<void> _changeUserPassword(Map<String, dynamic> user) async {
    final uid = user['id']?.toString() ?? '';
    final uname = user['username']?.toString() ?? uid;
    final passCtrl = TextEditingController();
    bool? confirmed;
    String newPass = '';
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: context.surfaceColor,
          title: Text('Сменить пароль @$uname', style: TextStyle(color: context.textPrimary)),
          content: TextField(
            controller: passCtrl,
            obscureText: true,
            style: TextStyle(color: context.textPrimary),
            decoration: InputDecoration(
              labelText: 'Новый пароль (от 6 символов)',
              labelStyle: TextStyle(color: context.textSecondary),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00E5FF), foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      );
      newPass = passCtrl.text;
    } finally {
      passCtrl.dispose();
    }
    if (confirmed != true) return;
    if (newPass.length < 6) {
      if (mounted) AppToast.error(context, 'Пароль должен быть от 6 символов');
      return;
    }
    try {
      await _buildDio().post(
        '/admin/users/password',
        data: {'user_id': uid, 'new_password': newPass},
        options: _adminOptions(),
      );
      if (mounted) AppToast.show(context, 'Пароль для @$uname обновлён', type: AppToastType.success);
    } on DioException catch (e) {
      final msg = _asMap(e.response?.data)['detail']?.toString() ?? 'Ошибка смены пароля';
      if (mounted) AppToast.error(context, msg);
    }
  }

  Future<void> _deleteDbRow(Map<String, dynamic> row) async {
    final tbl = _selectedTable;
    if (tbl == null || _dbCols.isEmpty) return;
    final pkCol = _dbCols.first;
    final pkVal = row[pkCol]?.toString() ?? '';
    if (pkVal.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.surfaceColor,
        title: const Text('Удалить строку из БД?', style: TextStyle(color: Colors.redAccent)),
        content: Text(
          'Таблица: $tbl\n$pkCol = $pkVal',
          style: TextStyle(color: context.textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _buildDio().post(
        '/admin/db/delete-row',
        data: {'table': tbl, 'col': pkCol, 'val': pkVal},
        options: _adminOptions(),
      );
      if (mounted) AppToast.show(context, 'Строка удалена', type: AppToastType.success);
      await Future.wait([_loadTableRows(), _loadTables()]);
    } on DioException catch (e) {
      final msg = _asMap(e.response?.data)['detail']?.toString() ?? 'Ошибка удаления строки';
      if (mounted) AppToast.error(context, msg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    final tabsMeta = <(IconData icon, String label)>[
      (Icons.speed_rounded, 'Сервер'),
      (Icons.terminal_rounded, 'Логи'),
      (Icons.tune_rounded, 'Управление'),
      (Icons.people_alt_rounded, 'Юзеры'),
      (Icons.storage_rounded, 'Вся БД'),
      (Icons.code_rounded, 'Консоль'),
      (Icons.troubleshoot_rounded, 'Инспектор'),
      (Icons.people_alt_rounded, 'Онлайн'),
    ];

    Widget buildTabContent() {
      return TabBarView(
        controller: _tabCtrl,
        children: [
          _buildServerTab(),
          _buildLogsTab(),
          _buildControlTab(),
          _buildUsersTab(),
          _buildDatabaseTab(),
          _buildConsoleTab(),
          _buildInspectorTab(),
          _buildActiveTab(),
        ],
      );
    }

    Widget liveBadge() {
      final active = _logAutoRefresh;
      final color = active ? const Color(0xFF10B981) : const Color(0xFF00E5FF);
      return Container(
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              active ? 'LIVE 3s' : 'READY',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: color,
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: context.bgColor,
      appBar: AppBar(
        backgroundColor: context.bgColor.withValues(alpha: 0.92),
        elevation: 0,
        titleSpacing: isWide ? 20 : 8,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF00E5FF).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.4)),
              ),
              child: const Icon(Icons.admin_panel_settings_rounded, size: 18, color: Color(0xFF00E5FF)),
            ),
            const SizedBox(width: 10),
            Text(
              isWide ? 'MusicMatch · Command Center' : 'Админ-панель',
              style: TextStyle(
                color: context.textPrimary,
                fontWeight: FontWeight.w700,
                fontSize: isWide ? 18 : 16,
              ),
            ),
          ],
        ),
        actions: [
          if (_isAdmin) ...[
            liveBadge(),
            IconButton(
              tooltip: 'Обновить всё',
              icon: const Icon(Icons.refresh_rounded, color: Color(0xFF00E5FF)),
              onPressed: _loadAllAdminData,
            ),
            const SizedBox(width: 6),
          ],
        ],
        bottom: (_isAdmin && !isWide)
            ? TabBar(
                controller: _tabCtrl,
                isScrollable: true,
                indicatorColor: const Color(0xFF00E5FF),
                labelColor: const Color(0xFF00E5FF),
                unselectedLabelColor: context.textMuted,
                tabs: [
                  for (final t in tabsMeta) Tab(icon: Icon(t.$1, size: 18), text: t.$2),
                ],
              )
            : null,
      ),
      body: !_isAdmin
          ? _buildLockScreen()
          : isWide
              ? Container(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.85, -0.9),
                      radius: 1.4,
                      colors: [
                        const Color(0xFF00E5FF).withValues(alpha: 0.06),
                        context.bgColor,
                      ],
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 210,
                        margin: const EdgeInsets.fromLTRB(16, 12, 0, 16),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.035),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                        ),
                        child: Column(
                          children: [
                            const SizedBox(height: 14),
                            for (var i = 0; i < tabsMeta.length; i++)
                              AnimatedBuilder(
                                animation: _tabCtrl,
                                builder: (_, __) {
                                  final selected = _tabCtrl.index == i;
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => _tabCtrl.animateTo(i),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? const Color(0xFF00E5FF).withValues(alpha: 0.14)
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(12),
                                          border: Border.all(
                                            color: selected
                                                ? const Color(0xFF00E5FF).withValues(alpha: 0.45)
                                                : Colors.transparent,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              tabsMeta[i].$1,
                                              size: 19,
                                              color: selected ? const Color(0xFF00E5FF) : context.textMuted,
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              tabsMeta[i].$2,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                                color: selected ? const Color(0xFF00E5FF) : context.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            const Spacer(),
                            Divider(color: Colors.white.withValues(alpha: 0.08), height: 1),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  const Icon(Icons.dns_rounded, size: 15, color: Color(0xFF10B981)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Логи: ${_logs.length}',
                                      style: TextStyle(fontSize: 11.5, color: context.textMuted),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1600),
                            child: Container(
                              margin: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.025),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: buildTabContent(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : buildTabContent(),
    );
  }
  Widget _buildLockScreen() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: LiquidGlassContainer(
            borderRadius: 22,
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline_rounded, size: 48, color: Color(0xFF00E5FF)),
                const SizedBox(height: 12),
                Text(
                  'Доступ только для владельца',
                  style: TextStyle(color: context.textPrimary, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'Введите секретный ключ владельца (ADMIN_ACCESS_KEY из вашего Railway), чтобы открыть панель управления.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.textSecondary, fontSize: 12.5),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _keyCtrl,
                  obscureText: true,
                  style: TextStyle(color: context.textPrimary),
                  onSubmitted: (_) => _verifyKey(),
                  decoration: InputDecoration(
                    hintText: 'ADMIN_ACCESS_KEY',
                    hintStyle: TextStyle(color: context.textMuted),
                    filled: true,
                    fillColor: context.chipIdleBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                if (_accessError != null) ...[
                  const SizedBox(height: 10),
                  Text(_accessError!, style: TextStyle(color: Colors.redAccent, fontSize: 12)),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7C4DFF),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _verifyingKey ? null : _verifyKey,
                    icon: _verifyingKey
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: context.textPrimary),
                          )
                        : Icon(Icons.vpn_key_rounded),
                    label: const Text('Войти в админ-панель'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSensorsGrid() {
    if (_sensors.isEmpty) return const SizedBox.shrink();

    final tg = _asMap(_sensors['telegram']);
    final dc = _asMap(_sensors['discord']);
    final s3 = _asMap(_sensors['s3']);
    final ac = _asMap(_sensors['audio_cache']);
    final sq = _asMap(_sensors['sqlite']);
    final er = _asMap(_sensors['errors']);

    Widget card({
      required IconData icon,
      required String title,
      required String badge,
      required Color color,
      required List<String> lines,
    }) {
      return Container(
        width: 245,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: context.textPrimary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  l,
                  style: TextStyle(fontSize: 11.8, color: context.textSecondary, fontFamily: 'monospace'),
                ),
              ),
          ],
        ),
      );
    }

    final tgOn = tg['configured'] == true;
    final tgErr = (tg['log_errors'] ?? 0) as int;
    final dcOn = dc['configured'] == true;
    final dcErr = (dc['log_errors'] ?? 0) as int;
    final s3On = s3['configured'] == true;
    final s3Err = (s3['log_errors'] ?? 0) as int;
    final cacheMb = ((ac['size_mb'] ?? 0) as num).toStringAsFixed(1);
    final dbMb = ((sq['size_mb'] ?? 0) as num).toStringAsFixed(1);
    final errTotal = ((er['panic'] ?? 0) as int) + ((er['http_5xx'] ?? 0) as int) + ((er['timeout'] ?? 0) as int);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          card(
            icon: Icons.send_rounded,
            title: 'Telegram Bot',
            badge: !tgOn ? 'OFF' : (tgErr > 0 ? 'WARN' : 'OK'),
            color: !tgOn ? Colors.grey : (tgErr > 0 ? Colors.orangeAccent : const Color(0xFF10B981)),
            lines: [
              'Связей: ${tg['links'] ?? 0}',
              'Аудио-кэш: ${tg['audio_cached'] ?? 0}',
              'Событий: ${tg['log_events'] ?? 0} | Ошибок: $tgErr',
            ],
          ),
          card(
            icon: Icons.headset_mic_rounded,
            title: 'Discord Bot',
            badge: !dcOn ? 'OFF' : (dcErr > 0 ? 'WARN' : 'OK'),
            color: !dcOn ? Colors.grey : (dcErr > 0 ? Colors.orangeAccent : const Color(0xFF5865F2)),
            lines: [
              'Токен: ${dcOn ? "SET" : "NOT SET"}',
              'Связей: ${dc['links'] ?? 0}',
              'Событий: ${dc['log_events'] ?? 0} | Ошибок: $dcErr',
            ],
          ),
          card(
            icon: Icons.cloud_done_rounded,
            title: 'Backblaze B2 (S3)',
            badge: !s3On ? 'OFF' : (s3Err > 0 ? 'WARN' : 'OK'),
            color: !s3On ? Colors.grey : (s3Err > 0 ? Colors.orangeAccent : const Color(0xFF00E5FF)),
            lines: [
              'Бакет: ${s3['bucket'] ?? "-"}',
              'Событий: ${s3['log_events'] ?? 0}',
              'Ошибок S3: $s3Err',
            ],
          ),
          card(
            icon: Icons.folder_special_rounded,
            title: 'Аудио-кэш (диск)',
            badge: '${cacheMb} MB',
            color: const Color(0xFF00E5FF),
            lines: [
              'Файлов: ${ac['files'] ?? 0}',
              'Размер: $cacheMb МБ',
              'stream_cache: ${sq['stream_cache'] ?? 0}',
            ],
          ),
          card(
            icon: Icons.storage_rounded,
            title: 'SQLite БД',
            badge: '${dbMb} MB',
            color: const Color(0xFFC084FC),
            lines: [
              'Юзеров: ${sq['users'] ?? 0} | Плейлистов: ${sq['playlists'] ?? 0}',
              'Каталог: ${sq['track_catalog'] ?? 0}',
              'Тексты на мод.: ${sq['lyrics_submissions'] ?? 0}',
            ],
          ),
          card(
            icon: Icons.monitor_heart_rounded,
            title: 'Стабильность',
            badge: errTotal > 0 ? 'ERR $errTotal' : 'CLEAN',
            color: errTotal > 0 ? Colors.redAccent : const Color(0xFF10B981),
            lines: [
              'PANIC: ${er['panic'] ?? 0} | 5xx: ${er['http_5xx'] ?? 0}',
              'Timeout: ${er['timeout'] ?? 0} | yt-dlp: ${er['ytdlp_err'] ?? 0}',
              'Proxy err: ${er['proxy_err'] ?? 0} | Буфер: ${er['log_buffer'] ?? 0}',
            ],
          ),
        ],
      ),
    );
  }
  Widget _buildServerTab() {
    final m = _metrics;
    if (_loadingMetrics && m == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (m == null) {
      final err = _metricsError;
      final isAuthErr = err != null && (err.contains('401') || err.contains('403'));
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, color: context.textMuted, size: 36),
              const SizedBox(height: 10),
              Text(
                err ?? 'Нет данных',
                style: TextStyle(color: context.textSecondary, fontSize: 13.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _loadAllAdminData,
                    icon: Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Повторить'),
                  ),
                  if (isAuthErr)
                    TextButton.icon(
                      onPressed: () {
                        _saveAdminKey('');
                        setState(() {
                          _isAdmin = false;
                          _metricsError = null;
                          _accessError = 'Введите актуальный ключ владельца';
                        });
                      },
                      icon: Icon(Icons.vpn_key_rounded, size: 16),
                      label: const Text('Ввести ключ заново'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final go = _asMap(m['go']);
    final sys = _asMap(m['system']);
    final st = _asMap(m['storage']);
    final rt = _asMap(m['realtime']);
    final counts = _asMap(m['counts']);
    final proxy = _asMap(m['proxy']);
    final proxyConfigured = proxy['configured'] == true;
    final proxyBotBlocked = proxy['youtube_bot_blocked'] == true;

    final uptimeSec = (m['uptime_seconds'] as num?)?.toInt() ?? 0;
    final uptimeStr = '${uptimeSec ~/ 3600}ч ${(uptimeSec % 3600) ~/ 60}м ${uptimeSec % 60}с';

    return RefreshIndicator(
      onRefresh: () async { await Future.wait([_loadMetrics(), _loadSensors()]); },
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Аптайм: $uptimeStr • Go ${go['version'] ?? ''}',
                style: TextStyle(color: context.textSecondary, fontSize: 12),
              ),
              Row(
                children: [
                  Text('Авто (5с)', style: TextStyle(color: context.textSecondary, fontSize: 12)),
                  Switch(
                    value: _autoRefresh,
                    activeColor: const Color(0xFF00E5FF),
                    onChanged: (v) => setState(() => _autoRefresh = v),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _metricCard(
                'Онлайн сейчас',
                '${rt['online_users'] ?? 0} юзеров',
                'WS соединений: ${rt['ws_connections'] ?? 0}',
                Icons.wifi_tethering_rounded,
                const Color(0xFF00E5FF),
              ),
              _metricCard(
                'Нагрузка CPU',
                'Load ${(sys['load_1m'] ?? 0).toStringAsFixed(2)}',
                '5m: ${(sys['load_5m'] ?? 0).toStringAsFixed(2)} • Ядра: ${go['num_cpu'] ?? 0} • Горутины: ${go['goroutines'] ?? 0}',
                Icons.memory_rounded,
                const Color(0xFF7C4DFF),
              ),
              _metricCard(
                'Память (RAM)',
                'Go ${(go['alloc_mb'] ?? 0).toStringAsFixed(1)} MB',
                'Sys: ${(go['sys_mb'] ?? 0).toStringAsFixed(1)} MB • Хост: ${(sys['ram_used_mb'] ?? 0).toStringAsFixed(0)}/${(sys['ram_total_mb'] ?? 0).toStringAsFixed(0)} MB',
                Icons.developer_board_rounded,
                const Color(0xFF10B981),
              ),
              _metricCard(
                'Том /app/data',
                '${(st['disk_used_mb'] ?? 0).toStringAsFixed(0)} / ${(st['disk_total_mb'] ?? 0).toStringAsFixed(0)} MB',
                'Свободно: ${(st['disk_free_mb'] ?? 0).toStringAsFixed(0)} MB • БД: ${(st['db_size_mb'] ?? 0).toStringAsFixed(2)} MB',
                Icons.sd_storage_rounded,
                const Color(0xFFFF9800),
              ),
              _metricCard(
                'Аудио-кэш',
                '${st['audio_cache_files'] ?? 0} файлов',
                '${(st['audio_cache_mb'] ?? 0).toStringAsFixed(1)} / ${(st['audio_limit_mb'] ?? 190).toStringAsFixed(0)} MB',
                Icons.library_music_rounded,
                const Color(0xFFFF4D9D),
              ),
              _metricCard(
                'Каталог треков',
                '${rt['catalog_total'] ?? 0} треков',
                'Локально в кэше: ${rt['catalog_cached'] ?? 0}',
                Icons.music_note_rounded,
                const Color(0xFF60A5FA),
              ),
              _metricCard(
                'Прокси YouTube',
                proxyConfigured ? '${proxy['active'] ?? 0} актив' : 'не настроены',
                'Пул: ${proxy['harvested_count'] ?? 0} • Пауза: ${proxy['cooldown'] ?? 0} • Мертвы: ${proxy['dead'] ?? 0}${proxyBotBlocked ? ' • АНТИ-БОТ' : ''}',
                Icons.vpn_lock_rounded,
                proxyBotBlocked ? const Color(0xFFEF4444) : const Color(0xFF22D3EE),
              ),
            ],
          ),
          _buildSensorsGrid(),
          const SizedBox(height: 16),
          LiquidGlassContainer(
            borderRadius: 18,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Сводка всей базы данных',
                      style: TextStyle(color: context.textPrimary, fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    TextButton.icon(
                      onPressed: _cleanupCache,
                      icon: Icon(Icons.cleaning_services_rounded, size: 16, color: Color(0xFF00E5FF)),
                      label: const Text('Очистить кэш', style: TextStyle(color: Color(0xFF00E5FF), fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF00E5FF),
                        side: BorderSide(color: Color(0xFF00E5FF)),
                      ),
                      onPressed: _refreshingFeeds ? null : _refreshFeeds,
                      icon: Icon(Icons.dynamic_feed_rounded, size: 16),
                      label: Text(_refreshingFeeds ? 'Запуск...' : 'Обновить ленты', style: TextStyle(fontSize: 12)),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF10B981),
                        side: BorderSide(color: Color(0xFF10B981)),
                      ),
                      onPressed: _downloadingBackup ? null : _downloadDbBackup,
                      icon: Icon(Icons.download_rounded, size: 16),
                      label: Text(_downloadingBackup ? 'Выгрузка...' : 'Скачать бэкап БД', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: counts.entries
                      .map((e) => Chip(
                            backgroundColor: context.chipIdleBg,
                            label: Text(
                              '${e.key}: ${e.value}',
                              style: TextStyle(color: context.textPrimary, fontSize: 12),
                            ),
                          ))
                      .toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          LiquidGlassContainer(
            borderRadius: 18,
            padding: const EdgeInsets.all(10),
            child: ExpansionTile(
              iconColor: const Color(0xFF00E5FF),
              collapsedIconColor: context.textMuted,
              title: Row(
                children: [
                  Icon(Icons.audio_file_rounded, color: Color(0xFFFF4D9D), size: 18),
                  const SizedBox(width: 8),
                  Text(
                    'Файлы аудио-кэша (${_cacheFiles.length})',
                    style: TextStyle(color: context.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              children: [
                if (_loadingCacheFiles)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(),
                  )
                else if (_cacheFiles.isEmpty)
                  Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Кэш пуст', style: TextStyle(color: context.textMuted, fontSize: 12)),
                  )
                else
                  ..._cacheFiles.take(60).map((f) {
                    final fname = f['name']?.toString() ?? '';
                    final mb = (f['size_mb'] as num?)?.toDouble() ?? 0;
                    return ListTile(
                      dense: true,
                      title: Text(fname, style: TextStyle(color: context.textPrimary, fontSize: 12)),
                      subtitle: Text('${mb.toStringAsFixed(2)} MB • ${f['mod_time'] ?? ''}',
                          style: TextStyle(color: context.textMuted, fontSize: 11)),
                      trailing: IconButton(
                        tooltip: 'Удалить файл',
                        icon: Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                        onPressed: () => _deleteCacheFile(fname),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricCard(String title, String value, String sub, IconData icon, Color color) {
    return SizedBox(
      width: 280,
      child: LiquidGlassContainer(
        borderRadius: 16,
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: context.textMuted, fontSize: 11)),
                  const SizedBox(height: 2),
                  Text(value, style: TextStyle(color: context.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  Text(sub, style: TextStyle(color: context.textSecondary, fontSize: 11)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLogsTab() {
    const quickFilters = <List<String>>[
      ['Все', ''],
      ['Stream', '[Stream]'],
      ['yt-dlp', 'yt-dlp'],
      ['S3 Cache', '[S3 Cache]'],
      ['HTTP', '[HTTP]'],
      ['Ошибки', 'ERROR'],
      ['PANIC', '[PANIC]'],
      ['Telegram', '[Telegram]'],
      ['Proxy', 'Proxy'],
    ];

    void toggleAutoRefresh() {
      setState(() => _logAutoRefresh = !_logAutoRefresh);
      _logAutoTimer?.cancel();
      if (_logAutoRefresh) {
        _logAutoTimer = Timer.periodic(const Duration(seconds: 3), (_) {
          if (mounted) _loadLogs();
        });
      }
    }

    Future<void> clearLogs() async {
      try {
        await _buildDio().delete('/admin/logs', options: _adminOptions());
        if (!mounted) return;
        setState(() {
          _logs = [];
          _logStats = const {};
        });
        AppToast.success(context, 'Логи очищены');
      } catch (_) {
        if (mounted) AppToast.error(context, 'Не удалось очистить логи');
      }
    }

    Color lineColor(String line) {
      final low = line.toLowerCase();
      if (low.contains('panic') ||
          low.contains('error') ||
          low.contains('ошибка') ||
          low.contains('timeout') ||
          low.contains(' -> 5') ||
          low.contains(' -> 403') ||
          low.contains(' -> 410')) {
        return Colors.redAccent;
      }
      if (low.contains('warn')) return Colors.orangeAccent;
      if (line.contains('[S3 Cache]')) return const Color(0xFF10B981);
      if (line.contains('[Stream]') || low.contains('yt-dlp')) return const Color(0xFF00E5FF);
      if (line.contains('[Telegram]') || line.contains('[Admin]')) return const Color(0xFFC084FC);
      return context.textSecondary;
    }

    Widget statPill(String label, String key, Color color) {
      final val = _logStats[key] ?? 0;
      return Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: val > 0 ? 0.18 : 0.06),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: val > 0 ? 0.6 : 0.2)),
        ),
        child: Text(
          '$label: $val',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: val > 0 ? color : context.textMuted),
        ),
      );
    }

    final currentQuery = _logSearchCtrl.text.trim();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _logSearchCtrl,
                  style: TextStyle(color: context.textPrimary, fontSize: 13),
                  onSubmitted: (_) => _loadLogs(),
                  decoration: InputDecoration(
                    hintText: 'Поиск по videoID, [Stream], [S3 Cache], ERROR...',
                    hintStyle: TextStyle(color: context.textMuted),
                    prefixIcon: Icon(Icons.search, color: context.textMuted, size: 18),
                    filled: true,
                    fillColor: context.chipIdleBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              IconButton(
                tooltip: _logAutoRefresh ? 'Автообновление ВКЛ (3с)' : 'Автообновление ВЫКЛ',
                icon: Icon(
                  _logAutoRefresh ? Icons.pause_circle_filled_rounded : Icons.play_circle_outline_rounded,
                  color: _logAutoRefresh ? const Color(0xFF00E5FF) : context.textMuted,
                ),
                onPressed: toggleAutoRefresh,
              ),
              IconButton(
                tooltip: 'Очистить логи',
                icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent),
                onPressed: clearLogs,
              ),
              IconButton(
                tooltip: 'Копировать весь лог',
                icon: const Icon(Icons.copy_all_rounded, color: Color(0xFF10B981)),
                onPressed: _copyAllLogs,
              ),
              IconButton(
                tooltip: 'Обновить логи',
                icon: const Icon(Icons.refresh_rounded, color: Color(0xFF00E5FF)),
                onPressed: () => _loadLogs(),
              ),
            ],
          ),
        ),
        if (_logStats.isNotEmpty)
          SizedBox(
            height: 28,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              children: [
                statPill('PANIC', 'panic', Colors.redAccent),
                statPill('5xx', 'http_5xx', Colors.redAccent),
                statPill('S3 err', 's3_err', Colors.orangeAccent),
                statPill('Stream', 'stream_err', Colors.orangeAccent),
                statPill('yt-dlp', 'ytdlp_err', Colors.orangeAccent),
                statPill('Proxy', 'proxy_err', Colors.amberAccent),
                statPill('Timeout', 'timeout', Colors.redAccent),
              ],
            ),
          ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: quickFilters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final label = quickFilters[i][0];
              final query = quickFilters[i][1];
              final selected = currentQuery.toLowerCase() == query.toLowerCase();
              return ChoiceChip(
                label: Text(label, style: const TextStyle(fontSize: 11.5)),
                selected: selected,
                selectedColor: const Color(0xFF00E5FF).withValues(alpha: 0.22),
                backgroundColor: context.chipIdleBg,
                side: BorderSide(color: selected ? const Color(0xFF00E5FF) : Colors.transparent),
                labelStyle: TextStyle(color: selected ? const Color(0xFF00E5FF) : context.textSecondary),
                onSelected: (_) {
                  setState(() => _logSearchCtrl.text = query);
                  _loadLogs();
                },
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: _loadingLogs && _logs.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _logs.isEmpty
                  ? Center(child: Text('Логов пока нет', style: TextStyle(color: context.textMuted)))
                  : Container(
                      margin: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF070B14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.16)),
                      ),
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        itemCount: _logs.length,
                        itemBuilder: (_, idx) {
                          final realIdx = _logs.length - 1 - idx;
                          final line = _logs[realIdx];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 40,
                                  child: Text(
                                    '${realIdx + 1}'.padLeft(4, '0'),
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                      color: Colors.white.withValues(alpha: 0.28),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: SelectableText(
                                    line,
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11.8,
                                      height: 1.35,
                                      color: lineColor(line),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
  Widget _buildConsoleTab() {
    const quickCmds = ['help', 'stats', 'db tables', 'logs tail 30', 'env'];

    Future<void> runCmd([String? override]) async {
      final cmd = (override ?? _consoleCtrl.text).trim();
      if (cmd.isEmpty || _consoleBusy) return;
      if (override == null) _consoleCtrl.clear();
      setState(() {
        _consoleBusy = true;
        _consoleHistory.add('> $cmd');
      });
      try {
        final resp = await _buildDio().post(
          '/admin/console',
          data: {'command': cmd},
          options: _adminOptions(),
        );
        final data = _asMap(resp.data);
        final out = data['output']?.toString() ?? '';
        if (mounted) {
          setState(() {
            if (out.isNotEmpty) _consoleHistory.add(out);
          });
        }
      } on DioException catch (e) {
        final detail = _asMap(e.response?.data)['detail']?.toString() ?? e.message ?? 'Ошибка запроса';
        if (mounted) setState(() => _consoleHistory.add('[ERROR] $detail'));
      } finally {
        if (mounted) setState(() => _consoleBusy = false);
      }
    }

    return Column(
      children: [
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            itemCount: quickCmds.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              if (i == quickCmds.length) {
                return ActionChip(
                  label: const Text('Очистить', style: TextStyle(fontSize: 11.5, color: Colors.redAccent)),
                  backgroundColor: context.chipIdleBg,
                  onPressed: () => setState(_consoleHistory.clear),
                );
              }
              final c = quickCmds[i];
              return ActionChip(
                label: Text(c, style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace')),
                backgroundColor: context.chipIdleBg,
                onPressed: () => runCmd(c),
              );
            },
          ),
        ),
        Expanded(
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF070B14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.18)),
            ),
            child: _consoleHistory.isEmpty
                ? const Text(
                    'MusicMatch Admin Console — введи help для списка команд.',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: Colors.white38),
                  )
                : ListView.builder(
                    itemCount: _consoleHistory.length,
                    itemBuilder: (_, idx) {
                      final entry = _consoleHistory[idx];
                      final isCmd = entry.startsWith('> ');
                      final isErr = entry.startsWith('[ERROR]');
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SelectableText(
                          entry,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.38,
                            fontWeight: isCmd ? FontWeight.w700 : FontWeight.normal,
                            color: isErr
                                ? Colors.redAccent
                                : isCmd
                                    ? const Color(0xFF00E5FF)
                                    : const Color(0xFFD1D5DB),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _consoleCtrl,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontFamily: 'monospace',
                    fontSize: 13,
                  ),
                  onSubmitted: (_) => runCmd(),
                  decoration: InputDecoration(
                    hintText: 'cache info OWDcn7hl16A  |  db tables  |  help',
                    hintStyle: TextStyle(color: context.textMuted, fontFamily: 'monospace', fontSize: 12),
                    prefixIcon: const Icon(Icons.chevron_right_rounded, color: Color(0xFF00E5FF)),
                    filled: true,
                    fillColor: context.chipIdleBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _consoleBusy ? null : () => runCmd(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00E5FF),
                  foregroundColor: const Color(0xFF070B14),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: _consoleBusy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.send_rounded, size: 18),
              ),
            ],
          ),
        ),
      ],
    );
  }
  Widget _buildInspectorTab() {
    Future<void> runInspect() async {
      final id = _inspectCtrl.text.trim();
      if (id.isEmpty) return;
      try {
        final resp = await _buildDio().get('/admin/track', queryParameters: {'id': id}, options: _adminOptions());
        if (mounted) setState(() => _inspectData = _asMap(resp.data));
      } catch (_) {
        if (mounted) AppToast.error(context, 'Ошибка проверки трека');
      }
    }

    Future<void> checkIntegrity() async {
      try {
        final resp = await _buildDio().get('/admin/db/integrity', options: _adminOptions());
        if (mounted) setState(() => _integrityData = _asMap(resp.data));
      } catch (_) {
        if (mounted) AppToast.error(context, 'Ошибка проверки БД');
      }
    }

    Future<void> loadHistory() async {
      try {
        final resp = await _buildDio().get('/admin/metrics/history', options: _adminOptions());
        final pts = (_asMap(resp.data)['points'] as List?) ?? [];
        if (mounted) setState(() => _historyPoints = pts);
      } catch (_) {
        if (mounted) AppToast.error(context, 'Не удалось загрузить тренды метрик');
      }
    }

    Future<void> loadPersisted() async {
      try {
        final resp = await _buildDio().get('/admin/logs/persisted', options: _adminOptions());
        final raw = (_asMap(resp.data)['lines'] as List?) ?? [];
        if (mounted) setState(() => _persistedLogs = raw.map((e) => e.toString()).toList());
      } catch (_) {
        if (mounted) AppToast.error(context, 'Не удалось загрузить last_logs.txt');
      }
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _inspectCtrl,
                style: TextStyle(color: context.textPrimary, fontFamily: 'monospace', fontSize: 13),
                onSubmitted: (_) => runInspect(),
                decoration: InputDecoration(
                  hintText: 'videoID (например: OWDcn7hl16A)',
                  hintStyle: TextStyle(color: context.textMuted, fontFamily: 'monospace', fontSize: 12),
                  prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF00E5FF)),
                  filled: true,
                  fillColor: context.chipIdleBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              onPressed: runInspect,
              icon: const Icon(Icons.troubleshoot_rounded, size: 17),
              label: const Text('Проверить'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: checkIntegrity,
              icon: const Icon(Icons.health_and_safety_rounded, size: 16),
              label: const Text('Целостность БД'),
            ),
            OutlinedButton.icon(
              onPressed: loadHistory,
              icon: const Icon(Icons.show_chart_rounded, size: 16),
              label: const Text('Тренды (2ч)'),
            ),
            OutlinedButton.icon(
              onPressed: loadPersisted,
              icon: const Icon(Icons.history_rounded, size: 16),
              label: const Text('last_logs.txt'),
            ),
          ],
        ),
        if (_inspectData.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF070B14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.2)),
            ),
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(_inspectData),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: Color(0xFFD1D5DB)),
            ),
          ),
        ],
        if (_integrityData.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
            ),
            child: SelectableText(
              'PRAGMA integrity_check: ${_integrityData['integrity']}\n'
              'Файлов на диске: ${_integrityData['disk_files']} | Записей stream_cache: ${_integrityData['stream_cache_rows']}\n'
              'Осиротевших файлов: ${_integrityData['orphan_files']} | Осиротевших записей: ${_integrityData['orphan_rows']}',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: Color(0xFF10B981)),
            ),
          ),
        ],
        if (_historyPoints.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF070B14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFC084FC).withValues(alpha: 0.3)),
            ),
            child: SelectableText(
              _historyPoints.reversed.take(15).map((e) {
                final m = _asMap(e);
                return '${m['ts']}  RAM:${((m['alloc_mb'] ?? 0) as num).toStringAsFixed(1)}MB  GR:${m['goroutines']}  5xx:${m['http_5xx']}  S3:${m['s3_err']}  P:${m['panics']}';
              }).join('\n'),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: Color(0xFFC084FC)),
            ),
          ),
        ],
        if (_persistedLogs.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF070B14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.3)),
            ),
            child: SelectableText(
              _persistedLogs.reversed.take(40).join('\n'),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.orangeAccent),
            ),
          ),
        ],
      ],
    );
  }
  Widget _buildActiveTab() {
    Future<void> loadActive() async {
      try {
        final resp = await _buildDio().get('/admin/active', options: _adminOptions());
        final m = _asMap(resp.data);
        if (mounted) {
          setState(() {
            _activeUsers = (m['users'] as List?) ?? [];
            _activeCounts = _asMap(m['counts']);
          });
        }
      } catch (_) {
        if (mounted) AppToast.error(context, 'Не удалось обновить список онлайн-пользователей');
      }
    }

    Color srcColor(String src) {
      switch (src) {
        case 'telegram':
          return const Color(0xFF2AABEE);
        case 'discord':
          return const Color(0xFF5865F2);
        default:
          return const Color(0xFF00E5FF);
      }
    }

    String srcLabel(String src) {
      switch (src) {
        case 'telegram':
          return 'TELEGRAM BOT';
        case 'discord':
          return 'DISCORD BOT';
        default:
          return 'APP / WEB';
      }
    }

    final filtered = _activeUsers.where((e) {
      final m = _asMap(e);
      if (_activeFilter == 'all') return true;
      return m['source']?.toString() == _activeFilter;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final entry in [
                      ('all', 'Все (${_activeCounts['all'] ?? 0})', Colors.white70),
                      ('app', 'App/Web (${_activeCounts['app'] ?? 0})', const Color(0xFF00E5FF)),
                      ('telegram', 'Telegram (${_activeCounts['telegram'] ?? 0})', const Color(0xFF2AABEE)),
                      ('discord', 'Discord (${_activeCounts['discord'] ?? 0})', const Color(0xFF5865F2)),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2, style: const TextStyle(fontSize: 12)),
                        selected: _activeFilter == entry.$1,
                        selectedColor: entry.$3.withValues(alpha: 0.22),
                        onSelected: (_) => setState(() => _activeFilter = entry.$1),
                      ),
                  ],
                ),
              ),
              IconButton(
                onPressed: loadActive,
                tooltip: 'Обновить онлайн',
                icon: const Icon(Icons.refresh_rounded, color: Color(0xFF00E5FF)),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Нет активных пользователей за последние 15 минут', style: TextStyle(color: Colors.white54)),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: loadActive,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Обновить'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final u = _asMap(filtered[i]);
                    final src = u['source']?.toString() ?? 'app';
                    final col = srcColor(src);
                    final idle = (u['idle_seconds'] as num?)?.toInt() ?? 0;
                    final title = (u['display_name']?.toString().isNotEmpty == true)
                        ? u['display_name'].toString()
                        : (u['username']?.toString().isNotEmpty == true
                            ? u['username'].toString()
                            : (u['label']?.toString().isNotEmpty == true ? u['label'].toString() : u['user_id']?.toString() ?? u['external_id']?.toString() ?? 'User'));

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: col.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: col.withValues(alpha: 0.45)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: col.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(srcLabel(src), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: col)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  title,
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: context.textPrimary),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text('${idle}s назад', style: TextStyle(fontSize: 11.5, color: context.textSecondary, fontFamily: 'monospace')),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            'ID: ${u['user_id'] ?? '-'}  |  @${u['username'] ?? '-'}  |  Email: ${u['email'] ?? '-'} (verified: ${u['email_verified'] ?? false})\n'
                            'Действие: ${u['action'] ?? '-'}  |  Запросов: ${u['hits'] ?? 0}  |  IP: ${u['ip'] ?? '-'}\n'
                            'TG: ${u['telegram_id'] ?? '-'}  |  DS: ${u['discord_id'] ?? '-'}  |  Бан: ${u['is_banned'] ?? false}  |  Прослушано: ${u['listening_seconds'] ?? 0}s',
                            style: TextStyle(fontSize: 11.5, height: 1.4, color: context.textSecondary, fontFamily: 'monospace'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
  Widget _buildControlTab() {
    Widget statusBadge(String label, String key) {
      final isSet = _configStatus['${key}_configured'] == true;
      final preview = _configStatus['${key}_preview']?.toString() ?? '';
      final count = key == 'stream_proxy' ? (_configStatus['stream_proxy_count'] as num?)?.toInt() ?? 0 : 0;
      final active = key == 'stream_proxy' ? (_configStatus['stream_proxy_active'] as num?)?.toInt() ?? count : 0;
      final cooldown = key == 'stream_proxy' ? (_configStatus['stream_proxy_cooldown'] as num?)?.toInt() ?? 0 : 0;
      final raceMax = key == 'stream_proxy' ? (_configStatus['stream_proxy_race_max'] as num?)?.toInt() ?? 0 : 0;
      final hedgeMs = key == 'stream_proxy' ? (_configStatus['stream_proxy_hedge_ms'] as num?)?.toInt() ?? 0 : 0;
      String displayLabel = label;
      if (key == 'stream_proxy' && count > 0) {
        displayLabel = cooldown > 0 ? '$label ($active актив, $cooldown пауза)' : '$label ($count шт.)';
        if (raceMax > 0) {
          displayLabel = '$displayLabel • гонка×$raceMax/$hedgeMs мс';
        }
      }
      return Chip(
        backgroundColor: isSet ? const Color(0xFF10B981).withValues(alpha: 0.18) : context.chipIdleBg,
        label: Text(
          isSet ? '$displayLabel: $preview' : '$label: не задан',
          style: TextStyle(color: isSet ? const Color(0xFF10B981) : context.textMuted, fontSize: 11.5),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        LiquidGlassContainer(
          borderRadius: 18,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Прокси и ключи ИИ (без перезапуска)',
                style: TextStyle(color: context.textPrimary, fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  statusBadge('Proxy', 'stream_proxy'),
                  Chip(
                    backgroundColor: _configStatus['youtube_cookies_configured'] == true
                        ? const Color(0xFF10B981).withValues(alpha: 0.18)
                        : context.chipIdleBg,
                    label: Text(
                      _configStatus['youtube_cookies_configured'] == true
                          ? 'YT Cookies: ${_configStatus['youtube_cookies_lines'] ?? 0} строк'
                          : 'YT Cookies: не заданы',
                      style: TextStyle(
                        color: _configStatus['youtube_cookies_configured'] == true
                            ? const Color(0xFF10B981)
                            : context.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                  statusBadge('Gemini', 'gemini'),
                  statusBadge('Groq', 'groq'),
                  statusBadge('OpenRouter', 'openrouter'),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.hoverBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Единый транспорт (серверы VPN) — v$_transportVersion',
                      style: TextStyle(color: context.textPrimary, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        _transportEnabled ? 'Включено для клиентов' : 'Выключено для клиентов',
                        style: TextStyle(color: context.textPrimary, fontSize: 12.5),
                      ),
                      value: _transportEnabled,
                      onChanged: (v) => setState(() => _transportEnabled = v),
                    ),
                    TextField(
                      controller: _transportServersCtrl,
                      minLines: 3,
                      maxLines: 6,
                      style: TextStyle(color: context.textPrimary, fontSize: 12),
                      decoration: InputDecoration(
                        labelText: 'Список серверов (по одному на строку: Имя | vless://...)',
                        hintText: 'Germany #1 | vless://...\nNetherlands #1 | ss://...',
                        hintStyle: TextStyle(color: context.borderStrong, fontSize: 11.5),
                        labelStyle: TextStyle(color: context.textSecondary, fontSize: 12),
                        filled: true,
                        fillColor: context.hoverBg,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: ElevatedButton.icon(
                        onPressed: _savingTransport ? null : _saveTransportConfig,
                        icon: const Icon(Icons.send_rounded, size: 16),
                        label: Text(_savingTransport ? 'Сохранение...' : 'Сохранить и разослать'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _proxyCtrl,
                minLines: 2,
                maxLines: 5,
                style: TextStyle(color: context.textPrimary, fontSize: 12.5),
                decoration: InputDecoration(
                  labelText: 'STREAM_PROXY_URL (можно несколько — каждый с новой строки или через запятую)',
                  hintText: 'http://user:pass@ip1:port\nhttp://user:pass@ip2:port',
                  hintStyle: TextStyle(color: context.borderStrong, fontSize: 11.5),
                  labelStyle: TextStyle(color: context.textSecondary, fontSize: 12),
                  filled: true,
                  fillColor: context.hoverBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _ytCookiesCtrl,
                minLines: 2,
                maxLines: 5,
                style: TextStyle(color: context.textPrimary, fontSize: 12),
                decoration: InputDecoration(
                  labelText: 'YOUTUBE_COOKIES (вставьте содержимое cookies.txt от запасного аккаунта)',
                  hintText: '# Netscape HTTP Cookie File\n.youtube.com\tTRUE\t/\tTRUE\t...',
                  hintStyle: TextStyle(color: context.borderStrong, fontSize: 11),
                  labelStyle: TextStyle(color: context.textSecondary, fontSize: 12),
                  filled: true,
                  fillColor: context.hoverBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _geminiKeyCtrl,
                obscureText: true,
                style: TextStyle(color: context.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'GEMINI_API_KEY',
                  labelStyle: TextStyle(color: context.textSecondary, fontSize: 12),
                  filled: true,
                  fillColor: context.hoverBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _groqKeyCtrl,
                obscureText: true,
                style: TextStyle(color: context.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'GROQ_API_KEY',
                  labelStyle: TextStyle(color: context.textSecondary, fontSize: 12),
                  filled: true,
                  fillColor: context.hoverBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _openRouterKeyCtrl,
                obscureText: true,
                style: TextStyle(color: context.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'OPENROUTER_API_KEY',
                  labelStyle: TextStyle(color: context.textSecondary, fontSize: 12),
                  filled: true,
                  fillColor: context.hoverBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00E5FF),
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _savingConfig ? null : _saveConfig,
                    icon: Icon(Icons.save_rounded, size: 16),
                    label: Text(_savingConfig ? 'Сохранение...' : 'Применить'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.orangeAccent,
                      side: BorderSide(color: Colors.orangeAccent),
                    ),
                    onPressed: _clearProxy,
                    child: const Text('Сбросить прокси', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      side: BorderSide(color: Colors.redAccent),
                    ),
                    onPressed: _clearYouTubeCookies,
                    child: const Text('Сбросить cookies', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        LiquidGlassContainer(
          borderRadius: 18,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Системная рассылка всем пользователям',
                style: TextStyle(color: context.textPrimary, fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _broadcastCtrl,
                maxLines: 3,
                style: TextStyle(color: context.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Текст объявления от владельца...',
                  hintStyle: TextStyle(color: context.textMuted),
                  filled: true,
                  fillColor: context.hoverBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                children: [
                  FilterChip(
                    selected: _broadcastInApp,
                    selectedColor: const Color(0xFF7C4DFF),
                    backgroundColor: context.chipIdleBg,
                    label: Text('В чат приложения', style: TextStyle(color: context.textPrimary, fontSize: 12)),
                    onSelected: (v) => setState(() => _broadcastInApp = v),
                  ),
                  FilterChip(
                    selected: _broadcastTelegram,
                    selectedColor: const Color(0xFF00E5FF),
                    backgroundColor: context.chipIdleBg,
                    label: Text(
                      'В Telegram-бота',
                      style: TextStyle(color: _broadcastTelegram ? Colors.black : Colors.white, fontSize: 12),
                    ),
                    onSelected: (v) => setState(() => _broadcastTelegram = v),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7C4DFF),
                  foregroundColor: Colors.white,
                ),
                onPressed: _sendingBroadcast ? null : _sendBroadcast,
                icon: Icon(Icons.campaign_rounded, size: 18),
                label: Text(_sendingBroadcast ? 'Отправка...' : 'Отправить рассылку'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUsersTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _userSearchCtrl,
                  style: TextStyle(color: context.textPrimary),
                  onSubmitted: (_) => _loadUsers(),
                  decoration: InputDecoration(
                    hintText: 'Поиск по нику, email или ID...',
                    hintStyle: TextStyle(color: context.textMuted),
                    prefixIcon: Icon(Icons.search, color: context.textMuted),
                    filled: true,
                    fillColor: context.chipIdleBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(Icons.refresh_rounded, color: Color(0xFF00E5FF)),
                onPressed: _loadUsers,
              ),
            ],
          ),
        ),
        Expanded(
          child: _loadingUsers
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: _users.length,
                  itemBuilder: (ctx, idx) {
                    final u = _users[idx];
                    final isBanned = u['is_banned'] == true;
                    final isOnline = u['is_online'] == true;
                    final isSelf = u['is_self'] == true;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: LiquidGlassContainer(
                        borderRadius: 16,
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '@${u['username'] ?? ''} (${u['display_name'] ?? ''})',
                                    style: TextStyle(
                                      color: context.textPrimary,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                if (isOnline)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Text('ONLINE', style: TextStyle(color: Color(0xFF10B981), fontSize: 10)),
                                  ),
                                if (isBanned) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.redAccent.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Text('BANNED', style: TextStyle(color: Colors.redAccent, fontSize: 10)),
                                  ),
                                ],
                                if (isSelf) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: context.textSecondary.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Text('ВЫ', style: TextStyle(color: Color(0xFF00E5FF), fontSize: 10)),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Email: ${u['email'] ?? ''} • ID: ${u['id'] ?? ''}',
                              style: TextStyle(color: context.textSecondary, fontSize: 11.5),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Плейлисты: ${u['playlists_count']} • Лайки: ${u['likes_count']} • TG: ${u['tg_linked'] == true ? "✅" : "—"} • DC: ${u['dc_linked'] == true ? "✅" : "—"}',
                              style: TextStyle(color: context.textSecondary, fontSize: 11.5),
                            ),
                            if (isBanned && (u['ban_reason']?.toString() ?? '').isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'Причина бана: ${u['ban_reason']}',
                                  style: TextStyle(color: Colors.redAccent, fontSize: 11.5),
                                ),
                              ),
                            if (!isSelf) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: isBanned ? const Color(0xFF10B981) : Colors.orangeAccent,
                                      side: BorderSide(
                                        color: isBanned ? const Color(0xFF10B981) : Colors.orangeAccent,
                                      ),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    ),
                                    onPressed: () => _toggleBan(u),
                                    icon: Icon(isBanned ? Icons.lock_open_rounded : Icons.block_rounded, size: 15),
                                    label: Text(isBanned ? 'Разбанить' : 'Забанить', style: TextStyle(fontSize: 12)),
                                  ),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF00E5FF),
                                      side: BorderSide(color: Color(0xFF00E5FF)),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    ),
                                    onPressed: () => _kickUser(u),
                                    icon: Icon(Icons.logout_rounded, size: 15),
                                    label: const Text('Кик', style: TextStyle(fontSize: 12)),
                                  ),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF60A5FA),
                                      side: BorderSide(color: Color(0xFF60A5FA)),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    ),
                                    onPressed: () => _changeUserPassword(u),
                                    icon: Icon(Icons.key_rounded, size: 15),
                                    label: const Text('Пароль', style: TextStyle(fontSize: 12)),
                                  ),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.redAccent,
                                      side: BorderSide(color: Colors.redAccent),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    ),
                                    onPressed: () => _deleteUser(u),
                                    icon: Icon(Icons.delete_forever_rounded, size: 15),
                                    label: const Text('Удалить', style: TextStyle(fontSize: 12)),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDatabaseTab() {
    return Column(
      children: [
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            itemCount: _tables.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, idx) {
              final t = _tables[idx];
              final name = t['name']?.toString() ?? '';
              final cnt = t['row_count'] ?? 0;
              final selected = name == _selectedTable;
              return ChoiceChip(
                selected: selected,
                selectedColor: const Color(0xFF7C4DFF),
                backgroundColor: context.chipIdleBg,
                label: Text('$name ($cnt)', style: TextStyle(color: context.textPrimary, fontSize: 11.5)),
                onSelected: (_) {
                  setState(() {
                    _selectedTable = name;
                    _dbOffset = 0;
                  });
                  _dbSearchCtrl.clear();
                  _loadTableRows();
                },
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _dbSearchCtrl,
                  style: TextStyle(color: context.textPrimary, fontSize: 13),
                  onSubmitted: (_) {
                    _dbOffset = 0;
                    _loadTableRows();
                  },
                  decoration: InputDecoration(
                    hintText: 'Фильтр по строкам таблицы...',
                    hintStyle: TextStyle(color: context.textMuted),
                    prefixIcon: Icon(Icons.search, color: context.textMuted, size: 18),
                    filled: true,
                    fillColor: context.chipIdleBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Назад',
                icon: Icon(Icons.chevron_left, color: context.textSecondary),
                onPressed: _dbOffset > 0
                    ? () {
                        setState(() => _dbOffset = (_dbOffset - _dbLimit).clamp(0, _dbTotalRows));
                        _loadTableRows();
                      }
                    : null,
              ),
              Text(
                _dbRows.isEmpty
                    ? '0..0 / $_dbTotalRows'
                    : '${_dbOffset + 1}..${(_dbOffset + _dbRows.length).clamp(0, _dbTotalRows)} / $_dbTotalRows',
                style: TextStyle(color: context.textSecondary, fontSize: 11),
              ),
              IconButton(
                tooltip: 'Вперёд',
                icon: Icon(Icons.chevron_right, color: context.textSecondary),
                onPressed: _dbOffset + _dbLimit < _dbTotalRows
                    ? () {
                        setState(() => _dbOffset += _dbLimit);
                        _loadTableRows();
                      }
                    : null,
              ),
            ],
          ),
        ),
        Expanded(
          child: _loadingDB
              ? const Center(child: CircularProgressIndicator())
              : _dbRows.isEmpty
                  ? Center(child: Text('Таблица пуста', style: TextStyle(color: context.textMuted)))
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowColor: WidgetStateProperty.all(context.chipIdleBg),
                          columns: [
                            const DataColumn(
                              label: Text('Удалить', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 12)),
                            ),
                            ..._dbCols.map((c) => DataColumn(
                                  label: Text(
                                    c,
                                    style: TextStyle(
                                      color: Color(0xFF00E5FF),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                )),
                          ],
                          rows: _dbRows
                              .map((r) => DataRow(
                                    cells: [
                                      DataCell(
                                        IconButton(
                                          tooltip: 'Удалить строку',
                                          icon: Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                                          onPressed: () => _deleteDbRow(r),
                                        ),
                                      ),
                                      ..._dbCols.map((c) => DataCell(
                                            ConstrainedBox(
                                              constraints: const BoxConstraints(maxWidth: 260),
                                              child: SelectableText(
                                                r[c]?.toString() ?? '',
                                                style: TextStyle(color: context.textSecondary, fontSize: 11.5),
                                              ),
                                            ),
                                          )),
                                    ],
                                  ))
                              .toList(),
                        ),
                      ),
                    ),
        ),
      ],
    );
  }
}
