import { spawn } from 'node:child_process';
import { PermissionFlagsBits } from 'discord.js';
import {
  AudioPlayerStatus,
  NoSubscriberBehavior,
  StreamType,
  VoiceConnectionStatus,
  createAudioPlayer,
  createAudioResource,
  entersState,
  joinVoiceChannel,
} from '@discordjs/voice';
import { config } from './config.js';
import { buildNowPlayingEmbed, buildPlayerControls } from './embeds.js';
import { getStreamUrl } from './musicApi.js';
import { QueueRegistry } from './queueManager.js';

const IDLE_DISCONNECT_MS = 3 * 60 * 1000;
const EMPTY_CHANNEL_LEAVE_MS = 3 * 60 * 1000;
const PROGRESS_REFRESH_MS = 6_000;
const MAX_CONSECUTIVE_ERRORS = 5;
const BUFFERING_WATCHDOG_MS = 18_000;
const STABLE_PLAYBACK_RESET_MS = 5_000;

export function killChildProcess(proc) {
  if (!proc || proc.killed) {
    return;
  }
  try {
    proc.stdout?.removeAllListeners();
    proc.stderr?.removeAllListeners();
    proc.stdout?.destroy();
    proc.stderr?.destroy();
  } catch {
    // ignore stream cleanup errors
  }

  let exited = proc.exitCode !== null || proc.signalCode !== null;
  if (exited) {
    return;
  }

  const onExit = () => {
    exited = true;
  };
  proc.once('exit', onExit);

  try {
    proc.kill('SIGTERM');
  } catch {
    return;
  }

  const timer = setTimeout(() => {
    proc.off('exit', onExit);
    if (!exited && proc.exitCode === null && proc.signalCode === null) {
      try {
        proc.kill('SIGKILL');
      } catch {
        // already exited
      }
    }
  }, 1500);
  if (typeof timer.unref === 'function') {
    timer.unref();
  }
}

export class VoiceEngine {
  constructor({
    client = null,
    apiUrl = config.musicmatchApiUrl,
    appUrl = config.appPublicUrl,
    onStateChange = () => {},
    idleTimeoutMs = IDLE_DISCONNECT_MS,
    emptyChannelTimeoutMs = EMPTY_CHANNEL_LEAVE_MS,
    spawnFn = spawn,
  } = {}) {
    this.client = client;
    this.apiUrl = apiUrl;
    this.appUrl = appUrl;
    this.onStateChange = onStateChange;
    this.idleTimeoutMs = idleTimeoutMs;
    this.emptyChannelTimeoutMs = emptyChannelTimeoutMs;
    this.spawnFn = spawnFn;
    this.queues = new QueueRegistry();
    this.sessions = new Map();
    this._pendingConnections = new Map();
  }

  setClient(client) {
    this.client = client;
  }

  _emitChange() {
    try {
      this.onStateChange();
    } catch (err) {
      console.error('[VoiceEngine] onStateChange error:', err);
    }
  }

  getQueue(guildId) {
    return this.queues.getOrCreate(guildId);
  }

  getSession(guildId) {
    return this.sessions.get(String(guildId)) || null;
  }

  getGuildChannelId(guildId) {
    const session = this.getSession(guildId);
    if (session?.channelId) {
      return session.channelId;
    }
    const guild = this.client?.guilds?.cache?.get(String(guildId));
    return guild?.members?.me?.voice?.channelId || null;
  }

  getActivePlayerCount() {
    let count = 0;
    for (const session of this.sessions.values()) {
      const q = this.queues.get(session.guildId);
      if (q?.current && !q.paused) {
        count += 1;
      }
    }
    return count;
  }

  checkVoicePermissions(voiceChannel) {
    if (!voiceChannel || !voiceChannel.guild) {
      throw new Error('Голосовой канал не найден.');
    }
    const me = voiceChannel.guild.members?.me;
    if (!me) {
      return;
    }
    const perms = voiceChannel.permissionsFor(me);
    if (!perms) {
      throw new Error('Не удалось проверить права бота в голосовом канале.');
    }

    const missing = [];
    if (!perms.has(PermissionFlagsBits.ViewChannel)) {
      missing.push('Просмотр канала (ViewChannel)');
    }
    if (!perms.has(PermissionFlagsBits.Connect)) {
      missing.push('Подключение (Connect)');
    }
    if (!perms.has(PermissionFlagsBits.Speak)) {
      missing.push('Говорить (Speak)');
    }

    if (missing.length > 0) {
      throw new Error(
        `У бота недостаточно прав в канале **${voiceChannel.name}**: ${missing.join(', ')}.`
      );
    }

    const alreadyInChannel = me.voice?.channelId === voiceChannel.id;
    if (
      !alreadyInChannel &&
      voiceChannel.full &&
      !perms.has(PermissionFlagsBits.MoveMembers)
    ) {
      throw new Error(`Голосовой канал **${voiceChannel.name}** переполнен.`);
    }
  }

