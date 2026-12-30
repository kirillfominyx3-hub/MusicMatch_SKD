import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../features/player/presentation/home_screen.dart';
import '../../features/player/presentation/player_screen.dart';
import '../../features/playlists/presentation/playlists_screen.dart';
import '../../features/discover/presentation/discover_screen.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/admin/presentation/admin_screen.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/mobile_splash_screen.dart';
import '../../features/auth/screens/music_preferences_screen.dart';
import '../../features/welcome/presentation/welcome_screen.dart';
import '../services/auth_service.dart';
import '../services/music_preferences_service.dart';
import '../presentation/main_scaffold.dart';
import '../utils/web_actions.dart';

Page<void> _smoothTabPage(GoRouterState state, Widget child) {
  return NoTransitionPage<void>(
    key: state.pageKey,
    child: child,
  );
}

final appRouterProvider = Provider<GoRouter>((ref) {
  // ValueNotifier — простой способ уведомить GoRouter об изменении авторизации
  final authListenable = ValueNotifier<int>(0);
  ref.listen(authUserProvider, (_, __) => authListenable.value++);
  ref.listen(forcedLogoutReasonProvider, (_, __) => authListenable.value++);
  ref.listen(needsTasteOnboardingProvider, (_, __) => authListenable.value++);
  ref.onDispose(authListenable.dispose);

  // Проверяем сохранённую сессию на сервере при старте: если токен протух (401/403) —
  // автоматически очищаем его и возвращаем пользователя на экран входа.
  final savedUser = ref.read(authUserProvider);
  if (savedUser != null && savedUser.token.isNotEmpty) {
    Future.microtask(() async {
      try {
        final fresh = await ref.read(authServiceProvider).refreshMe(savedUser.token);
        if (fresh != null) {
          ref.read(authUserProvider.notifier).state = fresh;
        }
      } on SessionExpiredException {
        ref.read(authUserProvider.notifier).state = null;
      } catch (_) {}
    });
  }

  late final GoRouter router;
  router = GoRouter(
    initialLocation: savedUser != null
        ? '/home'
        : (kIsWeb ? '/welcome' : '/splash'),
    redirect: (context, state) {
      final isLoggedIn = ref.read(authUserProvider) != null;
      final forcedReason = ref.read(forcedLogoutReasonProvider);
      final isSplashPage = state.matchedLocation == '/splash';
      final isWelcomePage = state.matchedLocation == '/welcome';
      final isLoginPage = state.matchedLocation == '/login';
      if (isSplashPage) return null;
      if (!isLoggedIn) {
        if (forcedReason != null && !isLoginPage) return '/login';
        if (!kIsWeb) {
          if (!isLoginPage) return '/login?mode=register';
          return null;
        }
        if (!isWelcomePage && !isLoginPage) return '/welcome';
        return null;
      }
      if (isLoggedIn && (isLoginPage || isWelcomePage)) return '/home';
      return null;
    },
    refreshListenable: authListenable,
    routes: [
      GoRoute(
        path: '/',
        redirect: (_, __) => ref.read(authUserProvider) != null
            ? '/home'
            : (kIsWeb ? '/welcome' : '/splash'),
      ),
      GoRoute(
        path: '/splash',
        pageBuilder: (context, state) {
          final isPreview = state.uri.queryParameters['preview'] == '1';
          return CustomTransitionPage(
            key: state.pageKey,
            child: MobileSplashScreen(previewMode: isPreview),
            transitionDuration: const Duration(milliseconds: 320),
            reverseTransitionDuration: const Duration(milliseconds: 160),
            transitionsBuilder: (context, animation, _, child) =>
                FadeTransition(opacity: animation, child: child),
          );
        },
      ),
      GoRoute(
        path: '/welcome',
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const WelcomeScreen(),
          transitionDuration: const Duration(milliseconds: 120),
          reverseTransitionDuration: const Duration(milliseconds: 100),
          transitionsBuilder: (context, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      ),
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) {
          final isReg = state.uri.queryParameters['mode'] == 'register';
          final fromSplash = state.uri.queryParameters['fromSplash'] == '1';
          final screen = LoginScreen(
            initialTab: isReg ? 1 : 0,
            skipEntranceAnimation: fromSplash,
          );
          if (fromSplash) {
            return NoTransitionPage<void>(
              key: state.pageKey,
              child: screen,
            );
          }
          return CustomTransitionPage(
            key: state.pageKey,
            child: screen,
            transitionDuration: const Duration(milliseconds: 120),
            reverseTransitionDuration: const Duration(milliseconds: 100),
            transitionsBuilder: (context, animation, _, child) =>
                FadeTransition(opacity: animation, child: child),
          );
        },
      ),
      GoRoute(
        path: '/taste-onboarding',
        builder: (context, state) => const MusicPreferencesScreen(isOnboarding: true),
      ),
      ShellRoute(
        builder: (context, state, child) => MainScaffold(child: child),
        routes: [
          GoRoute(
            path: '/home',
            pageBuilder: (context, state) => _smoothTabPage(state, const HomeScreen()),
          ),
          GoRoute(
            path: '/playlists',
            pageBuilder: (context, state) => _smoothTabPage(state, const PlaylistsScreen()),
          ),
          GoRoute(
            path: '/search',
            redirect: (_, __) => '/home',
          ),
          GoRoute(
            path: '/discover',
            pageBuilder: (context, state) => _smoothTabPage(state, const DiscoverScreen()),
          ),
          GoRoute(
            path: '/chats',
            redirect: (_, __) => '/home',
          ),
          GoRoute(
            path: '/profile',
            pageBuilder: (context, state) => _smoothTabPage(state, const ProfileScreen()),
          ),
          GoRoute(
            path: '/chat/:userId',
            redirect: (_, __) => '/home',
          ),
        ],
      ),
      GoRoute(
        path: '/admin',
        builder: (context, state) => const AdminScreen(),
      ),
      GoRoute(
        path: '/player',
        pageBuilder: (context, state) => CustomTransitionPage(
          child: const PlayerScreen(),
          transitionsBuilder: (context, animation, secondary, child) {
            return SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
                  .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
              child: child,
            );
          },
        ),
      ),
    ],
  );

  registerOwnerConsoleCommand((key) {
    final trimmed = key?.trim() ?? '';
    if (trimmed.isNotEmpty && Hive.isBoxOpen('user_prefs')) {
      Hive.box('user_prefs').put('admin_access_key', trimmed);
    }
    router.push('/admin');
  });

  return router;
});
