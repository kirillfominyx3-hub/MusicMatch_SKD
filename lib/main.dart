import 'dart:io' show HttpClient, HttpOverrides, SecurityContext;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'features/player/presentation/music_match_audio_handler.dart';

import 'core/presentation/app_lifecycle_provider.dart';
import 'core/presentation/app_theme.dart';
import 'core/presentation/theme_controller.dart';
import 'core/router/app_router.dart';
import 'core/services/api_config.dart';
import 'core/network/embedded_transport.dart';
import 'core/network/proxy_bypass.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _AppProxyHttpOverrides();

  // Фоновый аудиосервис и системные панели для Android / iOS (на Web не используется)
  if (!kIsWeb) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarContrastEnforced: false,
      ),
    );
    try {
      final bgPlayer = AudioPlayer();
      globalAudioHandler = await AudioService.init(
        builder: () => MusicMatchAudioHandler(bgPlayer),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.musicmatch.musicmatch.channel.audio',
          androidNotificationChannelName: 'Воспроизведение MusicMatch',
          androidNotificationChannelDescription: 'Управление треком в шторке и на экране блокировки',
          androidNotificationIcon: 'drawable/ic_stat_musicmatch',
          androidNotificationOngoing: false,
          androidStopForegroundOnPause: true,
          androidNotificationClickStartsActivity: true,
          androidResumeOnClick: true,
          preloadArtwork: true,
          fastForwardInterval: Duration(seconds: 10),
          rewindInterval: Duration(seconds: 10),
        ),
      );
    } catch (_) {}
  }

  // Инициализируем Hive для локального хранения (работает на Web, Android, iOS, Desktop)
  await Hive.initFlutter();

  if (!kIsWeb) {
    await EmbeddedTransport.instance.init();
    await EmbeddedTransport.instance.syncFromBackend(
      ApiConfig.resolveBaseUrl(),
      autoApply: false,
    );
    if (EmbeddedTransport.instance.networkMode == TransportNetworkMode.whitelist &&
        EmbeddedTransport.instance.configLink.isNotEmpty) {
      await EmbeddedTransport.instance.start();
    }
  }

  // Ограничиваем RAM-кэш изображений на мобильных устройствах (защита от GC-лагов и OOM на Android)
  if (!kIsWeb) {
    PaintingBinding.instance.imageCache.maximumSizeBytes = 64 * 1024 * 1024;
    PaintingBinding.instance.imageCache.maximumSize = 200;
  }

  // Открываем Hive-боксы и грузим удалённый конфиг параллельно для максимально быстрого старта
  await Future.wait([
    Hive.openBox('user_prefs'),
    Hive.openBox('crypto_keys'), // Приватные ключи E2E
    Hive.openBox('chat_messages'), // Локальная история сообщений
  ]);
  runApp(
    const ProviderScope(
      child: MusicMatchApp(),
    ),
  );

  // Удалённый конфиг грузим в фоне, не блокируя показ первого кадра
  ApiConfig.initRemoteConfig().catchError((_) {});
}

class MusicMatchApp extends ConsumerStatefulWidget {
  const MusicMatchApp({super.key});

  @override
  ConsumerState<MusicMatchApp> createState() => _MusicMatchAppState();
}

class _MusicMatchAppState extends ConsumerState<MusicMatchApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Фон = paused/hidden/detached; inactive не считаем фоном, чтобы не дёргать
    // таймеры при кратковременных перекрытиях (шторка, диалоги).
    if (state == AppLifecycleState.resumed) {
      final bg = ref.read(appInBackgroundProvider.notifier);
      if (bg.state) bg.state = false;
    } else if (state != AppLifecycleState.inactive) {
      final bg = ref.read(appInBackgroundProvider.notifier);
      if (!bg.state) bg.state = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp.router(
      title: 'MusicMatch',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      scrollBehavior: const _AppScrollBehavior(),
      routerConfig: router,
    );
  }
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    // На Android и Web нативный ClampingScrollPhysics плавнее и без лишнего overscroll-перерисовки
    return const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

class _AppProxyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      final host = uri.host.toLowerCase();
      if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
        return 'DIRECT';
      }
      if (ProxyBypass.active) {
        return 'DIRECT';
      }
      if (EmbeddedTransport.isSupported &&
          EmbeddedTransport.instance.isRunning &&
          EmbeddedTransport.instance.enabled) {
        return 'PROXY 127.0.0.1:${EmbeddedTransport.localHttpPort}';
      }
      return 'DIRECT';
    };
    return client;
  }
}