  async ensureConnection(voiceChannel, textChannelId = null) {
    this.checkVoicePermissions(voiceChannel);

    const guildId = voiceChannel.guild.id;
    const queue = this.getQueue(guildId);
    if (textChannelId) {
      queue.textChannelId = textChannelId;
    }

    while (this._pendingConnections.has(guildId)) {
      await this._pendingConnections.get(guildId).catch(() => {});
    }

    const work = this._ensureConnectionInternal(voiceChannel);
    const tracked = work.finally(() => {
      if (this._pendingConnections.get(guildId) === tracked) {
        this._pendingConnections.delete(guildId);
      }
    });
    this._pendingConnections.set(guildId, tracked);
    return tracked;
  }

  async _ensureConnectionInternal(voiceChannel) {
    const guildId = voiceChannel.guild.id;
    let session = this.sessions.get(guildId);
    if (
      session &&
      session.connection &&
      session.connection.state.status !== VoiceConnectionStatus.Destroyed
    ) {
      if (session.channelId !== voiceChannel.id) {
        const prevConnection = session.connection;
        const movedConn = joinVoiceChannel({
          channelId: voiceChannel.id,
          guildId,
          adapterCreator: voiceChannel.guild.voiceAdapterCreator,
          selfDeaf: true,
          selfMute: false,
          daveEncryption: true,
        });
        session.connection = movedConn;
        session.channelId = voiceChannel.id;
        movedConn.subscribe(session.player);
        if (movedConn !== prevConnection) {
          this._bindConnectionEvents(session, movedConn);
        }
        try {
          await entersState(movedConn, VoiceConnectionStatus.Ready, 15_000);
          if (
            prevConnection &&
            prevConnection !== movedConn &&
            prevConnection.state?.status !== VoiceConnectionStatus.Destroyed
          ) {
            try {
              prevConnection.destroy();
            } catch {
              // ignore previous connection cleanup error
            }
          }
        } catch (err) {
          this.destroyGuild(guildId);
          throw new Error(
            `Не удалось перейти в голосовой канал **${voiceChannel.name}**: ${err.message}`
          );
        }
      }
      this._clearEmptyTimer(session);
      this._emitChange();
      return session;
    }

    const connection = joinVoiceChannel({
      channelId: voiceChannel.id,
      guildId,
      adapterCreator: voiceChannel.guild.voiceAdapterCreator,
      selfDeaf: true,
      selfMute: false,
      daveEncryption: true,
    });

    const player = createAudioPlayer({
      behaviors: {
        noSubscriber: NoSubscriberBehavior.Pause,
      },
    });

    session = {
      guildId,
      channelId: voiceChannel.id,
      connection,
      player,
      ffmpeg: null,
      resource: null,
      idleTimer: null,
      emptyTimer: null,
      progressTimer: null,
      lastPlayerMessage: null,
      suppressNextIdle: false,
      playToken: 0,
      consecutiveErrors: 0,
      lastStderr: '',
      lastFfmpegExitError: null,
    };

    this.sessions.set(guildId, session);
    connection.subscribe(player);
    this._bindConnectionEvents(session, connection);
    this._bindPlayerEvents(session);

    try {
      await entersState(connection, VoiceConnectionStatus.Ready, 15_000);
    } catch (err) {
      this.destroyGuild(guildId);
      throw new Error(
        `Не удалось подключиться к голосовому каналу **${voiceChannel.name}**: ${err.message}`
      );
    }

    this._emitChange();
    return session;
  }

  _bindConnectionEvents(session, connection = session.connection) {
    const { guildId } = session;

    const isCurrent = () =>
      this.sessions.get(guildId) === session && session.connection === connection;

    connection.on(VoiceConnectionStatus.Disconnected, async () => {
      if (!isCurrent()) return;
      try {
        await Promise.race([
          entersState(connection, VoiceConnectionStatus.Signalling, 5_000),
          entersState(connection, VoiceConnectionStatus.Connecting, 5_000),
        ]);
      } catch {
        if (isCurrent()) {
          this.destroyGuild(guildId);
        }
      }
    });

    connection.on(VoiceConnectionStatus.Destroyed, () => {
      if (isCurrent()) {
        this._cleanupSessionResources(session);
        this.sessions.delete(guildId);
        const queue = this.queues.get(guildId);
        if (queue) {
          queue.stop();
        }
        this._clearPlayerMessageComponents(session);
        this._emitChange();
      }
    });

    connection.on('error', (err) => {
      if (!isCurrent()) return;
      console.error(`[VoiceEngine] VoiceConnection error in guild ${guildId}:`, err);
    });
  }

