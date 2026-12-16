// ============================================================
// ВСТУПИТЕЛЬНЫЙ ЭКРАН (WELCOME / LANDING PAGE ДЛЯ ГОСТЕЙ)
// Объединение лучших паттернов Spotify, Apple Music, Tidal и Discord:
// - Живой дышащий Aurora Mesh фон + тонкая звуковая сетка
// - Плавающий Hero-коллаж интерфейса
// - Асимметричная Bento Grid вместо однотипных карточек
// - Витрина коллекций с обложками + расширенная политика сайта
// ============================================================

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show GestureBinding, PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen>
    with TickerProviderStateMixin {
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _featuresKey = GlobalKey();
  final GlobalKey _musicKey = GlobalKey();
  final GlobalKey _downloadKey = GlobalKey();
  final GlobalKey _policyKey = GlobalKey();

  late final AnimationController _heroCtrl;
  late final AnimationController _auroraCtrl;
  late final AnimationController _waveCtrl;
  double? _wheelTargetOffset;

  static const String _releasesUrl =
      'https://github.com/gribocek/MusicMatch/releases/latest';
  static const String _tgBotUrl = 'https://t.me/Tech23123_bot';

  @override
  void initState() {
    super.initState();
    _heroCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )..forward();

    _auroraCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat(reverse: true);

    _waveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1900),
    )..repeat();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _heroCtrl.dispose();
    _auroraCtrl.dispose();
    _waveCtrl.dispose();
    super.dispose();
  }

  void _scrollToSection(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    _wheelTargetOffset = null;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      alignment: 0.08,
    );
  }

  void _onMouseWheelSignal(PointerScrollEvent event) {
    if (!_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    final base = _wheelTargetOffset ?? pos.pixels;
    final next = (base + event.scrollDelta.dy * 1.15)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent);
    _wheelTargetOffset = next;
    _scrollCtrl.animateTo(
      next,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 940;
    final horizontalPad = isDesktop ? 40.0 : 18.0;

    return Scaffold(
      backgroundColor: const Color(0xFF070810),
      body: Stack(
        children: [
          // 1. Живой многоцветный Aurora Mesh фон + тонкая архитектурная сетка (изолирован в RepaintBoundary)
          Positioned.fill(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _auroraCtrl,
                builder: (_, __) => CustomPaint(
                  painter: _AuroraMeshPainter(progress: _auroraCtrl.value),
                ),
              ),
            ),
          ),

          // 2. Основной контент
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(context, isDesktop),
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if ((n is ScrollStartNotification && n.dragDetails != null) ||
                          n is ScrollEndNotification) {
                        _wheelTargetOffset = null;
                      }
                      return false;
                    },
                    child: SingleChildScrollView(
                      controller: _scrollCtrl,
                      child: Listener(
                        onPointerSignal: (event) {
                          if (kIsWeb &&
                              event is PointerScrollEvent &&
                              event.kind == PointerDeviceKind.mouse &&
                              event.scrollDelta.dy.abs() >= 20) {
                            GestureBinding.instance.pointerSignalResolver.register(
                              event,
                              (_) => _onMouseWheelSignal(event),
                            );
                          }
                        },
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1140),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: horizontalPad,
                                vertical: isDesktop ? 42 : 22,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildHeroSection(context, isDesktop),
                                  SizedBox(height: isDesktop ? 44 : 30),

                                  // Полоса источников (Tidal / Spotify стиль разделителя)
                                  _buildSourcesTicker(),
                                  SizedBox(height: isDesktop ? 76 : 50),

                                  // Асимметричная Bento Grid возможностей
                                  Container(key: _featuresKey),
                                  _buildSectionHeader(
                                    eyebrow: 'ЭКОСИСТЕМА MUSICMATCH',
                                    title: 'Всё, что нужно для твоей музыки — в одной сетке',
                                    subtitle:
                                        'Объединили стриминг из 5 источников, умные рекомендации, плейлисты и интеграции с Telegram и Discord.',
                                  ),
                                  const SizedBox(height: 26),
                                  _buildBentoFeatures(isDesktop),

                                  SizedBox(height: isDesktop ? 86 : 54),

                                  // Блок «Своя музыка и коллекции» с обложками
                                  Container(key: _musicKey),
                                  _buildSectionHeader(
                                    eyebrow: 'СВОЯ МУЗЫКА И КОЛЛЕКЦИИ',
                                    title: 'Твоя библиотека. Все музыкальные миры.',
                                    subtitle:
                                        'Поиск по YouTube Music, SoundCloud, VK и Spotify, а также личные плейлисты без границ.',
                                  ),
                                  const SizedBox(height: 24),
                                  _buildMusicShowcaseGrid(isDesktop),

                                  SizedBox(height: isDesktop ? 86 : 54),

                                  // Приложения (Android / iOS / Telegram)
                                  Container(key: _downloadKey),
                                  _buildSectionHeader(
                                    eyebrow: 'НА ВСЕХ ПЛАТФОРМАХ',
                                    title: 'Сайт, Android, iPhone и Telegram-бот',
                                    subtitle:
                                        'Один аккаунт синхронизирует плейлисты, любимые треки и музыкальные вкусы в реальном времени.',
                                  ),
                                  const SizedBox(height: 24),
                                  _buildPlatformsGrid(isDesktop),

                                  SizedBox(height: isDesktop ? 84 : 52),

                                  // Нижний CTA
                                  _buildBottomCta(context, isDesktop),

                                  SizedBox(height: isDesktop ? 60 : 40),

                                  // Расширенная политика сайта
                                  Container(key: _policyKey),
                                  _buildFooterAndPolicy(context, isDesktop),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, bool isDesktop) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 40 : 16,
        vertical: 13,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF070810).withValues(alpha: 0.78),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1140),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [Color(0xFF1ED760), Color(0xFF00E5FF), Color(0xFF7C4DFF)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00E5FF).withValues(alpha: 0.25),
                      blurRadius: 14,
                    ),
                  ],
                ),
                child: const Icon(Icons.graphic_eq_rounded, color: Colors.black, size: 19),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'MusicMatch',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              if (isDesktop) ...[
                _NavTextButton(label: 'О сайте', onTap: () => _scrollToSection(_featuresKey)),
                _NavTextButton(label: 'Своя музыка', onTap: () => _scrollToSection(_musicKey)),
                _NavTextButton(label: 'Приложения', onTap: () => _scrollToSection(_downloadKey)),
                _NavTextButton(label: 'Политика', onTap: () => _scrollToSection(_policyKey)),
                const SizedBox(width: 10),
              ],
              TextButton(
                onPressed: () => context.go('/login'),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white70,
                  padding: EdgeInsets.symmetric(horizontal: isDesktop ? 14 : 8, vertical: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Войти',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
              const SizedBox(width: 6),
              ElevatedButton(
                onPressed: () => context.go('/login?mode=register'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  padding: EdgeInsets.symmetric(horizontal: isDesktop ? 18 : 12, vertical: 10),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'Регистрация',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroSection(BuildContext context, bool isDesktop) {
    final fadeHero = CurvedAnimation(
      parent: _heroCtrl,
      curve: const Interval(0.0, 0.78, curve: Curves.easeOutQuart),
    );
    final slideHero = Tween<Offset>(
      begin: const Offset(0, 0.08),
      end: Offset.zero,
    ).animate(fadeHero);

    final fadeMockup = CurvedAnimation(
      parent: _heroCtrl,
      curve: const Interval(0.20, 1.0, curve: Curves.easeOutQuart),
    );
    final slideMockup = Tween<Offset>(
      begin: const Offset(0.05, 0.06),
      end: Offset.zero,
    ).animate(fadeMockup);

    final leftContent = FadeTransition(
      opacity: fadeHero,
      child: SlideTransition(
        position: slideHero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PulsingStatusDot(),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Live • Web • Android • iPhone • Telegram',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Твоя музыка.\nТвои люди.',
              style: TextStyle(
                color: Colors.white,
                fontSize: isDesktop ? 58 : 38,
                fontWeight: FontWeight.w800,
                height: 1.04,
                letterSpacing: -1.6,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Атмосфера ночного концерта у тебя в браузере и смартфоне: стриминг из 5 источников, персональные рекомендации, плейлисты и выгрузка треков в Telegram и Discord.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: isDesktop ? 16.5 : 14.5,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 28),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                ElevatedButton.icon(
                  onPressed: () => context.go('/login?mode=register'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1ED760),
                    foregroundColor: Colors.black,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  label: const Text(
                    'Начать бесплатно',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _scrollToSection(_featuresKey),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.arrow_downward_rounded, size: 17),
                  label: const Text(
                    'Смотреть обзор',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            InkWell(
              onTap: () => _openExternalUrl(_releasesUrl),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.download_for_offline_outlined,
                        color: Colors.white.withValues(alpha: 0.7), size: 17),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        'Скачать приложение для Android (.apk) и iPhone (.ipa) →',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final rightShowcase = FadeTransition(
      opacity: fadeMockup,
      child: SlideTransition(
        position: slideMockup,
        child: RepaintBoundary(child: _buildFloatingStageMockup()),
      ),
    );

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(flex: 6, child: leftContent),
          const SizedBox(width: 44),
          Expanded(flex: 5, child: rightShowcase),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        leftContent,
        const SizedBox(height: 32),
        rightShowcase,
      ],
    );
  }

  /// Плавающий слоёный коллаж интерфейса (Apple Music / Spotify / Discord стиль).
  Widget _buildFloatingStageMockup() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          colors: [
            const Color(0xFF161828).withValues(alpha: 0.92),
            const Color(0xFF0C0D16).withValues(alpha: 0.95),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C4DFF).withValues(alpha: 0.18),
            blurRadius: 44,
            offset: const Offset(-10, 14),
          ),
          BoxShadow(
            color: const Color(0xFF00E5FF).withValues(alpha: 0.12),
            blurRadius: 36,
            offset: const Offset(12, -8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome_rounded, color: Color(0xFF00E5FF), size: 14),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'ВИТРИНА ИНТЕРФЕЙСА',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white60,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'Только обзор',
                  style: TextStyle(color: Colors.white70, fontSize: 10.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Обложка + Плеер
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                colors: [
                  const Color(0xFF7C4DFF).withValues(alpha: 0.22),
                  const Color(0xFF151828),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFF4D9D), Color(0xFF7C4DFF), Color(0xFF00E5FF)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: const Icon(Icons.album_rounded, color: Colors.white, size: 28),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Midnight City Lights',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Аудио-кэш M4A • Без рекламы',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white60, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    AnimatedBuilder(
                      animation: _waveCtrl,
                      builder: (_, __) {
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: List.generate(5, (i) {
                            final t = (_waveCtrl.value * 2 * math.pi) + (i * 0.95);
                            final h = 6.0 + (math.sin(t).abs() * 16.0);
                            return Container(
                              width: 3,
                              height: h,
                              margin: const EdgeInsets.symmetric(horizontal: 1.5),
                              decoration: BoxDecoration(
                                color: i.isEven ? const Color(0xFF1ED760) : const Color(0xFF00E5FF),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            );
                          }),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: 0.68,
                    minHeight: 3.5,
                    backgroundColor: Colors.white.withValues(alpha: 0.12),
                    valueColor: const AlwaysStoppedAnimation(Color(0xFF1ED760)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Нижний коллаж: Мэтч + E2E Чат
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141623),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFFF4D9D).withValues(alpha: 0.25)),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.favorite_rounded, color: Color(0xFFFF4D9D), size: 15),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '94% мэтч',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Indie • Anime OST • Phonk',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white60, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141623),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.25)),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.headphones_rounded, color: Color(0xFF00E5FF), size: 15),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Discord & TG',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Музыка в голосе и ZIP',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white60, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSourcesTicker() {
    const badges = [
      ('YouTube Music', Color(0xFFFF4D4D)),
      ('SoundCloud', Color(0xFFFF9800)),
      ('VK Music', Color(0xFF4C9AFF)),
      ('Spotify Charts', Color(0xFF1ED760)),
      ('Anime OST', Color(0xFFFF4D9D)),
      ('Discord Bot', Color(0xFF00E5FF)),
      ('Telegram ZIP', Color(0xFF7C4DFF)),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceEvenly,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 10,
        children: badges.map((b) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: b.$2, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Text(
                b.$1,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildSectionHeader({
    required String eyebrow,
    required String title,
    required String subtitle,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow,
          style: const TextStyle(
            color: Color(0xFF00E5FF),
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Text(
            subtitle,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 14.5,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }

  /// Асимметричная Bento Grid вместо однотипных одинаковых полос.
  Widget _buildBentoFeatures(bool isDesktop) {
    final tileStream = _ScrollRevealLeftCard(
      scrollController: _scrollCtrl,
      style: RevealStyle.slideLeft,
      child: _HoverGlowCard(
        accent: const Color(0xFF1ED760),
        borderRadius: 24,
        padding: const EdgeInsets.all(24),
        backgroundColor: const Color(0xFF10131F),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1ED760).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.queue_music_rounded, color: Color(0xFF1ED760), size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    '01 • СТРИМИНГ И СВОЯ МУЗЫКА',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFF1ED760),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Единый плеер из 5 источников без рекламы',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'YouTube Music, SoundCloud, VK, Spotify и умные подборки. Собирайте свои плейлисты, лайкайте и слушайте с быстрого кэша.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.68),
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 18),
            // Живой спектр волн внутри большой Bento-плитки
            Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
              ),
              child: AnimatedBuilder(
                animation: _waveCtrl,
                builder: (_, __) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: List.generate(18, (i) {
                      final t = (_waveCtrl.value * 2 * math.pi) + (i * 0.45);
                      final h = 8.0 + (math.sin(t).abs() * 20.0);
                      return Container(
                        width: 4,
                        height: h,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF1ED760), Color(0xFF00E5FF)],
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                          ),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      );
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );

    final tileMatch = _ScrollRevealLeftCard(
      scrollController: _scrollCtrl,
      delay: const Duration(milliseconds: 90),
      style: RevealStyle.zoomLift,
      child: _HoverGlowCard(
        accent: const Color(0xFFFF4D9D),
        borderRadius: 24,
        padding: const EdgeInsets.all(24),
        backgroundColor: const Color(0xFF151122),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF4D9D).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.favorite_rounded, color: Color(0xFFFF4D9D), size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    '02 • МЭТЧ ПО ВКУСУ',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFFFF4D9D),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Музыкальное ДНК (обновляется)',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Анализируем любимые жанры, артистов и треки — собираем точные рекомендации и готовим обновлённый раздел знакомств.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.68),
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: const [
                _MiniTagChip(label: '94% Match', color: Color(0xFFFF4D9D)),
                _MiniTagChip(label: 'Rock & Indie', color: Color(0xFF7C4DFF)),
                _MiniTagChip(label: 'Anime OST', color: Color(0xFF00E5FF)),
              ],
            ),
          ],
        ),
      ),
    );

    final tileE2E = _ScrollRevealLeftCard(
      scrollController: _scrollCtrl,
      delay: const Duration(milliseconds: 110),
      style: RevealStyle.flip3D,
      child: _HoverGlowCard(
        accent: const Color(0xFF00E5FF),
        borderRadius: 24,
        padding: const EdgeInsets.all(24),
        backgroundColor: const Color(0xFF0E1624),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00E5FF).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.verified_user_rounded, color: Color(0xFF00E5FF), size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    '03 • DISCORD-БОТ',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFF00E5FF),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Музыка в голосовых каналах',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Включайте любимые треки и плейлисты прямо в Discord-сервере в один клик с веб-сайта или телефона.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.68),
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );

    final tileTelegram = _ScrollRevealLeftCard(
      scrollController: _scrollCtrl,
      delay: const Duration(milliseconds: 140),
      style: RevealStyle.floatUp,
      child: _HoverGlowCard(
        accent: const Color(0xFF7C4DFF),
        borderRadius: 24,
        padding: const EdgeInsets.all(24),
        backgroundColor: const Color(0xFF121024),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF7C4DFF).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.send_rounded, color: Color(0xFF7C4DFF), size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    '04 • TELEGRAM-БОТ И ЭКСПОРТ',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFFB388FF),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Выгрузка треков и плейлистов в Telegram (MP3 / ZIP)',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Привяжите @Tech23123_bot: отправляйте треки с сайта и выгружайте целые плейлисты одним ZIP-архивом с живыми статусами.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.68),
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );

    if (isDesktop) {
      return Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 7, child: tileStream),
              const SizedBox(width: 16),
              Expanded(flex: 5, child: tileMatch),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: tileE2E),
              const SizedBox(width: 16),
              Expanded(flex: 7, child: tileTelegram),
            ],
          ),
        ],
      );
    }

    return Column(
      children: [
        tileStream,
        const SizedBox(height: 14),
        tileMatch,
        const SizedBox(height: 14),
        tileE2E,
        const SizedBox(height: 14),
        tileTelegram,
      ],
    );
  }

  Widget _buildMusicShowcaseGrid(bool isDesktop) {
    const collections = [
      (
        title: 'Чарты и новинки',
        sub: '350+ треков из YouTube, Spotify и VK',
        icon: Icons.trending_up_rounded,
        c1: Color(0xFF1ED760),
        c2: Color(0xFF0A4D3C),
        style: RevealStyle.zoomLift,
      ),
      (
        title: 'Anime & OST',
        sub: 'Опенинги и культовые саундтреки',
        icon: Icons.movie_filter_rounded,
        c1: Color(0xFFFF4D9D),
        c2: Color(0xFF4A123B),
        style: RevealStyle.floatUp,
      ),
      (
        title: 'Мои плейлисты',
        sub: 'Личные коллекции и избранное',
        icon: Icons.playlist_play_rounded,
        c1: Color(0xFF7C4DFF),
        c2: Color(0xFF21164F),
        style: RevealStyle.flip3D,
      ),
      (
        title: 'SoundCloud Vibe',
        sub: 'Редкие ремиксы, фонк и лоу-фай',
        icon: Icons.waves_rounded,
        c1: Color(0xFFFF9800),
        c2: Color(0xFF4F2407),
        style: RevealStyle.slideLeft,
      ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: isDesktop ? 4 : 2,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        mainAxisExtent: isDesktop ? 196 : 196,
      ),
      itemCount: collections.length,
      itemBuilder: (_, idx) {
        final item = collections[idx];
        return _ScrollRevealLeftCard(
          scrollController: _scrollCtrl,
          delay: Duration(milliseconds: idx * 80),
          style: item.style,
          child: _HoverGlowCard(
            accent: item.c1,
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            backgroundColor: const Color(0xFF10121C),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Градиентная мини-обложка коллекции в стиле Apple Music / Spotify
                Container(
                  height: 76,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      colors: [item.c1.withValues(alpha: 0.85), item.c2],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Center(
                    child: Icon(item.icon, color: Colors.white, size: 32),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlatformsGrid(bool isDesktop) {
    final platforms = [
      (
        title: 'Android (.apk)',
        subtitle: 'Нативное приложение с фоновым плеером и уведомлениями.',
        icon: Icons.android_rounded,
        accent: const Color(0xFF1ED760),
        style: RevealStyle.zoomLift,
        btnLabel: 'Скачать APK',
        onTap: () => _openExternalUrl(_releasesUrl),
      ),
      (
        title: 'iPhone / iOS (.ipa)',
        subtitle: 'IPA для AltStore / SideStore или веб-приложение в Safari.',
        icon: Icons.phone_iphone_rounded,
        accent: const Color(0xFF00E5FF),
        style: RevealStyle.floatUp,
        btnLabel: 'Скачать IPA',
        onTap: () => _openExternalUrl(_releasesUrl),
      ),
      (
        title: 'Telegram-бот',
        subtitle: 'Поиск треков и выгрузка ваших плейлистов в MP3/M4A или ZIP.',
        icon: Icons.telegram_rounded,
        accent: const Color(0xFF7C4DFF),
        style: RevealStyle.flip3D,
        btnLabel: 'Открыть @Tech23123_bot',
        onTap: () => _openExternalUrl(_tgBotUrl),
      ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: isDesktop ? 3 : 1,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        mainAxisExtent: 192,
      ),
      itemCount: platforms.length,
      itemBuilder: (_, idx) {
        final p = platforms[idx];
        return _ScrollRevealLeftCard(
          scrollController: _scrollCtrl,
          delay: Duration(milliseconds: idx * 90),
          style: p.style,
          child: _HoverGlowCard(
            accent: p.accent,
            borderRadius: 20,
            padding: const EdgeInsets.all(20),
            backgroundColor: const Color(0xFF10121C),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(p.icon, color: p.accent, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            p.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      p.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.62),
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
                OutlinedButton(
                  onPressed: p.onTap,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: p.accent.withValues(alpha: 0.45)),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  child: Text(p.btnLabel, style: const TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomCta(BuildContext context, bool isDesktop) {
    return _ScrollRevealLeftCard(
      scrollController: _scrollCtrl,
      delay: const Duration(milliseconds: 60),
      style: RevealStyle.zoomLift,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(
          horizontal: isDesktop ? 40 : 22,
          vertical: isDesktop ? 36 : 26,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(
            colors: [
              const Color(0xFF1ED760).withValues(alpha: 0.16),
              const Color(0xFF00E5FF).withValues(alpha: 0.12),
              const Color(0xFF7C4DFF).withValues(alpha: 0.18),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 20,
          runSpacing: 18,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Готовы открыть свою музыку?',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Создайте профиль за 30 секунд — бесплатно и без назойливой рекламы.',
                  style: TextStyle(color: Colors.white70, fontSize: 13.5),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                ElevatedButton(
                  onPressed: () => context.go('/login?mode=register'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Создать аккаунт',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                OutlinedButton(
                  onPressed: () => context.go('/login'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('Войти'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooterAndPolicy(BuildContext context, bool isDesktop) {
    const guarantees = [
      (Icons.shield_outlined, 'Защищённые сессии и минимум данных'),
      (Icons.visibility_off_outlined, 'Нет рекламных трекеров и продажи данных'),
      (Icons.location_off_outlined, 'Не запрашиваем геолокацию и контакты'),
      (Icons.delete_sweep_outlined, 'Полное удаление аккаунта и истории'),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(top: 28, bottom: 20),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: guarantees.map((g) {
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(g.$1, color: const Color(0xFF1ED760), size: 15),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        g.$2,
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Политика и правовая информация MusicMatch',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Данные профиля защищены, медиапотоки агрегируются из открытых источников без рекламных трекеров.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _showLegalDialog(
                      context,
                      title: 'Политика конфиденциальности MusicMatch',
                      sections: _privacySections,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.privacy_tip_outlined, size: 16),
                    label: const Text('Политика конфиденциальности', style: TextStyle(fontSize: 12.5)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _showLegalDialog(
                      context,
                      title: 'Пользовательское соглашение и DMCA',
                      sections: _termsSections,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.description_outlined, size: 16),
                    label: const Text('Условия использования', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              Text(
                '© 2026 MusicMatch. Все права соблюдены.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.38), fontSize: 12),
              ),
              Text(
                'v1.0.0 • Редакция от 22.11.2026',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showLegalDialog(
    BuildContext context, {
    required String title,
    required List<(String, String)> sections,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF10121B),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 600),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, color: Colors.white60),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Divider(color: Colors.white12),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: sections.map((s) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.$1,
                                style: const TextStyle(
                                  color: Color(0xFF1ED760),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                s.$2,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Понятно', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const List<(String, String)> _privacySections = [
    (
      '1. Общие положения',
      'Настоящая Политика конфиденциальности регулирует порядок обработки и защиты данных пользователей веб-платформы MusicMatch, мобильных приложений для Android и iOS, а также официального Telegram-бота @Tech23123_bot. Регистрируясь в сервисе, вы подтверждаете согласие с данными условиями.',
    ),
    (
      '2. Какие данные мы собираем',
      'Мы обрабатываем только минимально необходимый объём сведений: email для авторизации и восстановления доступа, уникальный логин (username), отображаемое имя, аватар, описание профиля, музыкальные предпочтения (жанры/артисты), лайки, свайпы мэтча и созданные вами плейлисты. Мы не запрашиваем паспортные данные, платёжные реквизиты, точную GPS-геолокацию или доступ к вашей телефонной книге.',
    ),
    (
      '3. Сквозное шифрование чатов (E2E)',
      'Личная переписка в MusicMatch защищена сквозным шифрованием на стороне клиента (X25519 + AES-GCM). Приватные ключи генерируются и хранятся исключительно на вашем устройстве. Сервер хранит только публичный ключ профиля для обмена и передаёт зашифрованный payload без возможности чтения содержимого сообщений.',
    ),
    (
      '4. Разрешения приложений (Android / iOS / Web)',
      'Мобильные приложения запрашивают только базовые разрешения: доступ в интернет для стриминга, фоновый режим воспроизведения и медиауведомления на экране блокировки, а также доступ к конкретным выбранным вами файлам при добровольной отправке фото/аудио в чат или смене аватара. Приложение не собирает фоновую телеметрию и не считывает другие приложения.',
    ),
    (
      '5. Локальное хранилище, сессии и безопасность',
      'Токен авторизации (JWT), локальные ключи шифрования, история поиска и кэш чатов сохраняются в защищённом локальном хранилище устройства (Hive / LocalStorage). При выходе из аккаунта, смене пароля, блокировке или принудительном завершении сессии администратором токен отзывается на сервере мгновенно, а локальные данные сессии очищаются.',
    ),
    (
      '6. Интеграция с Telegram и внешними сервисами',
      'При добровольной привязке Telegram-бота сохраняется идентификатор вашего Telegram-чата исключительно для отправки заказанных вами треков, плейлистов (включая ZIP-архивы) и сервисных уведомлений. Вы можете отвязать бота в любой момент в настройках профиля. Мы не передаём данные рекламным сетям и брокерам данных.',
    ),
    (
      '7. Сроки хранения и полное удаление данных',
      'Данные профиля хранятся до тех пор, пока активен ваш аккаунт. Вы можете в любой момент запросить полное удаление аккаунта — при этом профиль, лайки, плейлисты, привязки ботов и связанные записи полностью стираются из базы данных сервера.',
    ),
    (
      '8. Возрастные ограничения и связь',
      'Сервис предназначен для пользователей старше 16 лет. По вопросам конфиденциальности, удаления данных или безопасности вы можете обратиться к администрации проекта через официальный канал поддержки.',
    ),
  ];

  static const List<(String, String)> _termsSections = [
    (
      '1. Назначение и статус сервиса',
      'MusicMatch является медиа- и социальной платформой для поиска общедоступных музыкальных композиций, формирования персональных плейлистов, подбора пользователей со схожими музыкальными вкусами и приватного общения.',
    ),
    (
      '2. Сторонние аудиоисточники и политика DMCA',
      'MusicMatch не является музыкальным лейблом и не продаёт аудиозаписи. Метаданные и потоки индексируются из открытых сторонних платформ (YouTube Music, SoundCloud, VK, Spotify). Для ускорения загрузки и снижения нагрузки сервер может временно кэшировать фрагменты/файлы аудиопотоков в ограниченном кольцевом кэше с автоматическим вытеснением. Если вы являетесь правообладателем и считаете, что конкретный материал нарушает ваши права, направьте обращение с указанием идентификатора трека — он будет исключён из кэша и выдачи.',
    ),
    (
      '3. Правила поведения пользователей',
      'Внутри сервиса строго запрещены: массовый спам, флуд и автоматизированная накрутка; распространение вредоносных файлов, фишинговых ссылок и шок-контента; оскорбления, травля и выдача себя за администрацию; попытки обхода ограничений, парсинга закрытых API или нарушения работы серверов.',
    ),
    (
      '4. Модерация, блокировки и отзыв доступа',
      'Администрация оставляет за собой право принудительно завершить активную сессию (kick), временно ограничить доступ, заблокировать или полностью удалить аккаунт пользователя при нарушении настоящих Условий или угрозе безопасности платформы.',
    ),
    (
      '5. Использование приложений для Android и iOS',
      'Официальные сборки распространяются через веб-сайт и раздел GitHub Releases. Версия для iOS (.ipa) без подписи App Store предназначена для установки через персональные менеджеры пакетов (AltStore, SideStore, Sideloadly) или использования в виде веб-приложения (PWA) в Safari.',
    ),
    (
      '6. Ограничение ответственности',
      'Сервис предоставляется по принципу «как есть» (AS IS). Стабильность и доступность отдельных внешних аудиоисточников зависит от политик, сетевых ограничений и технических работ на стороне третьих сервисов.',
    ),
    (
      '7. Обновление условий',
      'Актуальная редакция Политики и Условий всегда доступна на вступительной странице сайта. Продолжение использования сервиса после обновления условий означает согласие с новой редакцией.',
    ),
  ];
}

/// Дышащий 4-цветный Aurora Mesh градиент + тонкая архитектурная сетка на фоне.
class _AuroraMeshPainter extends CustomPainter {
  final double progress;

  const _AuroraMeshPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Глубокая база (space navy вместо плоского чёрного)
    final basePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF070811),
          Color(0xFF0C0E1B),
          Color(0xFF070910),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, basePaint);

    // 2. Плавное дыхание четырёх Aurora-облаков
    final shift = math.sin(progress * math.pi);

    void drawOrb(Offset center, double radius, Color color) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      final p = Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0.0)],
          stops: const [0.0, 1.0],
        ).createShader(rect);
      canvas.drawCircle(center, radius, p);
    }

    drawOrb(
      Offset(size.width * (0.14 + 0.06 * shift), size.height * 0.14),
      size.shortestSide * 0.62,
      const Color(0xFF7C4DFF).withValues(alpha: 0.22),
    );
    drawOrb(
      Offset(size.width * (0.86 - 0.05 * shift), size.height * 0.20),
      size.shortestSide * 0.54,
      const Color(0xFF00E5FF).withValues(alpha: 0.16),
    );
    drawOrb(
      Offset(size.width * (0.28 + 0.04 * shift), size.height * 0.66),
      size.shortestSide * 0.56,
      const Color(0xFF1ED760).withValues(alpha: 0.11),
    );
    drawOrb(
      Offset(size.width * (0.78 - 0.04 * shift), size.height * 0.84),
      size.shortestSide * 0.52,
      const Color(0xFFFF4D9D).withValues(alpha: 0.12),
    );

    // 3. Едва заметная архитектурная сетка (Linear / Tidal эффект глубины)
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.024)
      ..strokeWidth = 1.0;
    const step = 64.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AuroraMeshPainter oldDelegate) =>
      (oldDelegate.progress - progress).abs() > 0.002;
}

class _PulsingStatusDot extends StatefulWidget {
  const _PulsingStatusDot();

  @override
  State<_PulsingStatusDot> createState() => _PulsingStatusDotState();
}

class _PulsingStatusDotState extends State<_PulsingStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        final glow = 4.0 + (_ctrl.value * 6.0);
        return Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: const Color(0xFF1ED760),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF1ED760).withValues(alpha: 0.65),
                blurRadius: glow,
                spreadRadius: 1,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MiniTagChip extends StatelessWidget {
  final String label;
  final Color color;

  const _MiniTagChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _NavTextButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _NavTextButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white70,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      child: Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
    );
  }
}

enum RevealStyle { slideLeft, zoomLift, flip3D, floatUp }

/// Карточка с разными стилями плавного появления при попадании в область видимости.
class _ScrollRevealLeftCard extends StatefulWidget {
  final ScrollController scrollController;
  final Widget child;
  final Duration delay;
  final RevealStyle style;

  const _ScrollRevealLeftCard({
    required this.scrollController,
    required this.child,
    this.delay = Duration.zero,
    this.style = RevealStyle.slideLeft,
  });

  @override
  State<_ScrollRevealLeftCard> createState() => _ScrollRevealLeftCardState();
}

class _ScrollRevealLeftCardState extends State<_ScrollRevealLeftCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final Animation<double> _curved;
  bool _revealed = false;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 740),
    );
    _curved = CurvedAnimation(parent: _anim, curve: Curves.easeOutQuart);

    widget.scrollController.addListener(_checkVisibility);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisibility());
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    widget.scrollController.removeListener(_checkVisibility);
    _anim.dispose();
    super.dispose();
  }

  void _checkVisibility() {
    if (_revealed || !mounted) return;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final topLeft = renderObject.localToGlobal(Offset.zero);
    final viewportHeight = MediaQuery.sizeOf(context).height;

    if (topLeft.dy <= viewportHeight * 0.94) {
      _revealed = true;
      widget.scrollController.removeListener(_checkVisibility);
      if (widget.delay == Duration.zero) {
        _anim.forward();
      } else {
        _delayTimer = Timer(widget.delay, () {
          if (mounted) _anim.forward();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        final t = _curved.value;
        final opacity = t.clamp(0.0, 1.0);
        Widget transformed = child!;

        switch (widget.style) {
          case RevealStyle.slideLeft:
            final dx = (1.0 - t) * -36.0;
            final scale = 0.97 + (0.03 * t);
            transformed = Transform.translate(
              offset: Offset(dx, 0),
              child: Transform.scale(scale: scale, child: transformed),
            );
          case RevealStyle.zoomLift:
            final dy = (1.0 - t) * 26.0;
            final scale = 0.90 + (0.10 * t);
            transformed = Transform.translate(
              offset: Offset(0, dy),
              child: Transform.scale(scale: scale, child: transformed),
            );
          case RevealStyle.flip3D:
            final dy = (1.0 - t) * 20.0;
            final angle = (1.0 - t) * 0.16;
            final matrix = Matrix4.identity()
              ..setEntry(3, 2, 0.001)
              ..rotateX(angle);
            transformed = Transform.translate(
              offset: Offset(0, dy),
              child: Transform(
                alignment: Alignment.center,
                transform: matrix,
                child: transformed,
              ),
            );
          case RevealStyle.floatUp:
            final dy = (1.0 - t) * 34.0;
            final scale = 0.95 + (0.05 * t);
            transformed = Transform.translate(
              offset: Offset(0, dy),
              child: Transform.scale(scale: scale, child: transformed),
            );
        }

        return Opacity(opacity: opacity, child: transformed);
      },
      child: RepaintBoundary(child: widget.child),
    );
  }
}

/// Карточка с мягким свечением границы и лёгким подъёмом при наведении курсора.
class _HoverGlowCard extends StatefulWidget {
  final Color accent;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final Color backgroundColor;
  final Widget child;

  const _HoverGlowCard({
    required this.accent,
    required this.borderRadius,
    required this.padding,
    this.backgroundColor = const Color(0xFF0E0E14),
    required this.child,
  });

  @override
  State<_HoverGlowCard> createState() => _HoverGlowCardState();
}

class _HoverGlowCardState extends State<_HoverGlowCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: double.infinity,
        padding: widget.padding,
        transform: Matrix4.translationValues(0, _hovered ? -3.0 : 0.0, 0),
        decoration: BoxDecoration(
          color: widget.backgroundColor,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(
            color: _hovered
                ? widget.accent.withValues(alpha: 0.48)
                : Colors.white.withValues(alpha: 0.10),
          ),
          boxShadow: _hovered
              ? [
                  BoxShadow(
                    color: widget.accent.withValues(alpha: 0.18),
                    blurRadius: 26,
                    offset: const Offset(0, 10),
                  ),
                ]
              : const [],
        ),
        child: widget.child,
      ),
    );
  }
}
