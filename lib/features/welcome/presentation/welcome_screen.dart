// ============================================================
// ВСТУПИТЕЛЬНЫЙ ЭКРАН (WELCOME / LANDING PAGE — EDITORIAL DARK)
// Чистая типографика, глубокий графит, минимум визуального шума.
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
  final GlobalKey _platformsKey = GlobalKey();
  final GlobalKey _policyKey = GlobalKey();

  late final AnimationController _heroCtrl;
  late final AnimationController _waveCtrl;
  late final AnimationController _progressCtrl;
  double? _wheelTargetOffset;

  bool _previewPlaying = true;
  int _previewTrackIdx = 0;
  static const List<(String title, String sub)> _previewTracks = [
    ('Midnight City Lights', 'Моя Волна · Без рекламы'),
    ('Night Drive Radio', 'YouTube · VK · SoundCloud'),
    ('Late Focus Mix', 'Spotify Charts · Без границ'),
  ];

  static const String _releasesUrl =
      'https://github.com/kirillfominyx3-hub/MusicMatch_SKD/releases/latest';
  static const String _tgBotUrl = 'https://t.me/Tech23123_bot';

  static const Color _bg = Color(0xFF0A0A0D);
  static const Color _surface = Color(0xFF131318);
  static const Color _surfaceElevated = Color(0xFF18181F);

  @override
  void initState() {
    super.initState();
    _heroCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 780),
    )..forward();
    _waveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    _progressCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 28),
      value: 0.42,
    )..repeat();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _heroCtrl.dispose();
    _waveCtrl.dispose();
    _progressCtrl.dispose();
    super.dispose();
  }

  void _togglePreviewPlay() {
    setState(() {
      _previewPlaying = !_previewPlaying;
      if (_previewPlaying) {
        _waveCtrl.repeat();
        _progressCtrl.repeat();
      } else {
        _waveCtrl.stop();
        _progressCtrl.stop();
      }
    });
  }

  void _nextPreviewTrack() {
    setState(() {
      _previewTrackIdx = (_previewTrackIdx + 1) % _previewTracks.length;
      _progressCtrl.value = 0.08;
      if (!_previewPlaying) {
        _previewPlaying = true;
        _waveCtrl.repeat();
      }
      _progressCtrl.repeat();
    });
  }

  void _scrollToSection(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    _wheelTargetOffset = null;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      alignment: 0.06,
    );
  }

  void _onMouseWheelSignal(PointerScrollEvent event) {
    if (!_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    final base = _wheelTargetOffset ?? pos.pixels;
    final next = (base + event.scrollDelta.dy * 1.1)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent);
    _wheelTargetOffset = next;
    _scrollCtrl.animateTo(
      next,
      duration: const Duration(milliseconds: 220),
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
    final isDesktop = width >= 920;
    final horizontalPad = isDesktop ? 40.0 : 18.0;

    return Scaffold(
      backgroundColor: _bg,
      body: Stack(
        children: [
          // Спокойный атмосферный фон (единичный слой, 0 лагов GPU)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.65, -0.75),
                      radius: 1.15,
                      colors: [
                        Colors.white.withValues(alpha: 0.055),
                        const Color(0xFF6366F1).withValues(alpha: 0.03),
                        _bg,
                      ],
                      stops: const [0.0, 0.35, 1.0],
                    ),
                  ),
                ),
              ),
            ),
          ),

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
                    child: SelectionArea(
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
                            constraints: const BoxConstraints(maxWidth: 1120),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: horizontalPad,
                                vertical: isDesktop ? 48 : 24,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildHeroSection(context, isDesktop),
                                  SizedBox(height: isDesktop ? 44 : 30),
                                  _buildSourcesStrip(),
                                  SizedBox(height: isDesktop ? 84 : 56),

                                  Container(key: _featuresKey),
                                  _buildSectionHeader(
                                    eyebrow: 'ВОЗМОЖНОСТИ',
                                    title: 'Всё для музыки — без лишнего шума',
                                    subtitle:
                                        'Стриминг из нескольких источников, умные подборки, плейлисты и удобные боты для Telegram и Discord.',
                                  ),
                                  const SizedBox(height: 28),
                                  _buildFeaturesGrid(isDesktop),

                                  SizedBox(height: isDesktop ? 88 : 56),

                                  Container(key: _platformsKey),
                                  _buildSectionHeader(
                                    eyebrow: 'ПЛАТФОРМЫ',
                                    title: 'Один аккаунт везде',
                                    subtitle:
                                        'Веб, Android, iPhone и Telegram-бот синхронизируют любимые треки, плейлисты и вкусы автоматически.',
                                  ),
                                  const SizedBox(height: 28),
                                  _buildPlatformsGrid(isDesktop),

                                  SizedBox(height: isDesktop ? 88 : 56),
                                  _buildBottomCta(context, isDesktop),

                                  SizedBox(height: isDesktop ? 64 : 44),
                                  Container(key: _policyKey),
                                  _buildFooterAndPolicy(isDesktop),
                                ],
                              ),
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
        vertical: 14,
      ),
      decoration: BoxDecoration(
        color: _bg.withValues(alpha: 0.86),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.graphic_eq_rounded,
                  color: _bg,
                  size: 17,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'MusicMatch',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              if (isDesktop) ...[
                _NavTextButton(
                  label: 'Возможности',
                  onTap: () => _scrollToSection(_featuresKey),
                ),
                _NavTextButton(
                  label: 'Платформы',
                  onTap: () => _scrollToSection(_platformsKey),
                ),
                _NavTextButton(
                  label: 'Политика',
                  onTap: () => _scrollToSection(_policyKey),
                ),
                const SizedBox(width: 12),
              ],
              TextButton(
                onPressed: () => context.go('/login'),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white70,
                  padding: EdgeInsets.symmetric(
                    horizontal: isDesktop ? 14 : 8,
                    vertical: 8,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Войти',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () => context.go('/login?mode=register'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: _bg,
                  elevation: 0,
                  padding: EdgeInsets.symmetric(
                    horizontal: isDesktop ? 18 : 13,
                    vertical: 10,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'Начать',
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
    final fade = CurvedAnimation(
      parent: _heroCtrl,
      curve: const Interval(0.0, 0.85, curve: Curves.easeOutCubic),
    );
    final slide = Tween<Offset>(
      begin: const Offset(0, 0.05),
      end: Offset.zero,
    ).animate(fade);

    final left = FadeTransition(
      opacity: fade,
      child: SlideTransition(
        position: slide,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'WEB · ANDROID · IOS · TELEGRAM',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.45),
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 18),
            _TypewriterHeadline(
              title: 'Твоя музыка.\nБез лишнего.',
              subtitle:
                  'Единый плеер с каталогами YouTube Music, SoundCloud, VK и Spotify. Персональные подборки, плейлисты и выгрузка треков прямо в Telegram и Discord.',
              titleStyle: TextStyle(
                color: Colors.white,
                fontSize: isDesktop ? 62 : 40,
                fontWeight: FontWeight.w800,
                height: 1.03,
                letterSpacing: -2.0,
              ),
              subtitleStyle: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: isDesktop ? 16 : 14.5,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 30),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                ElevatedButton(
                  onPressed: () => context.go('/login?mode=register'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _bg,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 26,
                      vertical: 16,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.play_arrow_rounded, size: 20),
                      SizedBox(width: 6),
                      Text(
                        'Начать бесплатно',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => _scrollToSection(_featuresKey),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white.withValues(alpha: 0.85),
                    backgroundColor: Colors.white.withValues(alpha: 0.07),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 16,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Подробнее',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            InkWell(
              onTap: () => _openExternalUrl(_releasesUrl),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.download_rounded,
                      color: Colors.white.withValues(alpha: 0.5),
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Скачать Android (.apk) и iOS (.ipa)',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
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

    final right = FadeTransition(
      opacity: fade,
      child: SelectionContainer.disabled(
        child: RepaintBoundary(child: _buildPreviewCard()),
      ),
    );

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(flex: 6, child: left),
          const SizedBox(width: 48),
          Expanded(flex: 5, child: right),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        left,
        const SizedBox(height: 36),
        right,
      ],
    );
  }

  /// Интерактивная editorial-карточка предпросмотра плеера.
  Widget _buildPreviewCard() {
    final track = _previewTracks[_previewTrackIdx];

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: _previewPlaying
                      ? const Color(0xFF1ED760)
                      : Colors.white.withValues(alpha: 0.35),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _previewPlaying ? 'СЕЙЧАС ИГРАЕТ' : 'НА ПАУЗЕ',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const Spacer(),
              AnimatedBuilder(
                animation: _waveCtrl,
                builder: (_, __) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: List.generate(4, (i) {
                      final t = (_waveCtrl.value * 2 * math.pi) + (i * 0.9);
                      final h = _previewPlaying
                          ? 4.0 + (math.sin(t).abs() * 11.0)
                          : 4.0;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        width: 2.5,
                        height: h,
                        margin: const EdgeInsets.only(left: 2.5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(
                            alpha: _previewPlaying ? 0.72 : 0.32,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      );
                    }),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _surfaceElevated,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _nextPreviewTrack,
                          child: Row(
                            children: [
                              Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  gradient: const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Color(0xFF2B2E3B),
                                      Color(0xFF171820),
                                    ],
                                  ),
                                ),
                                child: Icon(
                                  Icons.music_note_rounded,
                                  color: Colors.white.withValues(alpha: 0.72),
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.$1,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      track.$2,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color:
                                            Colors.white.withValues(alpha: 0.48),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Material(
                        color: Colors.white,
                        shape: const CircleBorder(),
                        child: InkWell(
                          onTap: _togglePreviewPlay,
                          customBorder: const CircleBorder(),
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: Icon(
                              _previewPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: _bg,
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    return MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (details) {
                          final fraction =
                              (details.localPosition.dx / constraints.maxWidth)
                                  .clamp(0.0, 1.0);
                          _progressCtrl.value = fraction;
                          if (_previewPlaying) {
                            _progressCtrl.repeat();
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: AnimatedBuilder(
                            animation: _progressCtrl,
                            builder: (_, __) => ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: _progressCtrl.value,
                                minHeight: 3.5,
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.12),
                                valueColor: const AlwaysStoppedAnimation(
                                  Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _PreviewStatTile(
                  label: 'Источники',
                  value: 'YouTube, VK, SC, Spotify',
                  onTap: () => _scrollToSection(_featuresKey),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _PreviewStatTile(
                  label: 'Интеграции',
                  value: 'Telegram-бот и Discord',
                  onTap: () => _scrollToSection(_platformsKey),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSourcesStrip() {
    const items = [
      ('YouTube Music', Color(0xFFFF5A5A)),
      ('SoundCloud', Color(0xFFFF7A33)),
      ('VK Музыка', Color(0xFF4C9BFF)),
      ('Spotify Charts', Color(0xFF1ED760)),
      ('Discord Bot', Color(0xFF9EA4B8)),
      ('Telegram Bot', Color(0xFF53BDEB)),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        spacing: 24,
        runSpacing: 12,
        children: items.map((item) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: item.$2,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                item.$1,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.62),
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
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
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.42),
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.9,
            height: 1.12,
          ),
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Text(
            subtitle,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.56),
              fontSize: 14.5,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeaturesGrid(bool isDesktop) {
    final cards = [
      const _EditorialFeatureCard(
        icon: Icons.library_music_rounded,
        title: 'Единый каталог',
        description:
            'Ищите и слушайте треки из YouTube Music, SoundCloud, VK Музыки и Spotify в одной ленте без переключения между приложениями.',
      ),
      const _EditorialFeatureCard(
        icon: Icons.auto_awesome_rounded,
        title: 'Моя Волна и ИИ-плейлисты',
        description:
            'Персональный поток под ваши жанры и любимых артистов, а также быстрая сборка плейлиста по настроению или запросу.',
      ),
      const _EditorialFeatureCard(
        icon: Icons.send_rounded,
        title: 'Telegram-бот',
        description:
            'Скачивание треков и видео прямо в чат, выбор качества с учётом лимита и выгрузка плейлистов.',
      ),
      const _EditorialFeatureCard(
        icon: Icons.headset_mic_rounded,
        title: 'Discord-бот',
        description:
            'Включайте любимые треки и плейлисты прямо в голосовом канале с управлением из чата.',
      ),
    ];

    if (isDesktop) {
      return Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: cards[0]),
              const SizedBox(width: 14),
              Expanded(child: cards[1]),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: cards[2]),
              const SizedBox(width: 14),
              Expanded(child: cards[3]),
            ],
          ),
        ],
      );
    }

    return Column(
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          cards[i],
          if (i < cards.length - 1) const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildPlatformsGrid(bool isDesktop) {
    final items = [
      _PlatformTile(
        icon: Icons.public_rounded,
        title: 'Веб-приложение',
        subtitle: 'Работает в любом браузере без установки.',
        actionLabel: 'Открыть',
        onTap: () => context.go('/login'),
      ),
      _PlatformTile(
        icon: Icons.android_rounded,
        title: 'Android & iOS',
        subtitle: 'Фоновое воспроизведение и единая библиотека.',
        actionLabel: 'Релизы',
        onTap: () => _openExternalUrl(_releasesUrl),
      ),
      _PlatformTile(
        icon: Icons.telegram_rounded,
        title: 'Telegram-бот',
        subtitle: 'Быстрая загрузка аудио и видео в высоком качестве.',
        actionLabel: 'Перейти',
        onTap: () => _openExternalUrl(_tgBotUrl),
      ),
    ];

    if (isDesktop) {
      return Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            Expanded(child: items[i]),
            if (i < items.length - 1) const SizedBox(width: 14),
          ],
        ],
      );
    }

    return Column(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          items[i],
          if (i < items.length - 1) const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildBottomCta(BuildContext context, bool isDesktop) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isDesktop ? 36 : 24),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: isDesktop
          ? Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Готов послушать?',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.7,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Регистрация занимает пару секунд — сразу откроется лента, Моя Волна и плейлисты.',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.56),
                          fontSize: 14.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                ElevatedButton(
                  onPressed: () => context.go('/login?mode=register'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _bg,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 16,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Создать аккаунт',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Готов послушать?',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Регистрация занимает пару секунд — сразу откроется лента и плейлисты.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.56),
                    fontSize: 13.5,
                  ),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: () => context.go('/login?mode=register'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _bg,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 14,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Создать аккаунт',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildFooterAndPolicy(bool isDesktop) {
    const guarantees = [
      (Icons.shield_outlined, 'Защищённые сессии и минимум данных'),
      (Icons.visibility_off_outlined, 'Нет рекламных трекеров и продажи данных'),
      (Icons.location_off_outlined, 'Не запрашиваем геолокацию и контакты'),
      (Icons.delete_sweep_outlined, 'Полное удаление аккаунта и истории'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Divider(color: Colors.white.withValues(alpha: 0.08), height: 1),
        const SizedBox(height: 28),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: guarantees.map((g) {
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.07),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    g.$1,
                    color: Colors.white.withValues(alpha: 0.72),
                    size: 14.5,
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      g.$2,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 24),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 18,
          runSpacing: 14,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ПОЛИТИКА И ПРАВОВАЯ ИНФОРМАЦИЯ',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.42),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.3,
                  ),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Text(
                    'Данные профиля защищены, переписка шифруется E2E на устройстве, а аудиопотоки агрегируются из открытых источников без рекламных трекеров.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.52),
                      fontSize: 12.5,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => _showLegalDialog(
                    context,
                    title: 'Политика конфиденциальности MusicMatch',
                    sections: _privacySections,
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.07),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 10,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.privacy_tip_outlined, size: 16),
                  label: const Text(
                    'Политика конфиденциальности',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _showLegalDialog(
                    context,
                    title: 'Пользовательское соглашение и DMCA',
                    sections: _termsSections,
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.07),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 10,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.description_outlined, size: 16),
                  label: const Text(
                    'Условия использования',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 24),
        Wrap(
          spacing: 18,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              '© 2026 MusicMatch. Все права соблюдены.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.36),
                fontSize: 12,
              ),
            ),
            InkWell(
              onTap: () => _openExternalUrl(_tgBotUrl),
              child: Text(
                'Telegram-бот',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.52),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Text(
              'v1.0.0 · Редакция от 22.11.2026',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.32),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ],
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
        backgroundColor: _surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 600),
          child: Padding(
            padding: const EdgeInsets.all(24),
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
                          fontSize: 18.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: Icon(
                        Icons.close_rounded,
                        color: Colors.white.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Divider(color: Colors.white.withValues(alpha: 0.08), height: 1),
                const SizedBox(height: 14),
                Flexible(
                  child: SelectionArea(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: sections.map((s) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.$1,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  s.$2,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.6),
                                    fontSize: 13,
                                    height: 1.55,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: _bg,
                      elevation: 0,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text(
                      'Понятно',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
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

/// Живой эффект печати текста для Hero-заголовка и подзаголовка.
/// Резервирует полную высоту заранее, чтобы кнопки снизу не прыгали.
class _TypewriterHeadline extends StatefulWidget {
  final String title;
  final String subtitle;
  final TextStyle titleStyle;
  final TextStyle subtitleStyle;

  const _TypewriterHeadline({
    required this.title,
    required this.subtitle,
    required this.titleStyle,
    required this.subtitleStyle,
  });

  @override
  State<_TypewriterHeadline> createState() => _TypewriterHeadlineState();
}

class _TypewriterHeadlineState extends State<_TypewriterHeadline>
    with SingleTickerProviderStateMixin {
  Timer? _titleTimer;
  Timer? _subTimer;
  Timer? _cursorHideTimer;
  late final AnimationController _cursorCtrl;

  int _titleChars = 0;
  int _subChars = 0;
  bool _cursorOnTitle = true;
  bool _showCursor = true;

  @override
  void initState() {
    super.initState();
    _cursorCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    )..repeat(reverse: true);
    _startTyping();
  }

  @override
  void dispose() {
    _titleTimer?.cancel();
    _subTimer?.cancel();
    _cursorHideTimer?.cancel();
    _cursorCtrl.dispose();
    super.dispose();
  }

  void _startTyping() {
    _titleTimer = Timer.periodic(const Duration(milliseconds: 58), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_titleChars < widget.title.length) {
        setState(() => _titleChars++);
      } else {
        t.cancel();
        Future<void>.delayed(const Duration(milliseconds: 180), () {
          if (!mounted) return;
          setState(() => _cursorOnTitle = false);
          _startSubtitleTyping();
        });
      }
    });
  }

  void _startSubtitleTyping() {
    _subTimer = Timer.periodic(const Duration(milliseconds: 18), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_subChars < widget.subtitle.length) {
        final step = widget.subtitle.length - _subChars > 2 ? 2 : 1;
        setState(() => _subChars += step);
      } else {
        t.cancel();
        _cursorHideTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) {
            setState(() => _showCursor = false);
            _cursorCtrl.stop();
          }
        });
      }
    });
  }

  TextSpan _buildTypedSpan({
    required String visibleText,
    required TextStyle style,
    required bool withCursor,
  }) {
    if (!withCursor || !_showCursor) {
      return TextSpan(text: visibleText, style: style);
    }
    final cursorAlpha = _cursorCtrl.value > 0.35 ? 0.92 : 0.0;
    return TextSpan(
      children: [
        TextSpan(text: visibleText, style: style),
        TextSpan(
          text: '|',
          style: style.copyWith(
            color: (style.color ?? Colors.white).withValues(alpha: cursorAlpha),
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _cursorCtrl,
      builder: (_, __) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                Opacity(
                  opacity: 0,
                  child: Text(widget.title, style: widget.titleStyle),
                ),
                RichText(
                  text: _buildTypedSpan(
                    visibleText: widget.title.substring(0, _titleChars),
                    style: widget.titleStyle,
                    withCursor: _cursorOnTitle,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Stack(
                children: [
                  Opacity(
                    opacity: 0,
                    child: Text(widget.subtitle, style: widget.subtitleStyle),
                  ),
                  if (!_cursorOnTitle || _subChars > 0)
                    RichText(
                      text: _buildTypedSpan(
                        visibleText: widget.subtitle.substring(0, _subChars),
                        style: widget.subtitleStyle,
                        withCursor: !_cursorOnTitle,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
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
        foregroundColor: Colors.white.withValues(alpha: 0.62),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _PreviewStatTile extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onTap;

  const _PreviewStatTile({
    required this.label,
    required this.value,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        hoverColor: Colors.white.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.42),
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditorialFeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;

  const _EditorialFeatureCard({
    required this.icon,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: const Color(0xFF131318),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            color: Colors.white.withValues(alpha: 0.85),
            size: 22,
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.54),
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlatformTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onTap;

  const _PlatformTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: const Color(0xFF131318),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Colors.white, size: 22),
          const SizedBox(height: 16),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.52),
              fontSize: 13,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: const StadiumBorder(),
            ),
            child: Text(
              actionLabel,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