  _bindPlayerEvents(session) {
    const { player, guildId } = session;

    player.on(AudioPlayerStatus.Buffering, () => {
      if (this.sessions.get(guildId) !== session) return;
      this._startBufferingWatchdog(session);
    });

    player.on(AudioPlayerStatus.Playing, () => {
      if (this.sessions.get(guildId) !== session) return;
      const queue = this.getQueue(guildId);
      if (queue.startedAtMs === null) {
        queue.markStarted();
      } else if (queue.paused) {
        queue.markPaused(false);
      }
      this._clearBufferingWatchdog(session);
      this._scheduleStablePlaybackReset(session);
      this._clearIdleTimer(session);
      if (session.lastPlayerMessage && queue.current && !queue.paused) {
        this._startProgressTimer(session);
      }
      this._emitChange();
    });

    player.on(AudioPlayerStatus.Paused, () => {
      if (this.sessions.get(guildId) !== session) return;
      const queue = this.getQueue(guildId);
      queue.markPaused(true);
      this._clearStablePlaybackTimer(session);
      this._clearProgressTimer(session);
      this._emitChange();
    });

    player.on(AudioPlayerStatus.Idle, (oldState) => {
      if (this.sessions.get(guildId) !== session) return;
      this._clearBufferingWatchdog(session);
      this._clearStablePlaybackTimer(session);
      if (session.suppressNextIdle) {
        session.suppressNextIdle = false;
        return;
      }

      const ffmpegFailed =
        session.lastFfmpegExitError?.token === session.playToken &&
        session.lastFfmpegExitError.code !== 0;
      if (oldState?.status === AudioPlayerStatus.Buffering || ffmpegFailed) {
        this._handlePlaybackFailure(
          session,
          ffmpegFailed
            ? `Поток аудио прервался с ошибкой декодера (код ${session.lastFfmpegExitError.code})`
            : 'Поток аудио завершился во время буферизации (пустой или недоступный источник)'
        );
        return;
      }

      this._killFfmpeg(session);
      this._clearProgressTimer(session);
      const queue = this.getQueue(guildId);
      const nextTrack = queue.next();
      if (nextTrack) {
        const reuseCardOnRepeat =
          queue.loopMode !== 'off' && Boolean(session.lastPlayerMessage);
        this._startCurrentTrack(session, { announce: !reuseCardOnRepeat });
        if (reuseCardOnRepeat) {
          this.refreshPlayerMessage(guildId);
        }
      } else {
        this._startIdleTimer(session);
        this.refreshPlayerMessage(guildId);
        this._emitChange();
      }
    });

    player.on('error', (err) => {
      if (this.sessions.get(guildId) !== session) return;
      this._handlePlaybackFailure(session, err?.message || 'Неизвестная ошибка AudioPlayer');
    });
  }

  _stopPlayerSilently(session) {
    this._clearProgressTimer(session);
    this._clearBufferingWatchdog(session);
    this._clearStablePlaybackTimer(session);
    const player = session?.player;
    if (!player) return;
    if (player.state?.status === AudioPlayerStatus.Idle) {
      session.suppressNextIdle = false;
      return;
    }
    session.suppressNextIdle = true;
    const stopped = player.stop(true);
    if (!stopped) {
      session.suppressNextIdle = false;
    }
  }

  _handlePlaybackFailure(session, errorMessage) {
    const { guildId } = session;
    this._clearBufferingWatchdog(session);
    this._clearStablePlaybackTimer(session);
    const queue = this.getQueue(guildId);
    const failedTrack = queue.current;
    console.error(
      `[VoiceEngine] AudioPlayer error in guild ${guildId} (track=${failedTrack?.videoId || 'none'}):`,
      errorMessage,
      session.lastStderr ? `\nffmpeg stderr: ${session.lastStderr}` : ''
    );

    this._killFfmpeg(session);
    this._clearProgressTimer(session);
    session.consecutiveErrors += 1;

    const failedLabel = failedTrack
      ? `**${failedTrack.title}**`
      : 'текущий трек';

    if (session.consecutiveErrors >= MAX_CONSECUTIVE_ERRORS) {
      session.consecutiveErrors = 0;
      queue.stop();
      this._stopPlayerSilently(session);
      this._clearPlayerMessageComponents(session);
      this._notifyTextChannel(
        guildId,
        `⚠️ Воспроизведение остановлено после нескольких ошибок подряд (последний трек: ${failedLabel}).`
      );
      this._startIdleTimer(session);
      this._emitChange();
      return;
    }

    const nextTrack = queue.next({ manualSkip: true });
    if (nextTrack) {
      this._notifyTextChannel(
        guildId,
        `⚠️ Ошибка воспроизведения ${failedLabel}. Переключаюсь на **${nextTrack.title}**...`
      );
      this._startCurrentTrack(session, { announce: true });
    } else {
      this._stopPlayerSilently(session);
      this._clearPlayerMessageComponents(session);
      this._notifyTextChannel(
        guildId,
        `⚠️ Не удалось воспроизвести ${failedLabel}. Очередь завершена.`
      );
      this._startIdleTimer(session);
      this._emitChange();
    }
  }

