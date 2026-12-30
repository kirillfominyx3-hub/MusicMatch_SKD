import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:musicmatch/core/services/auth_service.dart';
import 'package:musicmatch/core/services/music_preferences_service.dart';
import 'package:musicmatch/core/services/music_service.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

class LoginScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final bool skipEntranceAnimation;

  const LoginScreen({
    super.key,
    this.initialTab = 0,
    this.skipEntranceAnimation = false,
  });

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with TickerProviderStateMixin {
  late int _activeTab;
  late final AnimationController _auroraCtrl;
  late final AnimationController _entranceCtrl;
  late final AnimationController _pulseCtrl;

  final _loginEmail = TextEditingController();
  final _loginPass = TextEditingController();
  final _regEmail = TextEditingController();
  final _regName = TextEditingController();
  final _regPass = TextEditingController();
  final _regPass2 = TextEditingController();

  bool _loading = false;
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 1);

    _auroraCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat(reverse: true);

    _entranceCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
      value: widget.skipEntranceAnimation ? 1.0 : 0.0,
    );
    if (!widget.skipEntranceAnimation) {
      _entranceCtrl.forward();
    }

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      setState(() {
        _activeTab = widget.initialTab.clamp(0, 1);
        _error = null;
      });
    }
  }

  @override
  void dispose() {
    _auroraCtrl.dispose();
    _entranceCtrl.dispose();
    _pulseCtrl.dispose();
    _loginEmail.dispose();
    _loginPass.dispose();
    _regEmail.dispose();
    _regName.dispose();
    _regPass.dispose();
    _regPass2.dispose();
    super.dispose();
  }

  void _switchTab(int index) {
    if (_activeTab == index) return;
    setState(() {
      _activeTab = index;
      _error = null;
    });
  }

  Future<void> _doLogin() async {
    if (_loginEmail.text.trim().isEmpty || _loginPass.text.isEmpty) {
      setState(() => _error = 'Введите email или юзернейм и пароль');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = await ref.read(authServiceProvider).login(
            email: _loginEmail.text.trim(),
            password: _loginPass.text,
          );
      final needsOnboarding = await ref
          .read(musicPreferencesServiceProvider)
          .needsOnboarding(userId: user.userId, token: user.token);
      ref.read(needsTasteOnboardingProvider.notifier).state = needsOnboarding;
      ref.read(forcedLogoutReasonProvider.notifier).state = null;
      ref.read(authUserProvider.notifier).state = user;
      if (mounted) {
        context.go('/home');
      }
    } on EmailVerificationRequiredException catch (e) {
      if (!mounted) return;
      final verified = await _showEmailVerificationDialog(initialEmail: e.email);
      if (verified != null && mounted) {
        final needsOnboarding = await ref
            .read(musicPreferencesServiceProvider)
            .needsOnboarding(userId: verified.userId, token: verified.token);
        ref.read(needsTasteOnboardingProvider.notifier).state = needsOnboarding;
        ref.read(forcedLogoutReasonProvider.notifier).state = null;
        ref.read(authUserProvider.notifier).state = verified;
        if (mounted) context.go('/home');
      }
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _doRegister() async {
    final email = _regEmail.text.trim();
    final name = _regName.text.trim();
    if (email.isEmpty || name.isEmpty || _regPass.text.isEmpty) {
      setState(() => _error = 'Заполните все поля для регистрации');
      return;
    }
    if (_regPass.text != _regPass2.text) {
      setState(() => _error = 'Пароли не совпадают');
      return;
    }
    if (_regPass.text.length < 6) {
      setState(() => _error = 'Пароль должен быть не короче 6 символов');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = await ref.read(authServiceProvider).register(
            email: email,
            username: name,
            password: _regPass.text,
          );
      if (!mounted) return;

      AuthUser? activeUser = user;
      if (user.requiresVerification) {
        activeUser = await _showEmailVerificationDialog(initialEmail: user.email);
        if (activeUser == null) {
          setState(() => _error = 'Подтвердите email адрес кодом из письма для завершения регистрации');
          return;
        }
      }

      ref.read(needsTasteOnboardingProvider.notifier).state = true;
      ref.read(forcedLogoutReasonProvider.notifier).state = null;
      ref.read(authUserProvider.notifier).state = activeUser;
      if (mounted) {
        context.go('/home');
      }
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Восстановление пароля',
      barrierColor: Colors.black.withValues(alpha: 0.72),
      transitionDuration: const Duration(milliseconds: 140),
      pageBuilder: (ctx, anim, secAnim) {
        return _ForgotPasswordDialog(
          initialEmail: _loginEmail.text.trim(),
        );
      },
      transitionBuilder: (ctx, anim, secAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  Future<AuthUser?> _showEmailVerificationDialog({String initialEmail = ''}) async {
    return showGeneralDialog<AuthUser?>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Подтверждение почты',
      barrierColor: Colors.black.withValues(alpha: 0.72),
      transitionDuration: const Duration(milliseconds: 140),
      pageBuilder: (ctx, anim, secAnim) {
        return _EmailVerificationDialog(
          email: initialEmail.isNotEmpty
              ? initialEmail
              : _regEmail.text.trim().isNotEmpty
                  ? _regEmail.text.trim()
                  : 'user@example.com',
        );
      },
      transitionBuilder: (ctx, anim, secAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final forcedReason = ref.watch(forcedLogoutReasonProvider);
    final screenW = MediaQuery.sizeOf(context).width;
    final isWide = screenW >= 640;
    final isDesktopSplit = screenW >= 960;

    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      extendBodyBehindAppBar: true,
      appBar: kIsWeb
          ? AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              automaticallyImplyLeading: false,
              titleSpacing: isWide ? 28 : 12,
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextButton.icon(
                      onPressed: () => context.go('/welcome'),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white.withValues(alpha: 0.86),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.10),
                          ),
                        ),
                        backgroundColor:
                            const Color(0xFF11121A).withValues(alpha: 0.86),
                      ),
                      icon: const Icon(Icons.arrow_back_rounded, size: 17),
                      label: const Text(
                        'О сайте',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          : null,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _auroraCtrl,
              builder: (_, __) => CustomPaint(
                painter: _AuthAuroraPainter(_auroraCtrl.value),
                size: Size.infinite,
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.symmetric(
                  horizontal: isWide ? 28 : 16,
                  vertical: 20,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: isDesktopSplit ? 960 : 440,
                  ),
                  child: AnimatedBuilder(
                    animation: _entranceCtrl,
                    builder: (_, child) {
                      final t = Curves.easeOutCubic.transform(
                        _entranceCtrl.value,
                      );
                      return Opacity(
                        opacity: t,
                        child: Transform.translate(
                          offset: Offset(0, (1 - t) * 22),
                          child: Transform.scale(
                            scale: 0.97 + 0.03 * t,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: isDesktopSplit
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                flex: 5,
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 40),
                                  child: _buildDesktopBrandShowcase(),
                                ),
                              ),
                              Expanded(
                                flex: 5,
                                child: _buildAuthCard(
                                  forcedReason: forcedReason,
                                  isWide: isWide,
                                  showBrandInCard: false,
                                ),
                              ),
                            ],
                          )
                        : _buildAuthCard(
                            forcedReason: forcedReason,
                            isWide: isWide,
                            showBrandInCard: true,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopBrandShowcase() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _AnimatedWaveEmblem(pulseCtrl: _pulseCtrl, size: 54),
            const SizedBox(width: 14),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'MusicMatch',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.9,
                  ),
                ),
                Text(
                  'OBSIDIAN WAVE',
                  style: TextStyle(
                    color: Color(0xFF00E5FF),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.2,
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 22),
        Text(
          'Твоя музыка, бесконечная волна и ИИ-плейлисты в одном месте',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.88),
            fontSize: 19,
            fontWeight: FontWeight.w700,
            height: 1.32,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Слушай треки из VK Музыки, Spotify, SoundCloud и YouTube без ограничений — с синхронными текстами и умным подбором под настроение.',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.56),
            fontSize: 13.5,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 24),
        const _AuthFeatureRow(
          icon: Icons.auto_awesome_rounded,
          accent: Color(0xFF00E5FF),
          title: 'ИИ-подбор плейлистов',
          subtitle: 'Опиши вайб — получи готовую подборку за секунды',
        ),
        const SizedBox(height: 12),
        const _AuthFeatureRow(
          icon: Icons.lyrics_rounded,
          accent: Color(0xFF7C4DFF),
          title: 'Караоке-тексты и распознавание',
          subtitle: 'Синхронные строки и ИИ-расшифровка вокала из аудио',
        ),
        const SizedBox(height: 12),
        const _AuthFeatureRow(
          icon: Icons.graphic_eq_rounded,
          accent: Color(0xFF1ED760),
          title: 'Бесконечная волна и радио',
          subtitle: 'Подстраивается под твои жанры и любимые треки',
        ),
        const SizedBox(height: 24),
        _ShowcaseMiniPlayerPreview(pulseCtrl: _pulseCtrl),
      ],
    );
  }

  Widget _buildAuthCard({
    required String? forcedReason,
    required bool isWide,
    required bool showBrandInCard,
  }) {
    return _SpotlightCardWrapper(
      borderRadius: 28,
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF131522),
              Color(0xFF0C0D15),
            ],
          ),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.10),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.52),
              blurRadius: 34,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Тонкая световая линия-акцент с плавным бликом (Linear / Apple style)
              AnimatedBuilder(
                animation: _pulseCtrl,
                builder: (_, __) {
                  final sweep = -1.2 + _pulseCtrl.value * 2.4;
                  return Container(
                    height: 2.5,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment(sweep - 0.8, 0),
                        end: Alignment(sweep + 0.8, 0),
                        colors: const [
                          Color(0xFF7C4DFF),
                          Color(0xFF00E5FF),
                          Color(0xFFFFFFFF),
                          Color(0xFF1ED760),
                          Color(0xFF7C4DFF),
                        ],
                        stops: const [0.0, 0.36, 0.5, 0.64, 1.0],
                      ),
                    ),
                  );
                },
              ),
              Padding(
                padding: EdgeInsets.all(isWide ? 30 : 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(showBrand: showBrandInCard),
                    if (forcedReason != null && forcedReason.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _buildForcedReasonBanner(forcedReason),
                    ],
                    const SizedBox(height: 22),
                    _buildSegmentedTabs(),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: _error != null
                          ? Padding(
                              padding: const EdgeInsets.only(top: 14),
                              child: _ShakeErrorBanner(
                                key: ValueKey(_error),
                                message: _error!,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(height: 20),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) {
                          final isReg =
                              child.key == const ValueKey('register-form');
                          final beginOffset = isReg
                              ? const Offset(0.06, 0)
                              : const Offset(-0.06, 0);
                          return FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: beginOffset,
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                          );
                        },
                        child: _activeTab == 0
                            ? _LoginForm(
                                key: const ValueKey('login-form'),
                                emailCtrl: _loginEmail,
                                passCtrl: _loginPass,
                                obscure: _obscure,
                                loading: _loading,
                                onToggleObscure: () =>
                                    setState(() => _obscure = !_obscure),
                                onForgotPassword: _showForgotPasswordDialog,
                                onSubmit: _doLogin,
                              )
                            : _RegisterForm(
                                key: const ValueKey('register-form'),
                                emailCtrl: _regEmail,
                                nameCtrl: _regName,
                                passCtrl: _regPass,
                                pass2Ctrl: _regPass2,
                                obscure: _obscure,
                                loading: _loading,
                                onToggleObscure: () =>
                                    setState(() => _obscure = !_obscure),
                                onOpenVerificationPreview: () =>
                                    _showEmailVerificationDialog(
                                  initialEmail: _regEmail.text.trim(),
                                ),
                                onSubmit: _doRegister,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader({required bool showBrand}) {
    if (!showBrand) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: Align(
              key: ValueKey('title_$_activeTab'),
              alignment: Alignment.centerLeft,
              child: Text(
                _activeTab == 0 ? 'С возвращением' : 'Добро пожаловать',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: Align(
              key: ValueKey('sub_$_activeTab'),
              alignment: Alignment.centerLeft,
              child: Text(
                _activeTab == 0
                    ? 'Войдите, чтобы продолжить слушать любимые треки'
                    : 'Создайте аккаунт за 30 секунд и настройте свой вкус',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.58),
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        _AnimatedWaveEmblem(pulseCtrl: _pulseCtrl, size: 58),
        const SizedBox(height: 14),
        const Text(
          'MusicMatch',
          style: TextStyle(
            color: Colors.white,
            fontSize: 25,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.7,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Твоя музыка, волна и ИИ-плейлисты',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.60),
            fontSize: 13,
          ),
        ),
      ],
    );
  }

  Widget _buildForcedReasonBanner(String reason) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFF4D6D).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFFF4D6D).withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.gpp_bad_outlined,
              color: Color(0xFFFF6B8B),
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              reason,
              style: const TextStyle(
                color: Color(0xFFFFB3C1),
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedTabs() {
    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF0B0B0F),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pillWidth = constraints.maxWidth / 2;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                left: _activeTab == 0 ? 0 : pillWidth,
                top: 0,
                bottom: 0,
                width: pillWidth,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF7C4DFF), Color(0xFF00C2FF)],
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _SegmentButton(
                      label: 'Войти',
                      selected: _activeTab == 0,
                      onTap: () => _switchTab(0),
                    ),
                  ),
                  Expanded(
                    child: _SegmentButton(
                      label: 'Регистрация',
                      selected: _activeTab == 1,
                      onTap: () => _switchTab(1),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AnimatedWaveEmblem extends StatelessWidget {
  final AnimationController pulseCtrl;
  final double size;

  const _AnimatedWaveEmblem({
    required this.pulseCtrl,
    this.size = 58,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size + 14,
      height: size + 14,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: pulseCtrl,
            builder: (_, __) {
              final t = Curves.easeInOut.transform(pulseCtrl.value);
              return Transform.scale(
                scale: 1.0 + t * 0.16,
                child: Opacity(
                  opacity: (0.42 - t * 0.28).clamp(0.0, 1.0),
                  child: Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white70,
                        width: 1.4,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          Container(
            width: size,
            height: size,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF7C4DFF),
                  Color(0xFF00D4FF),
                  Color(0xFF1ED760),
                ],
              ),
            ),
            child: Icon(
              Icons.graphic_eq_rounded,
              color: Colors.white,
              size: size * 0.50,
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthFeatureRow extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;

  const _AuthFeatureRow({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: accent.withValues(alpha: 0.30)),
          ),
          child: Icon(icon, color: accent, size: 19),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.54),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ShowcaseMiniPlayerPreview extends ConsumerStatefulWidget {
  final AnimationController pulseCtrl;

  const _ShowcaseMiniPlayerPreview({required this.pulseCtrl});

  @override
  ConsumerState<_ShowcaseMiniPlayerPreview> createState() =>
      _ShowcaseMiniPlayerPreviewState();
}

class _ShowcaseMiniPlayerPreviewState
    extends ConsumerState<_ShowcaseMiniPlayerPreview> {
  bool _starting = false;
  String? _errorText;

  Future<void> _handlePlayPause() async {
    if (_starting) return;
    final pState = ref.read(playerProvider);
    final notifier = ref.read(playerProvider.notifier);

    if (pState.currentTrack != null) {
      setState(() => _errorText = null);
      await notifier.togglePlayPause();
      return;
    }

    await _startWave();
  }

  Future<void> _startWave() async {
    setState(() {
      _starting = true;
      _errorText = null;
    });
    try {
      final musicService = ref.read(musicServiceProvider);
      final tracks = await musicService.getTrending();
      if (!mounted) return;
      if (tracks.isEmpty) {
        setState(() {
          _starting = false;
          _errorText = 'Подборка пока пуста — попробуй позже';
        });
        return;
      }
      await ref.read(playerProvider.notifier).play(tracks.first, queue: tracks);
      if (mounted) {
        setState(() => _starting = false);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _starting = false;
          _errorText = 'Не удалось загрузить поток — нажми ещё раз';
        });
      }
    }
  }

  Future<void> _handleNext() async {
    if (_starting) return;
    final pState = ref.read(playerProvider);
    if (pState.currentTrack == null) {
      await _startWave();
      return;
    }
    setState(() => _errorText = null);
    await ref.read(playerProvider.notifier).skipNext();
  }

  Future<void> _handlePrev() async {
    if (_starting) return;
    final pState = ref.read(playerProvider);
    if (pState.currentTrack == null) {
      await _startWave();
      return;
    }
    setState(() => _errorText = null);
    await ref.read(playerProvider.notifier).skipPrevious();
  }

  @override
  Widget build(BuildContext context) {
    final pState = ref.watch(playerProvider);
    final track = pState.currentTrack;
    final isPlaying = pState.isPlaying;
    final isBusy = _starting || pState.isLoading;
    final thumbUrl = track?.thumbnailUrl;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF141414).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: isPlaying ? 0.18 : 0.10),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              // Обложка трека или аккуратная заглушка в выключенном состоянии
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: (thumbUrl != null && thumbUrl.isNotEmpty)
                      ? CachedNetworkImage(
                          imageUrl: thumbUrl,
                          fit: BoxFit.cover,
                          memCacheWidth: 88,
                          memCacheHeight: 88,
                          errorWidget: (_, __, ___) => _coverPlaceholder(),
                        )
                      : _coverPlaceholder(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track?.title ?? 'Ночной эфир · Моя Волна',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _errorText ??
                          (track != null
                              ? track.artist
                              : 'Нажми Play, чтобы послушать'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _errorText != null
                            ? const Color(0xFFFF8A80)
                            : Colors.white.withValues(alpha: 0.56),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Живой эквалайзер работает только во время воспроизведения
              if (isPlaying) ...[
                AnimatedBuilder(
                  animation: widget.pulseCtrl,
                  builder: (_, __) {
                    final phase = widget.pulseCtrl.value * math.pi * 2;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: List.generate(3, (i) {
                        final h = 0.30 +
                            0.70 * ((math.sin(phase + i * 1.2) + 1) / 2);
                        return Container(
                          width: 2.5,
                          height: 16,
                          margin: const EdgeInsets.symmetric(horizontal: 1.2),
                          alignment: Alignment.bottomCenter,
                          child: Transform.scale(
                            scaleY: h,
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: 2.5,
                              height: 16,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.90),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        );
                      }),
                    );
                  },
                ),
                const SizedBox(width: 6),
              ],
              // Кнопки управления: Назад / Play-Pause / Вперёд
              IconButton(
                tooltip: 'Предыдущий трек',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(
                  Icons.skip_previous_rounded,
                  color: Colors.white.withValues(alpha: 0.72),
                  size: 19,
                ),
                onPressed: _handlePrev,
              ),
              const SizedBox(width: 2),
              Material(
                color: Colors.white,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _handlePlayPause,
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: Center(
                      child: isBusy
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF141414),
                              ),
                            )
                          : Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: const Color(0xFF141414),
                              size: 20,
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                tooltip: 'Следующий трек',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(
                  Icons.skip_next_rounded,
                  color: Colors.white.withValues(alpha: 0.72),
                  size: 19,
                ),
                onPressed: _handleNext,
              ),
            ],
          ),
          if (track != null) ...[
            const SizedBox(height: 10),
            const _ShowcaseMiniProgressBar(),
          ],
        ],
      ),
    );
  }

  Widget _coverPlaceholder() {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF242424),
      ),
      child: Icon(
        Icons.music_note_rounded,
        color: Colors.white.withValues(alpha: 0.72),
        size: 20,
      ),
    );
  }
}

