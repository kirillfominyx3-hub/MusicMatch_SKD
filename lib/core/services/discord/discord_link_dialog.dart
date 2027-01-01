part of '../discord_service.dart';

class _DiscordLinkDialog extends StatefulWidget {
  final DiscordService service;
  final String baseUrl;
  final String token;
  final VoidCallback onLinked;

  const _DiscordLinkDialog({
    required this.service,
    required this.baseUrl,
    required this.token,
    required this.onLinked,
  });

  @override
  State<_DiscordLinkDialog> createState() => _DiscordLinkDialogState();
}

class _DiscordLinkDialogState extends State<_DiscordLinkDialog> {
  DiscordLinkPayload? _payload;
  bool _loading = true;
  bool _linked = false;
  bool _copied = false;
  bool _pollInFlight = false;
  String _discordUsername = '';
  String _error = '';
  int _remainingSeconds = 0;

  Timer? _pollTimer;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _initLink();
  }

  Future<void> _initLink() async {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    if (mounted) {
      setState(() {
        _loading = true;
        _error = '';
        _copied = false;
      });
    }

    final payload =
        await widget.service.createLinkCode(widget.baseUrl, widget.token);
    if (!mounted) return;
    if (payload == null) {
      setState(() {
        _loading = false;
        _error = 'Discord-бот временно недоступен на сервере';
      });
      return;
    }

    setState(() {
      _payload = payload;
      _remainingSeconds =
          payload.expiresInSeconds > 0 ? payload.expiresInSeconds : 600;
      _loading = false;
    });
    _startTimers();
  }

  void _startTimers() {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remainingSeconds <= 1) {
        timer.cancel();
        _pollTimer?.cancel();
        setState(() => _remainingSeconds = 0);
      } else {
        setState(() => _remainingSeconds -= 1);
      }
    });

    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) async {
      if (_pollInFlight || _linked || !mounted) return;
      _pollInFlight = true;
      try {
        final st =
            await widget.service.fetchStatus(widget.baseUrl, widget.token);
        if (!mounted) return;
        if (st.linked) {
          _pollTimer?.cancel();
          _countdownTimer?.cancel();
          widget.onLinked();
          setState(() {
            _linked = true;
            _discordUsername = st.discordUsername;
          });
          AppToast.success(
            context,
            st.discordUsername.isNotEmpty
                ? 'Discord @${st.discordUsername} успешно привязан!'
                : 'Discord успешно привязан!',
          );
          await Future.delayed(const Duration(milliseconds: 750));
          if (mounted) Navigator.of(context).pop(true);
        }
      } catch (_) {
        // Временная сетевая ошибка — продолжаем опрос до истечения кода
      } finally {
        _pollInFlight = false;
      }
    });
  }

  String _formatCountdown(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final botLabel = _payload?.botUsername.isNotEmpty == true
        ? _payload!.botUsername
        : 'MusicMatch Bot';
    final inviteUrl = _payload?.inviteUrl ?? '';
    final command = _payload?.command ?? '';
    final isExpired = !_loading && !_linked && _error.isEmpty && _remainingSeconds <= 0;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 410),
        child: LiquidGlassContainer(
          borderRadius: 22,
          blur: 22,
          opacity: 0.86,
          tintColor: const Color(0xFF15132B),
          border: Border.all(
            color: (_linked ? const Color(0xFF10B981) : kDiscordBlurple)
                .withValues(alpha: 0.5),
            width: 1.2,
          ),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
            BoxShadow(
              color: (_linked ? const Color(0xFF10B981) : kDiscordBlurple)
                  .withValues(alpha: 0.22),
              blurRadius: 24,
            ),
          ],
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (_linked ? const Color(0xFF10B981) : kDiscordBlurple)
                        .withValues(alpha: 0.18),
                    border: Border.all(
                      color:
                          (_linked ? const Color(0xFF10B981) : kDiscordBlurple)
                              .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Icon(
                    _linked
                        ? Icons.check_circle_rounded
                        : Icons.headset_mic_rounded,
                    color: _linked ? const Color(0xFF10B981) : kDiscordBlurpleLight,
                    size: 30,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _linked ? 'Discord подключён!' : 'Привязка Discord ($botLabel)',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 22),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: kDiscordBlurple,
                    ),
                  )
                else if (_error.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      _error,
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(color: Colors.redAccent, fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _initLink,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: kDiscordBlurpleLight,
                          side: BorderSide(
                            color: kDiscordBlurple.withValues(alpha: 0.5),
                          ),
                        ),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Повторить'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text(
                          'Закрыть',
                          style: TextStyle(color: Colors.white54),
                        ),
                      ),
                    ],
                  ),
                ] else if (_linked)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      _discordUsername.isNotEmpty
                          ? 'Аккаунт @$_discordUsername привязан. Закрываю окно...'
                          : 'Аккаунт успешно привязан!',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF10B981),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  )
                else ...[
                  // ШАГ 1: Пригласить бота
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Шаг 1. Добавьте бота на свой сервер',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Если бот уже есть на вашем сервере, переходите сразу к шагу 2.',
                          style: TextStyle(color: Colors.white54, fontSize: 11.5),
                        ),
                        if (inviteUrl.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              // Синхронный вызов launchUrl без await до него — чтобы браузер не заблокировал вкладку
                              onPressed: () {
                                widget.service.openInviteUrl(inviteUrl);
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: kDiscordBlurple,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: const Icon(Icons.open_in_new_rounded, size: 17),
                              label: const Text(
                                'Пригласить бота на сервер',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // ШАГ 2: Команда /link с кнопкой копирования и таймером
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: kDiscordBlurple.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Expanded(
                              child: Text(
                                'Шаг 2. Отправьте команду в Discord',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: (isExpired
                                        ? Colors.redAccent
                                        : kDiscordBlurple)
                                    .withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                isExpired
                                    ? 'Истёк'
                                    : _formatCountdown(_remainingSeconds),
                                style: TextStyle(
                                  color: isExpired
                                      ? Colors.redAccent
                                      : kDiscordBlurpleLight,
                                  fontSize: 11.5,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 9),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.38),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: SelectableText(
                                  command,
                                  style: const TextStyle(
                                    color: Color(0xFF00E5FF),
                                    fontFamily: 'monospace',
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton.icon(
                                onPressed: isExpired
                                    ? _initLink
                                    : () async {
                                        if (command.isEmpty) return;
                                        await Clipboard.setData(
                                          ClipboardData(text: command),
                                        );
                                        if (!mounted || !context.mounted) return;
                                        setState(() => _copied = true);
                                        AppToast.success(
                                          context,
                                          'Команда $command скопирована',
                                        );
                                        Future.delayed(
                                          const Duration(seconds: 2),
                                          () {
                                            if (mounted) {
                                              setState(() => _copied = false);
                                            }
                                          },
                                        );
                                      },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: isExpired
                                      ? Colors.orangeAccent
                                      : (_copied
                                          ? const Color(0xFF10B981)
                                          : kDiscordBlurple),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                ),
                                icon: Icon(
                                  isExpired
                                      ? Icons.refresh
                                      : (_copied
                                          ? Icons.check_rounded
                                          : Icons.copy_rounded),
                                  size: 14,
                                ),
                                label: Text(
                                  isExpired
                                      ? 'Обновить'
                                      : (_copied ? 'Готово' : 'Копировать'),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // ШАГ 3: Ожидание автоматического подтверждения
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: kDiscordBlurple.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: kDiscordBlurple.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!isExpired)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: kDiscordBlurpleLight,
                            ),
                          )
                        else
                          const Icon(
                            Icons.timer_off_outlined,
                            size: 15,
                            color: Colors.orangeAccent,
                          ),
                        const SizedBox(width: 9),
                        Flexible(
                          child: Text(
                            isExpired
                                ? 'Срок кода истёк — нажмите «Обновить»'
                                : 'Ожидаю команду /link в Discord...',
                            style: TextStyle(
                              color: isExpired
                                  ? Colors.orangeAccent
                                  : kDiscordBlurpleLight,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text(
                          'Отмена',
                          style: TextStyle(color: Colors.white54),
                        ),
                      ),
                    ],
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