  _killFfmpeg(session) {
    if (session.ffmpeg) {
      const proc = session.ffmpeg;
      session.ffmpeg = null;
      killChildProcess(proc);
    }
    session.resource = null;
  }

  _clearBufferingWatchdog(session) {
    if (session?.bufferingTimer) {
      clearTimeout(session.bufferingTimer);
      session.bufferingTimer = null;
    }
  }

  _startBufferingWatchdog(session) {
    if (!session) return;
    this._clearBufferingWatchdog(session);
    session.bufferingTimer = setTimeout(() => {
      session.bufferingTimer = null;
      if (this.sessions.get(session.guildId) !== session) return;
      if (session.player?.state?.status !== AudioPlayerStatus.Buffering) return;
      this._handlePlaybackFailure(
        session,
        'Поток аудио не начал воспроизводиться за отведённое время (таймаут буферизации)'
      );
    }, BUFFERING_WATCHDOG_MS);
    if (typeof session.bufferingTimer.unref === 'function') {
      session.bufferingTimer.unref();
    }
  }

  _clearStablePlaybackTimer(session) {
    if (session?.stablePlaybackTimer) {
      clearTimeout(session.stablePlaybackTimer);
      session.stablePlaybackTimer = null;
    }
  }

  _scheduleStablePlaybackReset(session) {
    if (!session) return;
    this._clearStablePlaybackTimer(session);
    session.stablePlaybackTimer = setTimeout(() => {
      session.stablePlaybackTimer = null;
      if (this.sessions.get(session.guildId) !== session) return;
      if (session.player?.state?.status !== AudioPlayerStatus.Playing) return;
      session.consecutiveErrors = 0;
    }, STABLE_PLAYBACK_RESET_MS);
    if (typeof session.stablePlaybackTimer.unref === 'function') {
      session.stablePlaybackTimer.unref();
    }
  }

  _clearIdleTimer(session) {
    if (session.idleTimer) {
      clearTimeout(session.idleTimer);
      session.idleTimer = null;
    }
  }

  _startIdleTimer(session) {
    this._clearIdleTimer(session);
    session.idleTimer = setTimeout(() => {
      if (this.sessions.get(session.guildId) !== session) return;
      const queue = this.queues.get(session.guildId);
      if (!queue?.current) {
        this._notifyTextChannel(
          session.guildId,
          '💤 Очередь пуста уже 3 минуты — покидаю голосовой канал.'
        );
        this.destroyGuild(session.guildId);
      }
    }, this.idleTimeoutMs);
    if (typeof session.idleTimer.unref === 'function') {
      session.idleTimer.unref();
    }
  }

  _clearEmptyTimer(session) {
    if (session.emptyTimer) {
      clearTimeout(session.emptyTimer);
      session.emptyTimer = null;
    }
  }

  _startEmptyTimer(session) {
    this._clearEmptyTimer(session);
    session.emptyTimer = setTimeout(() => {
      if (this.sessions.get(session.guildId) !== session) return;
      const humanCount = this._countHumansInSessionChannel(session);
      if (humanCount === 0) {
        this._notifyTextChannel(
          session.guildId,
          '👋 В голосовом канале никого не осталось — отключаюсь для экономии ресурсов.'
        );
        this.destroyGuild(session.guildId);
      }
    }, this.emptyChannelTimeoutMs);
    if (typeof session.emptyTimer.unref === 'function') {
      session.emptyTimer.unref();
    }
  }

  _countHumansInSessionChannel(session) {
    const guild = this.client?.guilds?.cache?.get(session.guildId);
    const channel = guild?.channels?.cache?.get(session.channelId);
    if (!channel?.members) {
      return 0;
    }
    let count = 0;
    for (const member of channel.members.values()) {
      if (!member.user?.bot) {
        count += 1;
      }
    }
    return count;
  }

  _clearProgressTimer(session) {
    if (session.progressTimer) {
      clearInterval(session.progressTimer);
      session.progressTimer = null;
    }
  }

  _startProgressTimer(session) {
    this._clearProgressTimer(session);
    session.progressTimer = setInterval(() => {
      if (this.sessions.get(session.guildId) !== session) {
        this._clearProgressTimer(session);
        return;
      }
      const queue = this.queues.get(session.guildId);
      if (!queue?.current || queue.paused || !session.lastPlayerMessage) {
        this._clearProgressTimer(session);
        return;
      }
      this.refreshPlayerMessage(session.guildId);
    }, PROGRESS_REFRESH_MS);
    if (typeof session.progressTimer.unref === 'function') {
      session.progressTimer.unref();
    }
  }

