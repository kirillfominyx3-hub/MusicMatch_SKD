import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/screens/music_preferences_screen.dart';
import '../../features/player/presentation/mini_player_bar.dart';
import '../../features/player/presentation/player_provider.dart';
import '../../features/player/presentation/player_keyboard_handler.dart';
import '../../features/playlists/presentation/playlists_provider.dart';
import '../../features/playlists/presentation/widgets/ai_playlist_sheet.dart';
import '../services/app_update_service.dart';
import '../services/music_preferences_service.dart';
import 'home_launch_gate.dart';
import 'liquid_glass.dart';
import 'package:musicmatch/mobile_features/index.dart';


bool _nativeBridgeInitialized = false;

void _initAndroidNativeHandlers(BuildContext context, WidgetRef ref) {
  if (_nativeBridgeInitialized) return;
  _nativeBridgeInitialized = true;

  void handleShortcut(String shortcut) {
    if (!context.mounted) return;
    switch (shortcut) {
      case 'wave':
        context.go('/discover');
        break;
      case 'offline':
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const OfflineHubScreen()),
        );
        break;
      case 'liked':
        context.go('/playlists');
        break;
      case 'search':
        context.go('/search');
        break;
    }
  }

  void handleSharedText(String text) {
    if (!context.mounted) return;
    Clipboard.setData(ClipboardData(text: text));
    final preview = text.length > 60 ? '${text.substring(0, 60)}…' : text;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Скопировано из «Поделиться»: $preview'),
        action: SnackBarAction(
          label: 'Поиск',
          onPressed: () {
            if (context.mounted) context.go('/search');
          },
        ),
      ),
    );
  }

  AndroidNativeBridge.listen(
    onSharedText: handleSharedText,
    onShortcut: handleShortcut,
  );

  AndroidNativeBridge.consumeInitialShortcut().then((s) {
    if (s != null && s.isNotEmpty) handleShortcut(s);
  });
  AndroidNativeBridge.consumeInitialSharedText().then((t) {
    if (t != null && t.isNotEmpty) handleSharedText(t);
  });

  final saved = ResumePlaybackHelper.load();
  if (saved != null && !ref.read(playerProvider).hasTrack && context.mounted) {
    final notifier = ref.read(playerProvider.notifier);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('Продолжить: ${saved.track.title}?'),
        action: SnackBarAction(
          label: 'Включить',
          onPressed: () async {
            await notifier.play(saved.track);
            if (saved.position > Duration.zero) {
              await notifier.seek(saved.position);
            }
          },
        ),
      ),
    );
  }
}
class MainScaffold extends ConsumerWidget {
  final Widget child;

  const MainScaffold({super.key, required this.child});

  int _locationToIndex(String location) {
    if (location.startsWith('/home') || location.startsWith('/search')) return 0;
    if (location.startsWith('/playlists')) return 1;
    if (location.startsWith('/discover')) return 2;
    if (location.startsWith('/profile')) return 3;
    return 0;
  }

  void _onNavigate(BuildContext context, WidgetRef ref, int index) {
    if (index == 1) {
      ref.read(selectedPlaylistIdProvider.notifier).state = null;
    }
    switch (index) {
      case 0:
        context.go('/home');
      case 1:
        context.go('/playlists');
      case 2:
        context.go('/discover');
      case 3:
        context.go('/profile');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final launchState = ref.watch(homeLaunchGateProvider);
    final needsOnboarding = ref.watch(needsTasteOnboardingProvider);
    final location = GoRouterState.of(context).uri.toString();
    final currentIndex = _locationToIndex(location);
    final isDesktop = MediaQuery.sizeOf(context).width >= 900;

    if (launchState.gateActive && !launchState.dismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final notifier = ref.read(homeLaunchGateProvider.notifier);
        if (location.startsWith('/home')) {
          notifier.startVerificationWindow();
        } else {
          notifier.skipGate();
        }
      });
    }

    final menuVisible = !launchState.gateActive ||
        launchState.revealStarted ||
        launchState.dismissed;