class _ShowcaseMiniProgressBar extends ConsumerWidget {
  const _ShowcaseMiniProgressBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(playerPositionProvider);
    final dur = ref.watch(playerProvider.select((s) => s.duration));
    final totalMs = dur.inMilliseconds;
    final progress = totalMs > 0
        ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (details) {
        if (totalMs <= 0) return;
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || box.size.width <= 0) return;
        final frac = (details.localPosition.dx / box.size.width).clamp(0.0, 1.0);
        ref
            .read(playerProvider.notifier)
            .seek(Duration(milliseconds: (totalMs * frac).round()));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: SizedBox(
            height: 3,
            child: LinearProgressIndicator(
              value: progress,
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShakeErrorBanner extends StatefulWidget {
  final String message;

  const _ShakeErrorBanner({super.key, required this.message});

  @override
  State<_ShakeErrorBanner> createState() => _ShakeErrorBannerState();
}

class _ShakeErrorBannerState extends State<_ShakeErrorBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shakeCtrl;

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..forward();
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _shakeCtrl,
      builder: (_, child) {
        final dx = math.sin(_shakeCtrl.value * math.pi * 4) *
            (1.0 - _shakeCtrl.value) *
            7.0;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        decoration: BoxDecoration(
          color: const Color(0xFFFF4D6D).withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: const Color(0xFFFF4D6D).withValues(alpha: 0.38),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Color(0xFFFF6B8B),
              size: 18,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                widget.message,
                style: const TextStyle(
                  color: Color(0xFFFFB3C1),
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 200),
          style: TextStyle(
            color: selected
                ? Colors.white
                : Colors.white.withValues(alpha: 0.60),
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

class _LoginForm extends StatelessWidget {
  final TextEditingController emailCtrl;
  final TextEditingController passCtrl;
  final bool obscure;
  final bool loading;
  final VoidCallback onToggleObscure;
  final VoidCallback onForgotPassword;
  final VoidCallback onSubmit;

  const _LoginForm({
    super.key,
    required this.emailCtrl,
    required this.passCtrl,
    required this.obscure,
    required this.loading,
    required this.onToggleObscure,
    required this.onForgotPassword,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AuthTextField(
          controller: emailCtrl,
          hintText: 'Email или @юзернейм',
          icon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        _AuthTextField(
          controller: passCtrl,
          hintText: 'Пароль',
          icon: Icons.lock_outline_rounded,
          obscureText: obscure,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onSubmit(),
          suffixIcon: IconButton(
            onPressed: onToggleObscure,
            icon: Icon(
              obscure
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              color: Colors.white.withValues(alpha: 0.55),
              size: 19,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: loading ? null : onForgotPassword,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF00E5FF),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Забыли пароль?',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _PrimaryAuthButton(
          label: 'Войти',
          loading: loading,
          onPressed: onSubmit,
        ),
      ],
    );
  }
}

class _RegisterForm extends StatelessWidget {
  final TextEditingController emailCtrl;
  final TextEditingController nameCtrl;
  final TextEditingController passCtrl;
  final TextEditingController pass2Ctrl;
  final bool obscure;
  final bool loading;
  final VoidCallback onToggleObscure;
  final VoidCallback onOpenVerificationPreview;
  final VoidCallback onSubmit;

  const _RegisterForm({
    super.key,
    required this.emailCtrl,
    required this.nameCtrl,
    required this.passCtrl,
    required this.pass2Ctrl,
    required this.obscure,
    required this.loading,
    required this.onToggleObscure,
    required this.onOpenVerificationPreview,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AuthTextField(
          controller: emailCtrl,
          hintText: 'Email',
          icon: Icons.mail_outline_rounded,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 11),
        _AuthTextField(
          controller: nameCtrl,
          hintText: 'Уникальный юзернейм (@username)',
          icon: Icons.person_outline_rounded,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 11),
        _AuthTextField(
          controller: passCtrl,
          hintText: 'Пароль (мин. 6 символов)',
          icon: Icons.lock_outline_rounded,
          obscureText: obscure,
          textInputAction: TextInputAction.next,
          suffixIcon: IconButton(
            onPressed: onToggleObscure,
            icon: Icon(
              obscure
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              color: Colors.white.withValues(alpha: 0.55),
              size: 19,
            ),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: passCtrl,
          builder: (_, val, __) {
            final p = val.text;
            if (p.isEmpty) return const SizedBox.shrink();
            var score = 0;
            if (p.length >= 6) score++;
            if (p.length >= 10) score++;
            if (RegExp(r'[A-ZА-Я]').hasMatch(p) &&
                RegExp(r'[a-zа-я]').hasMatch(p)) {
              score++;
            }
            if (RegExp(r'[0-9!@#\$%^&*(),.?":{}|<>_\-]').hasMatch(p)) score++;
            score = score.clamp(1, 4);
            final (color, label) = switch (score) {
              1 => (const Color(0xFFFF4D6D), 'Слабый пароль'),
              2 => (const Color(0xFFFFB74D), 'Средний пароль'),
              3 => (const Color(0xFF00E5FF), 'Надёжный пароль'),
              _ => (const Color(0xFF1ED760), 'Отличный пароль'),
            };
            return Padding(
              padding: const EdgeInsets.only(top: 8, left: 2, right: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: List.generate(4, (i) {
                      final active = i < score;
                      return Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          height: 3.5,
                          margin: EdgeInsets.only(right: i < 3 ? 5 : 0),
                          decoration: BoxDecoration(
                            color: active
                                ? color
                                : Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 11),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: pass2Ctrl,
          builder: (_, val2, __) {
            final matched =
                val2.text.isNotEmpty && val2.text == passCtrl.text;
            return _AuthTextField(
              controller: pass2Ctrl,
              hintText: 'Повторите пароль',
              icon: Icons.verified_user_outlined,
              obscureText: obscure,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => onSubmit(),
              suffixIcon: matched
                  ? const Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF1ED760),
                      size: 19,
                    )
                  : null,
            );
          },
        ),
        const SizedBox(height: 16),
        _PrimaryAuthButton(
          label: 'Создать аккаунт',
          loading: loading,
          onPressed: onSubmit,
        ),
        const SizedBox(height: 12),
        Text(
          'Создавая аккаунт, вы принимаете правила сервиса.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.45),
            fontSize: 11.5,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton.icon(
            onPressed: loading ? null : onOpenVerificationPreview,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF1ED760),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.mark_email_read_outlined, size: 15),
            label: const Text(
              'Ввести код подтверждения почты',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}

class _AuthTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final IconData icon;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffixIcon;

  const _AuthTextField({
    required this.controller,
    required this.hintText,
    required this.icon,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.suffixIcon,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      style: const TextStyle(color: Colors.white, fontSize: 14),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: TextStyle(
          color: Colors.white.withValues(alpha: 0.38),
          fontSize: 13.5,
        ),
        prefixIcon: Icon(
          icon,
          color: Colors.white.withValues(alpha: 0.55),
          size: 19,
        ),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: const Color(0xFF0B0B0F).withValues(alpha: 0.85),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xFF00E5FF), width: 1.4),
        ),
      ),
    );
  }
}

class _PrimaryAuthButton extends StatefulWidget {
  final String label;
  final bool loading;
  final VoidCallback onPressed;

  const _PrimaryAuthButton({
    required this.label,
    required this.loading,
    required this.onPressed,
  });

  @override
  State<_PrimaryAuthButton> createState() => _PrimaryAuthButtonState();
}

class _PrimaryAuthButtonState extends State<_PrimaryAuthButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sheenCtrl;
  bool _hovered = false;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _sheenCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
    );
  }

  @override
  void dispose() {
    _sheenCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.loading
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        if (!widget.loading) _sheenCtrl.forward(from: 0);
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.975 : (_hovered ? 1.012 : 1.0),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: SizedBox(
            height: 48,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [Color(0xFF7C4DFF), Color(0xFF00C2FF)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  // Диагональный световой блик при наведении (Apple / Stripe style)
                  IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _sheenCtrl,
                      builder: (_, __) {
                        if (!_sheenCtrl.isAnimating) {
                          return const SizedBox.shrink();
                        }
                        final t = Curves.easeOutCubic.transform(_sheenCtrl.value);
                        final x = -1.6 + t * 3.2;
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment(x - 0.45, -1),
                              end: Alignment(x + 0.45, 1),
                              colors: [
                                Colors.white.withValues(alpha: 0.0),
                                Colors.white.withValues(alpha: 0.24),
                                Colors.white.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  ElevatedButton(
                    onPressed: widget.loading ? null : widget.onPressed,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: widget.loading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.label,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.2,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Интерактивный курсорный свет (Linear / Vercel spotlight) поверх карточки без пересборки формы.
class _SpotlightCardWrapper extends StatefulWidget {
  final double borderRadius;
  final Widget child;

  const _SpotlightCardWrapper({
    required this.borderRadius,
    required this.child,
  });

  @override
  State<_SpotlightCardWrapper> createState() => _SpotlightCardWrapperState();
}

class _SpotlightCardWrapperState extends State<_SpotlightCardWrapper> {
  final ValueNotifier<Offset?> _cursorPos = ValueNotifier<Offset?>(null);

  @override
  void dispose() {
    _cursorPos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onHover: (e) => _cursorPos.value = e.localPosition,
      onExit: (_) => _cursorPos.value = null,
      child: Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(widget.borderRadius),
                child: RepaintBoundary(
                  child: ValueListenableBuilder<Offset?>(
                    valueListenable: _cursorPos,
                    builder: (_, pos, __) => CustomPaint(
                      painter: _CursorSpotlightPainter(pos),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CursorSpotlightPainter extends CustomPainter {
  final Offset? position;

  const _CursorSpotlightPainter(this.position);

  @override
  void paint(Canvas canvas, Size size) {
    final pos = position;
    if (pos == null) return;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF00E5FF).withValues(alpha: 0.085),
          const Color(0xFF7C4DFF).withValues(alpha: 0.045),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Rect.fromCircle(center: pos, radius: 190));
    canvas.drawCircle(pos, 190, paint);
  }

  @override
  bool shouldRepaint(covariant _CursorSpotlightPainter oldDelegate) =>
      oldDelegate.position != position;
}

/// 2-step animated Forgot Password modal wired to /auth/forgot-password and /auth/reset-password.
class _ForgotPasswordDialog extends ConsumerStatefulWidget {
  final String initialEmail;

  const _ForgotPasswordDialog({required this.initialEmail});

  @override
  ConsumerState<_ForgotPasswordDialog> createState() =>
      _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends ConsumerState<_ForgotPasswordDialog> {
  late final TextEditingController _emailCtrl;
  final TextEditingController _newPassCtrl = TextEditingController();
  final TextEditingController _confirmPassCtrl = TextEditingController();

  int _step = 0; // 0 = email input, 1 = 6-digit code + new password
  String _code = '';
  String? _statusMessage;
  bool _isError = false;
  bool _busy = false;
  int _resendSeconds = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _emailCtrl = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _emailCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() => _resendSeconds = 45);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        t.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds--);
      }
    });
  }

  Future<void> _goToCodeStep() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _isError = true;
        _statusMessage = 'Введите корректный email адрес';
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await ref.read(authServiceProvider).forgotPassword(email: email);
      if (!mounted) return;
      setState(() {
        _isError = false;
        _statusMessage = 'Если аккаунт с такой почтой существует, код отправлен на $email.';
        _step = 1;
      });
      _startTimer();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendResetCode() async {
    final email = _emailCtrl.text.trim();
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await ref.read(authServiceProvider).forgotPassword(email: email);
      if (!mounted) return;
      setState(() {
        _isError = false;
        _statusMessage = 'Новый код отправлен на $email';
      });
      _startTimer();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitReset() async {
    if (_code.length < 6) {
      setState(() {
        _isError = true;
        _statusMessage = 'Введите 6-значный код из письма';
      });
      return;
    }
    if (_newPassCtrl.text.length < 6) {
      setState(() {
        _isError = true;
        _statusMessage = 'Новый пароль должен быть не короче 6 символов';
      });
      return;
    }
    if (_newPassCtrl.text != _confirmPassCtrl.text) {
      setState(() {
        _isError = true;
        _statusMessage = 'Пароли не совпадают';
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await ref.read(authServiceProvider).resetPassword(
            email: _emailCtrl.text.trim(),
            code: _code,
            newPassword: _newPassCtrl.text,
          );
      if (!mounted) return;
      setState(() {
        _isError = false;
        _statusMessage = 'Пароль обновлён! Теперь можно войти с новым паролем.';
      });
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF121217), Color(0xFF0E0E12)],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            boxShadow: [
              BoxShadow(
                color: Colors.white70.withValues(alpha: 0.15),
                blurRadius: 36,
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: Colors.white70.withValues(alpha: 0.14),
                      ),
                      child: const Icon(
                        Icons.lock_reset_rounded,
                        color: Color(0xFF00E5FF),
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Восстановление пароля',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.close_rounded,
                        color: Colors.white.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  child: _step == 0
                      ? Column(
                          key: const ValueKey('forgot-step-0'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Укажите почту, привязанную к аккаунту. Мы отправим 6-значный код для сброса пароля.',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.68),
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 16),
                            _AuthTextField(
                              controller: _emailCtrl,
                              hintText: 'Ваш Email',
                              icon: Icons.mail_outline_rounded,
                              keyboardType: TextInputType.emailAddress,
                            ),
                            const SizedBox(height: 16),
                            _PrimaryAuthButton(
                              label: 'Отправить код',
                              loading: _busy,
                              onPressed: _goToCodeStep,
                            ),
                          ],
                        )
                      : Column(
                          key: const ValueKey('forgot-step-1'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Введите 6-значный код из письма для ${_emailCtrl.text.trim()} и задайте новый пароль.',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 16),
                            _OtpCodeInput(
                              onChanged: (v) => _code = v,
                            ),
                            const SizedBox(height: 14),
                            _AuthTextField(
                              controller: _newPassCtrl,
                              hintText: 'Новый пароль (мин. 6 символов)',
                              icon: Icons.lock_outline_rounded,
                              obscureText: true,
                            ),
                            const SizedBox(height: 10),
                            _AuthTextField(
                              controller: _confirmPassCtrl,
                              hintText: 'Повторите новый пароль',
                              icon: Icons.verified_user_outlined,
                              obscureText: true,
                            ),
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: _resendSeconds == 0 && !_busy
                                    ? _resendResetCode
                                    : null,
                                child: Text(
                                  _resendSeconds == 0
                                      ? 'Отправить код повторно'
                                      : 'Повторная отправка через $_resendSeconds с',
                                  style: TextStyle(
                                    color: _resendSeconds == 0
                                        ? const Color(0xFF00E5FF)
                                        : Colors.white.withValues(alpha: 0.45),
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            _PrimaryAuthButton(
                              label: 'Сбросить пароль',
                              loading: _busy,
                              onPressed: _submitReset,
                            ),
                          ],
                        ),
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (_isError
                              ? const Color(0xFFFF4D6D)
                              : const Color(0xFF1ED760))
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (_isError
                                ? const Color(0xFFFF4D6D)
                                : const Color(0xFF1ED760))
                            .withValues(alpha: 0.40),
                      ),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(
                        color: _isError
                            ? const Color(0xFFFFB3C1)
                            : const Color(0xFFB5F8CC),
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 6-digit Email Verification modal wired to /auth/verify-email and /auth/resend-code.
class _EmailVerificationDialog extends ConsumerStatefulWidget {
  final String email;

  const _EmailVerificationDialog({required this.email});

  @override
  ConsumerState<_EmailVerificationDialog> createState() =>
      _EmailVerificationDialogState();
}

class _EmailVerificationDialogState
    extends ConsumerState<_EmailVerificationDialog> {
  String _code = '';
  String? _statusMessage;
  bool _isError = false;
  bool _busy = false;
  int _resendSeconds = 45;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() => _resendSeconds = 45);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        t.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds--);
      }
    });
  }

  Future<void> _resendCode() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await ref.read(authServiceProvider).resendCode(
            email: widget.email,
            purpose: 'verify_email',
          );
      if (!mounted) return;
      setState(() {
        _isError = false;
        _statusMessage = 'Новый код отправлен на ${widget.email}';
      });
      _startTimer();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_code.length < 6) {
      setState(() {
        _isError = true;
        _statusMessage = 'Введите все 6 цифр кода подтверждения';
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final verifiedUser = await ref.read(authServiceProvider).verifyEmail(
            email: widget.email,
            code: _code,
          );
      if (!mounted) return;
      Navigator.of(context).pop(verifiedUser);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF121217), Color(0xFF0E0E12)],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF1ED760).withValues(alpha: 0.14),
                blurRadius: 36,
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: const Color(0xFF1ED760).withValues(alpha: 0.15),
                      ),
                      child: const Icon(
                        Icons.mark_email_read_outlined,
                        color: Color(0xFF1ED760),
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Подтверждение почты',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.close_rounded,
                        color: Colors.white.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Мы отправили 6-значный код на адрес:',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.68),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.email,
                  style: const TextStyle(
                    color: Color(0xFF1ED760),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 18),
                _OtpCodeInput(
                  onChanged: (v) => _code = v,
                ),
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    onPressed: _resendSeconds == 0 && !_busy ? _resendCode : null,
                    child: Text(
                      _resendSeconds == 0
                          ? 'Отправить код повторно'
                          : 'Отправить повторно через $_resendSeconds с',
                      style: TextStyle(
                        color: _resendSeconds == 0
                            ? const Color(0xFF00E5FF)
                            : Colors.white.withValues(alpha: 0.45),
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _PrimaryAuthButton(
                  label: 'Подтвердить',
                  loading: _busy,
                  onPressed: _verify,
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (_isError
                              ? const Color(0xFFFF4D6D)
                              : const Color(0xFF1ED760))
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (_isError
                                ? const Color(0xFFFF4D6D)
                                : const Color(0xFF1ED760))
                            .withValues(alpha: 0.40),
                      ),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(
                        color: _isError
                            ? const Color(0xFFFFB3C1)
                            : const Color(0xFFB5F8CC),
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OtpCodeInput extends StatefulWidget {
  final ValueChanged<String> onChanged;

  const _OtpCodeInput({required this.onChanged});

  @override
  State<_OtpCodeInput> createState() => _OtpCodeInputState();
}

class _OtpCodeInputState extends State<_OtpCodeInput> {
  final List<TextEditingController> _controllers =
      List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _nodes = List.generate(6, (_) => FocusNode());

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _notify() {
    widget.onChanged(_controllers.map((c) => c.text).join());
  }

  void _handleChanged(int index, String rawValue) {
    final digits = rawValue.replaceAll(RegExp(r'\D'), '');

    if (digits.isEmpty) {
      if (_controllers[index].text.isNotEmpty) {
        _controllers[index].clear();
      }
      if (index > 0) {
        _nodes[index - 1].requestFocus();
      }
      _notify();
      return;
    }

    if (digits.length > 1) {
      // Вставка целого кода (или нескольких цифр) — распределяем по ячейкам
      final start = digits.length >= 6 ? 0 : index;
      final count = (6 - start).clamp(0, digits.length);
      for (int k = 0; k < count; k++) {
        final ch = digits[k];
        _controllers[start + k].value = TextEditingValue(
          text: ch,
          selection: const TextSelection.collapsed(offset: 1),
        );
      }
      final nextFocus = (start + count).clamp(0, 5);
      _nodes[nextFocus].requestFocus();
      _notify();
      return;
    }

    // Одиночный ввод 1 цифры
    if (_controllers[index].text != digits) {
      _controllers[index].value = TextEditingValue(
        text: digits,
        selection: const TextSelection.collapsed(offset: 1),
      );
    }
    if (index < 5) {
      _nodes[index + 1].requestFocus();
    }
    _notify();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(6, (i) {
        return Flexible(
          child: Container(
            margin: EdgeInsets.symmetric(horizontal: i == 0 || i == 5 ? 2 : 3),
            child: TextField(
              controller: _controllers[i],
              focusNode: _nodes[i],
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: const Color(0xFF0B0B0F),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: Color(0xFF00E5FF),
                    width: 1.6,
                  ),
                ),
              ),
              onChanged: (value) => _handleChanged(i, value),
            ),
          ),
        );
      }),
    );
  }
}

class _AuthAuroraPainter extends CustomPainter {
  final double t;

  const _AuthAuroraPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final basePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF0B0C14), Color(0xFF09090D), Color(0xFF060609)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, basePaint);

    final angle = t * math.pi * 2;

    void drawOrb(Offset center, double radius, Color color, double alpha) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    drawOrb(
      Offset(
        size.width * (0.18 + 0.05 * math.sin(angle)),
        size.height * (0.22 + 0.04 * math.cos(angle)),
      ),
      size.shortestSide * 0.50,
      const Color(0xFF7C4DFF),
      0.16,
    );
    drawOrb(
      Offset(
        size.width * (0.84 - 0.05 * math.cos(angle)),
        size.height * (0.76 + 0.04 * math.sin(angle)),
      ),
      size.shortestSide * 0.46,
      const Color(0xFF00E5FF),
      0.12,
    );

    // 1. Деликатная точечная матрица (Linear / Vercel dot-grid)
    final dotPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.045)
      ..style = PaintingStyle.fill;
    const step = 34.0;
    for (double x = step * 0.5; x < size.width; x += step) {
      for (double y = step * 0.5; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
      }
    }

    // 2. Две тонкие звуковые волны, плавно плывущие в глубине фона
    void drawWaveRibbon({
      required double yFactor,
      required double amp,
      required double freq,
      required double phaseOffset,
      required Color c1,
      required Color c2,
      required double alpha,
    }) {
      final path = Path();
      final baseY = size.height * yFactor;
      const segments = 48;
      for (int i = 0; i <= segments; i++) {
        final frac = i / segments;
        final x = frac * size.width;
        final y = baseY +
            math.sin(frac * math.pi * freq + angle + phaseOffset) * amp +
            math.cos(frac * math.pi * (freq * 0.5) - angle) * (amp * 0.45);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final wavePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..shader = LinearGradient(
          colors: [
            c1.withValues(alpha: 0),
            c1.withValues(alpha: alpha),
            c2.withValues(alpha: alpha),
            c2.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.25, 0.75, 1.0],
        ).createShader(Offset.zero & size);
      canvas.drawPath(path, wavePaint);
    }

    drawWaveRibbon(
      yFactor: 0.36,
      amp: 26,
      freq: 2.2,
      phaseOffset: 0,
      c1: const Color(0xFF7C4DFF),
      c2: const Color(0xFF00E5FF),
      alpha: 0.14,
    );
    drawWaveRibbon(
      yFactor: 0.68,
      amp: 22,
      freq: 1.8,
      phaseOffset: 1.9,
      c1: const Color(0xFF00E5FF),
      c2: const Color(0xFF1ED760),
      alpha: 0.10,
    );

    // 3. Кинематографическая виньетка по краям экрана
    final vignettePaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.92,
        colors: [
          Colors.transparent,
          Colors.black.withValues(alpha: 0.46),
        ],
        stops: const [0.55, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignettePaint);
  }

  @override
  bool shouldRepaint(covariant _AuthAuroraPainter oldDelegate) =>
      oldDelegate.t != t;
}