  getEmbedOptions(guildId) {
    const key = String(guildId);
    const session = this.sessions.get(key);
    const guild = this.client?.guilds?.cache?.get(key);
    const channel = session?.channelId ? guild?.channels?.cache?.get(session.channelId) : null;
    const botUser = this.client?.user;
    const botAvatarUrl =
      typeof botUser?.displayAvatarURL === 'function'
        ? botUser.displayAvatarURL({ size: 128 })
        : undefined;
    return {
      voiceChannelName: channel?.name || undefined,
      botAvatarUrl,
    };
  }

  _clearPlayerMessageComponents(session, { ignoreMessageId = null, syncEmbed = true } = {}) {
    const msg = session?.lastPlayerMessage;
    if (!msg) return;
    session.lastPlayerMessage = null;
    this._clearProgressTimer(session);
    if (ignoreMessageId && msg.id === ignoreMessageId) {
      return;
    }
    if (typeof msg.edit !== 'function') {
      return;
    }
    const queue = this.queues.get(session.guildId);
    const payload =
      syncEmbed && queue
        ? {
            embeds: [buildNowPlayingEmbed(queue, this.appUrl, this.getEmbedOptions(session.guildId))],
            components: [],
          }
        : { components: [] };
    msg.edit(payload).catch(() => {});
  }

  registerPlayerMessage(guildId, message, { disablePrevious = true } = {}) {
    const key = String(guildId);
    const session = this.sessions.get(key);
    if (!session) return;

    const prev = session.lastPlayerMessage;
    if (
      disablePrevious &&
      prev &&
      prev.id !== message?.id &&
      typeof prev.edit === 'function'
    ) {
      prev.edit({ components: [] }).catch(() => {});
    }

    session.lastPlayerMessage = message || null;
    const queue = this.queues.get(key);
    if (message && queue?.current && !queue.paused) {
      this._startProgressTimer(session);
    } else {
      this._clearProgressTimer(session);
    }
  }

  refreshPlayerMessage(guildId, { includeControls = true } = {}) {
    const key = String(guildId);
    const session = this.sessions.get(key);
    const queue = this.queues.get(key);
    const msg = session?.lastPlayerMessage;
    if (!session || !msg || typeof msg.edit !== 'function' || !queue) {
      return;
    }

    const payload = {
      embeds: [buildNowPlayingEmbed(queue, this.appUrl, this.getEmbedOptions(key))],
      components: includeControls ? buildPlayerControls(queue) : [],
    };
    msg.edit(payload).catch((err) => {
      if (err?.code === 10008 || err?.status === 404) {
        if (session.lastPlayerMessage === msg) {
          session.lastPlayerMessage = null;
          this._clearProgressTimer(session);
        }
      }
    });
  }

  _cleanupSessionResources(session) {
    this._clearIdleTimer(session);
    this._clearEmptyTimer(session);
    this._clearProgressTimer(session);
    this._clearBufferingWatchdog(session);
    this._clearStablePlaybackTimer(session);
    this._killFfmpeg(session);
    try {
      this._stopPlayerSilently(session);
    } catch {
      // ignore
    }
  }