    if ((!launchState.gateActive || launchState.dismissed) && !needsOnboarding) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          checkAndPromptStartupUpdate(context, ref);
          _initAndroidNativeHandlers(context, ref);
        }
      });
    }

    return PlayerKeyboardHandler(
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0A0D),
        body: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: !menuVisible,
              child: TickerMode(
                enabled: menuVisible,
                child: RepaintBoundary(
                  child: AnimatedOpacity(
                    opacity: menuVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    child: AnimatedScale(
                      scale: menuVisible ? 1.0 : 0.975,
                      duration: const Duration(milliseconds: 420),
                      curve: Curves.easeOutCubic,
                      child: LiquidBackground(
                        child: isDesktop
                            ? Column(
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        _DesktopSidebar(
                                          currentIndex: currentIndex,
                                          onNavigate: (i) =>
                                              _onNavigate(context, ref, i),
                                          onOpenPlaylist: (id) {
                                            ref
                                                .read(selectedPlaylistIdProvider
                                                    .notifier)
                                                .state = id;
                                            context.go('/playlists');
                                          },
                                        ),
                                        Expanded(child: child),
                                      ],
                                    ),
                                  ),
                                  const RepaintBoundary(
                                    child: MiniPlayerBar(desktopDock: true),
                                  ),
                                ],
                              )
                            : Column(
                                children: [
                                  Expanded(child: child),
                                  const OfflineProgressBanner(),
                                  const RepaintBoundary(
                                    child: MiniPlayerBar(),
                                  ),
                                  SafeArea(
                                    top: false,
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        4,
                                        12,
                                        10,
                                      ),
                                      child: Center(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 480,
                                          ),
                                          child: LiquidGlassContainer(
                                            height: 64,
                                            borderRadius: 24,
                                            blur: 22,
                                            opacity: 0.94,
                                            tintColor: const Color(0xFF111116),
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.08),
                                              width: 1,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 5,
                                            ),
                                            child: Row(
                                              children: [
                                                _NavItem(
                                                  icon: Icons.home_outlined,
                                                  selectedIcon: Icons.home,
                                                  label: 'Главная',
                                                  isSelected: currentIndex == 0,
                                                  onTap: () => _onNavigate(
                                                      context, ref, 0),
                                                ),
                                                _NavItem(
                                                  icon: Icons
                                                      .library_music_outlined,
                                                  selectedIcon:
                                                      Icons.library_music,
                                                  label: 'Плейлисты',
                                                  isSelected: currentIndex == 1,
                                                  onTap: () => _onNavigate(
                                                      context, ref, 1),
                                                ),
                                                _NavItem(
                                                  icon: Icons
                                                      .leaderboard_outlined,
                                                  selectedIcon:
                                                      Icons.leaderboard_rounded,
                                                  label: 'Рейтинг',
                                                  isSelected: currentIndex == 2,
                                                  onTap: () => _onNavigate(
                                                      context, ref, 2),
                                                ),
                                                _NavItem(
                                                  icon: Icons.person_outline,
                                                  selectedIcon: Icons.person,
                                                  label: 'Профиль',
                                                  isSelected: currentIndex == 3,
                                                  onTap: () => _onNavigate(
                                                      context, ref, 3),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (launchState.gateActive && !launchState.dismissed)
              HomeLaunchOverlay(
                revealStarted: launchState.revealStarted,
                onExitComplete: () {
                  ref.read(homeLaunchGateProvider.notifier).markDismissed();
                },
              ),
            if (launchState.dismissed &&
                needsOnboarding &&
                location.startsWith('/home'))
              const MusicPreferencesScreen(
                key: ValueKey('post-home-taste-onboarding'),
                isOnboarding: true,
                asOverlayCard: true,
              ),
          ],
        ),
      ),
    );
  }
}

class _DesktopSidebar extends ConsumerWidget {
  final int currentIndex;
  final ValueChanged<int> onNavigate;
  final ValueChanged<String> onOpenPlaylist;