  _startCurrentTrack(session, { announce = false } = {}) {
    const queue = this.getQueue(session.guildId);
    const track = queue.current;
    if (!track) {
      this._killFfmpeg(session);
      this._clearProgressTimer(session);
      this._startIdleTimer(session);
      this._emitChange();
      return;
    }

    this._clearIdleTimer(session);
    this._clearBufferingWatchdog(session);
    this._clearStablePlaybackTimer(session);
    this._killFfmpeg(session);

    session.playToken += 1;
    const token = session.playToken;
    session.lastStderr = '';
    session.lastFfmpegExitError = null;

    // Строгое соответствие: играем только тот ID трека, который добавлен в плейлист/очередь
    const streamUrl = getStreamUrl(track.videoId, track.title, this.apiUrl, { exact: true });
    const ffmpegArgs = [
      '-reconnect',
      '1',
      '-reconnect_streamed',
      '1',
      '-reconnect_delay_max',
      '5',
      '-rw_timeout',
      '15000000',
      '-analyzeduration',
      '2000000',
      '-probesize',
      '1048576',
      '-user_agent',
      'MusicMatchDiscordBot/1.0',
      '-vn',
      '-i',
      streamUrl,
      '-loglevel',
      'error',
      '-f',
      's16le',
      '-ar',
      '48000',
      '-ac',
      '2',
      'pipe:1',
    ];

    const ffmpeg = this.spawnFn('ffmpeg', ffmpegArgs, {
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
    });
    session.ffmpeg = ffmpeg;

    ffmpeg.stderr?.on('data', (chunk) => {
      if (session.playToken !== token) return;
      const text = chunk.toString('utf8');
      if (session.lastStderr.length < 2048) {
        session.lastStderr += text;
      }
    });

    ffmpeg.stdout?.on('error', (err) => {
      if (err?.code !== 'EPIPE' && err?.code !== 'ERR_STREAM_PREMATURE_CLOSE') {
        console.error(`[VoiceEngine] ffmpeg stdout error in guild ${session.guildId}:`, err.message);
      }
    });

    ffmpeg.on('close', (code) => {
      if (
        session.playToken !== token ||
        this.sessions.get(session.guildId) !== session ||
        session.ffmpeg !== ffmpeg
      ) {
        return;
      }
      if (code !== 0 && code !== null) {
        session.lastFfmpegExitError = { token, code };
        console.warn(
          `[VoiceEngine] ffmpeg exited with code ${code} in guild ${session.guildId} (track=${track.videoId})`
        );
      }
    });

    ffmpeg.on('error', (err) => {
      if (session.playToken !== token || this.sessions.get(session.guildId) !== session) {
        return;
      }
      console.error(`[VoiceEngine] Failed to spawn ffmpeg in guild ${session.guildId}:`, err.message);
      this._killFfmpeg(session);
      this._clearPlayerMessageComponents(session);
      this._notifyTextChannel(
        session.guildId,
        `⚠️ Ошибка запуска аудиодвижка ffmpeg: ${err.message}`
      );
      queue.stop();
      this._startIdleTimer(session);
      this._emitChange();
    });

    const resource = createAudioResource(ffmpeg.stdout, {
      inputType: StreamType.Raw,
      inlineVolume: true,
      metadata: {
        videoId: track.videoId,
        title: track.title,
      },
    });
    if (resource.volume) {
      resource.volume.setVolume(queue.volume / 100);
    }
    session.resource = resource;

    session.suppressNextIdle = false;
    session.player.play(resource);
    if (session.player?.state?.status === AudioPlayerStatus.Buffering) {
      this._startBufferingWatchdog(session);
    }
    this._emitChange();

    if (announce) {
      this._sendNowPlayingToTextChannel(session.guildId);
    }
  }

  async _notifyTextChannel(guildId, content) {
    const channel = this._resolveWritableTextChannel(guildId);
    if (!channel) return;
    try {
      await channel.send({ content });
    } catch (err) {
      console.warn(`[VoiceEngine] Could not send message to channel in guild ${guildId}:`, err.message);
    }
  }

  async _sendNowPlayingToTextChannel(guildId) {
    const channel = this._resolveWritableTextChannel(guildId);
    const queue = this.queues.get(guildId);
    if (!channel || !queue?.current) return null;
    try {
      const sent = await channel.send({
        embeds: [buildNowPlayingEmbed(queue, this.appUrl, this.getEmbedOptions(guildId))],
        components: buildPlayerControls(queue),
      });
      this.registerPlayerMessage(guildId, sent);
      return sent;
    } catch (err) {
      console.warn(`[VoiceEngine] Could not send Now Playing in guild ${guildId}:`, err.message);
      return null;
    }
  }

  _resolveWritableTextChannel(guildId) {
    if (!this.client) return null;
    const guild = this.client.guilds?.cache?.get(String(guildId));
    if (!guild) return null;
    const me = guild.members?.me;
    const queue = this.queues.get(guildId);

    const canSend = (ch) => {
      if (!ch || typeof ch.send !== 'function' || !ch.isTextBased?.()) {
        return false;
      }
      if (!me) return true;
      const perms = ch.permissionsFor(me);
      return Boolean(
        perms?.has(PermissionFlagsBits.ViewChannel) &&
          perms?.has(PermissionFlagsBits.SendMessages)
      );
    };

    if (queue?.textChannelId) {
      const saved = guild.channels.cache.get(queue.textChannelId);
      if (canSend(saved)) {
        return saved;
      }
    }

    if (guild.systemChannel && canSend(guild.systemChannel)) {
      return guild.systemChannel;
    }

    for (const ch of guild.channels.cache.values()) {
      if (ch.isTextBased?.() && !ch.isVoiceBased?.() && canSend(ch)) {
        return ch;
      }
    }
    return null;
  }

  async playTrack(voiceChannel, track, { playNow = false, textChannelId = null } = {}) {
    const session = await this.ensureConnection(voiceChannel, textChannelId);
    const queue = this.getQueue(session.guildId);
    const result = queue.enqueue(track, { playNow });

    if (result.startedImmediately) {
      this._startCurrentTrack(session, { announce: false });
    } else {
      this._emitChange();
    }

    return { ...result, queue };
  }

  async playTracks(voiceChannel, tracks, { textChannelId = null } = {}) {
    const session = await this.ensureConnection(voiceChannel, textChannelId);
    const queue = this.getQueue(session.guildId);
    const result = queue.enqueueMany(tracks);

    if (result.startedImmediately) {
      this._startCurrentTrack(session, { announce: false });
    } else {
      this._emitChange();
    }

    return { ...result, queue };
  }

  pause(guildId) {
    const session = this.getSession(guildId);
    const queue = this.queues.get(guildId);
    if (!session || !queue?.current) {
      return { ok: false, message: 'Сейчас ничего не воспроизводится.' };
    }
    if (queue.paused) {
      return { ok: true, message: 'Воспроизведение уже на паузе.' };
    }
    session.player.pause(true);
    queue.markPaused(true);
    this._clearProgressTimer(session);
    this._emitChange();
    return { ok: true, message: `⏸ Пауза: **${queue.current.title}**` };
  }

  resume(guildId) {
    const session = this.getSession(guildId);
    const queue = this.queues.get(guildId);
    if (!session || !queue?.current) {
      return { ok: false, message: 'Сейчас ничего не воспроизводится.' };
    }
    if (!queue.paused) {
      return { ok: true, message: 'Воспроизведение уже идёт.' };
    }
    session.player.unpause();
    queue.markPaused(false);
    if (session.lastPlayerMessage) {
      this._startProgressTimer(session);
    }
    this._emitChange();
    return { ok: true, message: `▶️ Продолжаем: **${queue.current.title}**` };
  }

  togglePause(guildId) {
    const queue = this.queues.get(guildId);
    if (!queue?.current) {
      return { ok: false, message: 'Сейчас ничего не воспроизводится.' };
    }
    return queue.paused ? this.resume(guildId) : this.pause(guildId);
  }

  skip(guildId) {
    const session = this.getSession(guildId);
    const queue = this.queues.get(guildId);
    if (!session || !queue?.current) {
      return { ok: false, message: 'Нет активного трека для пропуска.' };
    }
    const skipped = queue.current;
    const nextTrack = queue.next({ manualSkip: true });
    if (nextTrack) {
      this._startCurrentTrack(session, { announce: false });
      return {
        ok: true,
        skipped,
        current: nextTrack,
        message: `⏭ Пропущено **${skipped.title}**. Сейчас играет **${nextTrack.title}**.`,
      };
    }

    this._killFfmpeg(session);
    this._stopPlayerSilently(session);
    this._startIdleTimer(session);
    this._emitChange();
    return {
      ok: true,
      skipped,
      current: null,
      message: `⏭ Пропущено **${skipped.title}**. Очередь завершена.`,
    };
  }

  previous(guildId) {
    const session = this.getSession(guildId);
    const queue = this.queues.get(guildId);
    if (!session || !queue) {
      return { ok: false, message: 'Бот не подключён к голосовому каналу.' };
    }
    const prevTrack = queue.previous();
    if (!prevTrack) {
      return { ok: false, message: 'История воспроизведения пуста.' };
    }
    this._startCurrentTrack(session, { announce: false });
    return {
      ok: true,
      current: prevTrack,
      message: `⏮ Возвращаемся к **${prevTrack.title}**.`,
    };
  }

  stop(guildId) {
    const session = this.getSession(guildId);
    const queue = this.queues.get(guildId);
    if (!session && !queue) {
      return { ok: false, message: 'Плеер не активен.' };
    }
    if (queue) {
      queue.stop();
    }
    if (session) {
      this._killFfmpeg(session);
      this._clearProgressTimer(session);
      this._stopPlayerSilently(session);
      this._startIdleTimer(session);
    }
    this._emitChange();
    return { ok: true, message: '⏹ Воспроизведение остановлено, очередь очищена.' };
  }

  leave(guildId, options = {}) {
    const existed = this.destroyGuild(guildId, options);
    if (!existed) {
      return { ok: false, message: 'Бот сейчас не находится в голосовом канале.' };
    }
    return { ok: true, message: '👋 Бот покинул голосовой канал.' };
  }

  setVolume(guildId, value) {
    const queue = this.getQueue(guildId);
    if (
      value === null ||
      value === undefined ||
      typeof value === 'boolean' ||
      (typeof value === 'string' && value.trim() === '')
    ) {
      return { ok: false, message: 'Укажите громкость числом от 0 до 200.' };
    }
    const num = Number(value);
    if (!Number.isFinite(num)) {
      return { ok: false, message: 'Укажите громкость числом от 0 до 200.' };
    }
    const nextVol = queue.setVolume(num);
    const session = this.getSession(guildId);
    if (session?.resource?.volume) {
      session.resource.volume.setVolume(nextVol / 100);
    }
    this._emitChange();
    return { ok: true, volume: nextVol, message: `🔊 Громкость установлена на **${nextVol}%**.` };
  }

  setLoop(guildId, mode) {
    const queue = this.getQueue(guildId);
    try {
      const nextMode = queue.setLoop(mode);
      this._emitChange();
      return { ok: true, loopMode: nextMode, message: `🔁 Режим повтора: **${nextMode}**.` };
    } catch {
      return { ok: false, message: 'Доступные режимы повтора: off, track, queue.' };
    }
  }