  const _DesktopSidebar({
    required this.currentIndex,
    required this.onNavigate,
    required this.onOpenPlaylist,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider.select((s) => s.playlists));
    final selectedPlaylistId = ref.watch(selectedPlaylistIdProvider);
    return Container(
      width: 240,
      decoration: BoxDecoration(
        color: const Color(0xFF0B0B0F),
        border: Border(
          right: BorderSide(
            color: Colors.white.withValues(alpha: 0.07),
            width: 1,
          ),
        ),
      ),
      child: SafeArea(
        right: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Бренд-заголовок
              InkWell(
                onTap: () => onNavigate(0),
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: const Color(0xFF18181F),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        child: const Icon(
                          Icons.graphic_eq_rounded,
                          color: Colors.white,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'MusicMatch',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 22),

              const Padding(
                padding: EdgeInsets.only(left: 10, bottom: 8),
                child: Text(
                  'МЕНЮ',
                  style: TextStyle(
                    color: Colors.white38,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ),

              _SidebarNavItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
                label: 'Главная',
                isSelected: currentIndex == 0,
                onTap: () => onNavigate(0),
              ),
              const SizedBox(height: 4),
              _SidebarNavItem(
                icon: Icons.library_music_outlined,
                selectedIcon: Icons.library_music_rounded,
                label: 'Плейлисты',
                isSelected: currentIndex == 1 && selectedPlaylistId == null,
                onTap: () => onNavigate(1),
              ),
              const SizedBox(height: 4),
              _SidebarNavItem(
                icon: Icons.leaderboard_outlined,
                selectedIcon: Icons.leaderboard_rounded,
                label: 'Рейтинг',
                isSelected: currentIndex == 2,
                onTap: () => onNavigate(2),
              ),
              const SizedBox(height: 4),
              _SidebarNavItem(
                icon: Icons.person_outline_rounded,
                selectedIcon: Icons.person_rounded,
                label: 'Профиль',
                isSelected: currentIndex == 3,
                onTap: () => onNavigate(3),
              ),

              const SizedBox(height: 16),

              // Быстрый запуск ИИ-подбора плейлиста прямо из сайдбара
              Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: () => showAiPlaylistGeneratorSheet(context),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14141A),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                        SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            'ИИ-плейлист',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              if (playlists.isNotEmpty) ...[
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.only(left: 10, bottom: 6),
                  child: Text(
                    'ПЛЕЙЛИСТЫ (${playlists.length})',
                    style: const TextStyle(
                      color: Colors.white38,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: playlists.length,
                    itemBuilder: (ctx, i) {
                      final pl = playlists[i];
                      final isActive =
                          currentIndex == 1 && selectedPlaylistId == pl.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Material(
                          color: isActive
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          child: InkWell(
                            onTap: () => onOpenPlaylist(pl.id),
                            borderRadius: BorderRadius.circular(10),
                            hoverColor: Colors.white.withValues(alpha: 0.05),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: isActive ? 7 : 6,
                                    height: isActive ? 7 : 6,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isActive
                                          ? pl.colorValue
                                          : pl.colorValue
                                              .withValues(alpha: 0.65),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      pl.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isActive
                                            ? Colors.white
                                            : Colors.white70,
                                        fontSize: 12.5,
                                        fontWeight: isActive
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  if (pl.trackCount > 0) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      '${pl.trackCount}',
                                      style: TextStyle(
                                        color: isActive
                                            ? Colors.white60
                                            : Colors.white30,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ] else
                const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        hoverColor: Colors.white.withValues(alpha: 0.05),
        splashColor: Colors.white.withValues(alpha: 0.08),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? Colors.white.withValues(alpha: 0.09)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: isSelected
                ? Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 1,
                  )
                : null,
          ),
          child: Row(
            children: [
              Icon(
                isSelected ? selectedIcon : icon,
                size: 19,
                color: isSelected ? Colors.white : Colors.white54,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: isSelected ? Colors.white : Colors.white70,
                    fontSize: 13.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isSelected)
                Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        splashColor: Colors.white.withValues(alpha: 0.08),
        highlightColor: Colors.white.withValues(alpha: 0.04),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                decoration: BoxDecoration(
                  color: isSelected
                      ? Colors.white.withValues(alpha: 0.11)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  border: isSelected
                      ? Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 1.0,
                        )
                      : null,
                ),
                child: Icon(
                  isSelected ? selectedIcon : icon,
                  size: 21,
                  color: isSelected ? Colors.white : Colors.white54,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                  color: isSelected ? Colors.white : Colors.white54,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