  cycleLoop(guildId) {
    const queue = this.getQueue(guildId);
    const nextMode = queue.cycleLoop();
    this._emitChange();
    const labelMap = { off: 'Выкл', track: 'Трек', queue: 'Очередь' };
    return {
      ok: true,
      loopMode: nextMode,
      message: `🔁 Режим повтора: **${labelMap[nextMode] || nextMode}**.`,
    };
  }

  shuffle(guildId) {
    const queue = this.queues.get(guildId);
    if (!queue || queue.queue.length < 2) {
      return { ok: false, message: 'В очереди меньше 2 треков — перемешивать нечего.' };
    }
    queue.shuffle();
    this._emitChange();
    return {
      ok: true,
      message: `🔀 Очередь перемешана (${queue.queue.length} треков).`,
    };
  }

  remove(guildId, oneBasedIndex) {
    const queue = this.queues.get(guildId);
    if (!queue || queue.queue.length === 0) {
      return { ok: false, message: 'Очередь пуста.' };
    }
    const removed = queue.remove(oneBasedIndex);
    if (!removed) {
      return {
        ok: false,
        message: `Укажите корректный номер трека от 1 до ${queue.queue.length}.`,
      };
    }
    this._emitChange();
    return {
      ok: true,
      removed,
      message: `🗑 Удалён трек **${removed.title}** из очереди.`,
    };
  }

  clear(guildId) {
    const queue = this.queues.get(guildId);
    if (!queue || queue.queue.length === 0) {
      return { ok: false, message: 'Очередь уже пуста.' };
    }
    const count = queue.clear();
    this._emitChange();
    return { ok: true, cleared: count, message: `🧹 Очищено треков из очереди: **${count}**.` };
  }

  handleVoiceStateUpdate(oldState, newState) {
    const guildId = newState?.guild?.id || oldState?.guild?.id;
    if (!guildId) return;

    const session = this.sessions.get(guildId);
    if (!session) return;

    const botUserId = this.client?.user?.id;
    if (botUserId && (oldState?.id === botUserId || newState?.id === botUserId)) {
      if (!newState?.channelId) {
        this.destroyGuild(guildId);
        return;
      }
      if (newState.channelId !== session.channelId) {
        session.channelId = newState.channelId;
      }
    }

    const humanCount = this._countHumansInSessionChannel(session);
    if (humanCount === 0) {
      if (!session.emptyTimer) {
        this._startEmptyTimer(session);
      }
    } else {
      this._clearEmptyTimer(session);
    }

    this._emitChange();
  }

  destroyGuild(guildId, { ignoreMessageId = null } = {}) {
    const key = String(guildId);
    const session = this.sessions.get(key);
    const queue = this.queues.get(key);
    if (queue) {
      queue.stop();
    }
    if (!session) {
      return false;
    }

    this.sessions.delete(key);
    this._cleanupSessionResources(session);
    this._clearPlayerMessageComponents(session, { ignoreMessageId, syncEmbed: false });
    try {
      if (session.connection.state.status !== VoiceConnectionStatus.Destroyed) {
        session.connection.destroy();
      }
    } catch {
      // ignore already destroyed
    }
    this._emitChange();
    return true;
  }

  destroyAll() {
    for (const guildId of [...this.sessions.keys()]) {
      this.destroyGuild(guildId);
    }
  }

  getVoiceSessionsByDiscordUser(client = this.client) {
    const result = {};
    if (!client?.guilds?.cache) {
      return result;
    }

    for (const [guildId, session] of this.sessions.entries()) {
      if (session.connection?.state?.status === VoiceConnectionStatus.Destroyed) {
        continue;
      }
      const guild = client.guilds.cache.get(guildId);
      if (!guild) continue;

      const channel =
        guild.channels?.cache?.get(session.channelId) || guild.members?.me?.voice?.channel;
      if (!channel?.members) continue;

      const queue = this.getQueue(guildId);
      const nowPlaying = queue.current
        ? {
            video_id: queue.current.videoId,
            title: queue.current.title,
            artist: queue.current.artist,
            thumbnail_url: queue.current.thumbnailUrl || '',
            duration_seconds: queue.current.durationSeconds || 0,
          }
        : null;

      const basePayload = {
        in_voice: true,
        guild_id: guild.id,
        guild_name: guild.name,
        channel_name: channel.name,
        now_playing: nowPlaying,
        paused: Boolean(queue.paused),
        volume: queue.volume,
        loop_mode: queue.loopMode,
        queue_length: queue.queue.length,
        position_seconds: queue.getPositionSeconds(),
      };

      for (const member of channel.members.values()) {
        if (member.user?.bot) continue;
        result[member.id] = {
          ...basePayload,
          now_playing: nowPlaying ? { ...nowPlaying } : null,
        };
      }
    }

    return result;
  }
}
