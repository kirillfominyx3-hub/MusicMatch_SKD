import { buildInviteUrl, config } from './config.js';
import { normalizeTrack } from './musicApi.js';

const HEARTBEAT_INTERVAL_MS = 15_000;
const HEARTBEAT_DEBOUNCE_MS = 500;
const LONG_POLL_TIMEOUT_MS = 25_000;
const DEFAULT_REQUEST_TIMEOUT_MS = 10_000;
const MAX_PLAYLIST_TRACKS = 100;
const COMMAND_DEDUP_TTL_MS = 2 * 60 * 1000;
const MAX_TRACKED_COMMAND_IDS = 1000;
const REMOTE_CONTROL_ACTIONS_WITHOUT_VOICE = new Set([
  'stop',
  'leave',
  'volume',
  'skip',
  'pause',
]);

function stripMarkdown(text) {
  return String(text || '').replace(/\*\*/g, '');
}

function delay(ms, signal) {
  return new Promise((resolve) => {
    if (signal?.aborted) {
      resolve();
      return;
    }
    const timer = setTimeout(() => {
      signal?.removeEventListener('abort', onAbort);
      resolve();
    }, ms);
    if (typeof timer.unref === 'function') {
      timer.unref();
    }
    const onAbort = () => {
      clearTimeout(timer);
      resolve();
    };
    signal?.addEventListener('abort', onAbort, { once: true });
  });
}

export function findUserVoiceChannel(client, discordUserId) {
  if (!client?.guilds?.cache || !discordUserId) {
    return null;
  }
  const uid = String(discordUserId);
  for (const guild of client.guilds.cache.values()) {
    const voiceState = guild.voiceStates?.cache?.get(uid);
    if (voiceState?.channel) {
      return {
        guild,
        voiceChannel: voiceState.channel,
        member: voiceState.member || guild.members?.cache?.get(uid) || null,
      };
    }

    if (guild.channels?.cache) {
      for (const ch of guild.channels.cache.values()) {
        if (ch.isVoiceBased?.() && ch.members?.has(uid)) {
          return {
            guild,
            voiceChannel: ch,
            member: ch.members.get(uid) || null,
          };
        }
      }
    }
  }
  return null;
}

export class MusicMatchBridge {
  constructor({
    apiUrl = config.musicmatchApiUrl,
    internalSecret = config.internalSecret,
    client = null,
    voiceEngine = null,
    fetchImpl = fetch,
    heartbeatIntervalMs = HEARTBEAT_INTERVAL_MS,
    heartbeatDebounceMs = HEARTBEAT_DEBOUNCE_MS,
  } = {}) {
    this.apiUrl = String(apiUrl || config.musicmatchApiUrl).replace(/\/+$/, '');
    this.internalSecret = String(internalSecret || '').trim();
    this.client = client;
    this.voiceEngine = voiceEngine;
    this.fetchImpl = fetchImpl;
    this.heartbeatIntervalMs = heartbeatIntervalMs;
    this.heartbeatDebounceMs = heartbeatDebounceMs;

    this.running = false;
    this._heartbeatTimer = null;
    this._debounceTimer = null;
    this._stopController = null;
    this._pollPromise = null;
    this._processedCommandIds = new Map();
  }

  setClient(client) {
    this.client = client;
  }

  setVoiceEngine(voiceEngine) {
    this.voiceEngine = voiceEngine;
  }

  get isConfigured() {
    return Boolean(this.internalSecret);
  }

  async _request(path, { method = 'GET', body = undefined, timeoutMs = DEFAULT_REQUEST_TIMEOUT_MS, signal = null } = {}) {
    if (!this.internalSecret) {
      throw new Error('DISCORD_INTERNAL_SECRET не настроен.');
    }

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    if (typeof timer.unref === 'function') {
      timer.unref();
    }

    const onExternalAbort = () => controller.abort();
    if (signal) {
      if (signal.aborted) {
        clearTimeout(timer);
        const err = new Error('Aborted');
        err.name = 'AbortError';
        throw err;
      }
      signal.addEventListener('abort', onExternalAbort, { once: true });
    }

    try {
      const headers = {
        'X-Discord-Bot-Secret': this.internalSecret,
        Accept: 'application/json',
        'User-Agent': 'MusicMatchDiscordBot/1.0',
      };
      const init = {
        method,
        headers,
        signal: controller.signal,
      };
      if (body !== undefined) {
        headers['Content-Type'] = 'application/json';
        init.body = JSON.stringify(body);
      }

      const res = await this.fetchImpl(`${this.apiUrl}${path}`, init);
      const text = await res.text();
      let data = {};
      if (text) {
        try {
          data = JSON.parse(text);
        } catch {
          data = { raw: text };
        }
      }

      if (!res.ok) {
        const err = new Error(data?.error || data?.detail || `HTTP ${res.status}`);
        err.status = res.status;
        err.data = data;
        throw err;
      }
      return data;
    } finally {
      clearTimeout(timer);
      signal?.removeEventListener('abort', onExternalAbort);
    }
  }

  buildHeartbeatPayload() {
    const botId = this.client?.user?.id || '';
    const botUsername = this.client?.user?.tag || this.client?.user?.username || '';
    const guildCount = this.client?.guilds?.cache?.size ?? 0;
    const voiceSessions = this.voiceEngine
      ? this.voiceEngine.getVoiceSessionsByDiscordUser(this.client)
      : {};

    return {
      bot_id: botId,
      bot_username: botUsername,
      invite_url: buildInviteUrl(botId),
      guild_count: guildCount,
      voice_sessions: voiceSessions,
    };
  }

  async sendHeartbeat(payloadOverride = null) {
    if (!this.isConfigured) {
      return { ok: false, skipped: true };
    }
    const payload = payloadOverride || this.buildHeartbeatPayload();
    return this._request('/discord/internal/heartbeat', {
      method: 'POST',
      body: payload,
    });
  }

  async consumeLink({ code, discordUserId, discordUsername, guildId = '', guildName = '' }) {
    return this._request('/discord/internal/consume-link', {
      method: 'POST',
      body: {
        code: String(code || '').trim(),
        discord_user_id: String(discordUserId || '').trim(),
        discord_username: String(discordUsername || '').trim(),
        guild_id: String(guildId || '').trim(),
        guild_name: String(guildName || '').trim(),
      },
    });
  }

  async unlinkUser(discordUserId) {
    return this._request('/discord/internal/unlink', {
      method: 'POST',
      body: {
        discord_user_id: String(discordUserId || '').trim(),
      },
    });
  }

  async pollCommands({ signal = null } = {}) {
    const data = await this._request('/discord/internal/commands', {
      method: 'GET',
      timeoutMs: LONG_POLL_TIMEOUT_MS,
      signal,
    });
    return Array.isArray(data?.commands) ? data.commands : [];
  }

  async ackCommand(id, ok, message) {
    return this._request('/discord/internal/commands/ack', {
      method: 'POST',
      body: {
        id: String(id || ''),
        ok: Boolean(ok),
        message: stripMarkdown(message || ''),
      },
    });
  }

  async getUserLikes(discordUserId) {
    const qs = new URLSearchParams({ discord_user_id: String(discordUserId || '').trim() });
    const data = await this._request(`/discord/internal/user-likes?${qs.toString()}`, {
      method: 'GET',
    });
    const tracks = Array.isArray(data?.tracks)
      ? data.tracks.map((t) => normalizeTrack(t)).filter(Boolean)
      : [];
    return {
      linked: Boolean(data?.linked),
      username: data?.username || '',
      tracks,
    };
  }

  async getUserPlaylists(discordUserId) {
    const qs = new URLSearchParams({ discord_user_id: String(discordUserId || '').trim() });
    const data = await this._request(`/discord/internal/user-playlists?${qs.toString()}`, {
      method: 'GET',
    });
    const playlists = Array.isArray(data?.playlists)
      ? data.playlists.map((pl) => ({
          id: pl?.id ?? '',
          name: String(pl?.name || 'Плейлист'),
          description: String(pl?.description || ''),
          coverColor: String(pl?.cover_color || '#5E5CE6'),
          tracks: Array.isArray(pl?.tracks)
            ? pl.tracks.map((t) => normalizeTrack(t)).filter(Boolean)
            : [],
        }))
      : [];
    return {
      linked: Boolean(data?.linked),
      username: data?.username || '',
      playlists,
    };
  }

  async createUserPlaylist(discordUserId, { name, description = '', coverColor = '#5E5CE6' }) {
    const data = await this._request('/discord/internal/user-playlists/create', {
      method: 'POST',
      body: {
        discord_user_id: String(discordUserId || '').trim(),
        name: String(name || '').trim(),
        description: String(description || '').trim(),
        cover_color: String(coverColor || '#5E5CE6').trim(),
      },
    });
    return {
      id: data?.id ?? '',
      name: String(data?.name || name || 'Плейлист'),
      description: String(data?.description || description || ''),
      coverColor: String(data?.cover_color || coverColor || '#5E5CE6'),
      tracks: [],
    };
  }

  async addTrackToUserPlaylist(discordUserId, playlistId, track) {
    const payloadTrack = {
      id: String(track?.id || track?.videoId || '').trim(),
      videoId: String(track?.videoId || track?.id || '').trim(),
      title: String(track?.title || 'Без названия'),
      artist: String(track?.artist || 'Неизвестный исполнитель'),
      duration_seconds: Number(track?.durationSeconds || track?.duration || 0),
      thumbnailUrl: String(track?.thumbnailUrl || track?.thumbnail_url || ''),
      source: String(track?.source || 'youtube'),
    };
    const data = await this._request('/discord/internal/user-playlists/add-track', {
      method: 'POST',
      body: {
        discord_user_id: String(discordUserId || '').trim(),
        playlist_id: String(playlistId || '').trim(),
        track: payloadTrack,
      },
    });
    return {
      id: data?.id ?? playlistId,
      name: String(data?.name || 'Плейлист'),
      description: String(data?.description || ''),
      coverColor: String(data?.cover_color || '#5E5CE6'),
      tracks: Array.isArray(data?.tracks)
        ? data.tracks.map((t) => normalizeTrack(t)).filter(Boolean)
        : [],
    };
  }

  async removeTrackFromUserPlaylist(discordUserId, playlistId, trackId) {
    const data = await this._request('/discord/internal/user-playlists/remove-track', {
      method: 'POST',
      body: {
        discord_user_id: String(discordUserId || '').trim(),
        playlist_id: String(playlistId || '').trim(),
        track_id: String(trackId || '').trim(),
      },
    });
    return {
      id: data?.id ?? playlistId,
      name: String(data?.name || 'Плейлист'),
      description: String(data?.description || ''),
      coverColor: String(data?.cover_color || '#5E5CE6'),
      tracks: Array.isArray(data?.tracks)
        ? data.tracks.map((t) => normalizeTrack(t)).filter(Boolean)
        : [],
    };
  }

  async deleteUserPlaylist(discordUserId, playlistId) {
    return this._request('/discord/internal/user-playlists/delete', {
      method: 'POST',
      body: {
        discord_user_id: String(discordUserId || '').trim(),
        playlist_id: String(playlistId || '').trim(),
      },
    });
  }

  async createActivityToken(discordUserId) {
    const data = await this._request('/discord/internal/activity-token', {
      method: 'POST',
      body: {
        discord_user_id: String(discordUserId || '').trim(),
      },
    });
    return {
      token: String(data?.token || ''),
      username: String(data?.username || ''),
      expiresIn: Number(data?.expires_in || 300),
    };
  }

  triggerImmediateHeartbeat() {
    if (!this.running || !this.isConfigured) {
      return;
    }
    if (this._debounceTimer) {
      clearTimeout(this._debounceTimer);
    }
    this._debounceTimer = setTimeout(() => {
      this._debounceTimer = null;
      this.sendHeartbeat().catch((err) => {
        console.warn('[Bridge] Immediate heartbeat failed:', err.message);
      });
    }, this.heartbeatDebounceMs);
    if (typeof this._debounceTimer.unref === 'function') {
      this._debounceTimer.unref();
    }
  }

  _isDuplicateCommand(id) {
    if (!id) return false;
    const now = Date.now();
    for (const [key, seenAt] of this._processedCommandIds) {
      if (now - seenAt <= COMMAND_DEDUP_TTL_MS) break;
      this._processedCommandIds.delete(key);
    }
    if (this._processedCommandIds.has(id)) {
      return true;
    }
    this._processedCommandIds.set(id, now);
    while (this._processedCommandIds.size > MAX_TRACKED_COMMAND_IDS) {
      const oldest = this._processedCommandIds.keys().next().value;
      if (oldest === undefined) break;
      this._processedCommandIds.delete(oldest);
    }
    return false;
  }

  _findControlGuildForUser(discordUserId) {
    const guilds = this.client?.guilds?.cache;
    if (!guilds) return null;

    const connected = [];
    for (const guild of guilds.values()) {
      const botChannelId = this.voiceEngine.getGuildChannelId?.(guild.id);
      if (botChannelId) {
        connected.push(guild);
      }
    }
    if (connected.length === 0) return null;

    const memberGuild = connected.find((guild) => {
      const cachedMember = guild.members?.cache?.get?.(discordUserId);
      const voiceMember = guild.voiceStates?.cache?.get?.(discordUserId)?.member;
      return Boolean(cachedMember || voiceMember);
    });
    if (memberGuild) return memberGuild;
    if (connected.length === 1) return connected[0];

    const activeGuilds = connected.filter((guild) => {
      const queue = this.voiceEngine.getQueue?.(guild.id);
      return Boolean(queue?.current);
    });
    if (activeGuilds.length === 1) return activeGuilds[0];
    return null;
  }

  async executeRemoteCommand(cmd) {
    const id = cmd?.id || '';
    const type = String(cmd?.type || '').trim();
    const discordUserId = String(cmd?.discord_user_id || '').trim();

    if (id && this._isDuplicateCommand(id)) {
      return { ok: true, message: 'Команда уже обработана.' };
    }

    if (!this.client || !this.voiceEngine) {
      const msg = 'Бот ещё не готов к обработке команд.';
      if (id) await this.ackCommand(id, false, msg).catch(() => {});
      return { ok: false, message: msg };
    }

    const sendResult = async (ok, message) => {
      const clean = stripMarkdown(message);
      if (id) {
        await this.ackCommand(id, ok, clean).catch((err) => {
          console.warn(`[Bridge] Failed to ACK command ${id}:`, err.message);
        });
      }
      this.triggerImmediateHeartbeat();
      return { ok, message: clean };
    };

    try {
      const found = findUserVoiceChannel(this.client, discordUserId);

      if (type === 'play') {
        if (!found) {
          return await sendResult(
            false,
            'Зайдите в любой голосовой канал на сервере с ботом и повторите попытку!'
          );
        }
        const botChannelId = this.voiceEngine.getGuildChannelId?.(found.guild.id);
        if (botChannelId && botChannelId !== found.voiceChannel.id) {
          return await sendResult(
            false,
            'Бот сейчас занят в другом голосовом канале на этом сервере.'
          );
        }

        const requester = found.member?.displayName || found.member?.user?.username || 'MusicMatch Web';
        const track = normalizeTrack(cmd.track, requester);
        if (!track) {
          return await sendResult(false, 'Не удалось распознать трек для воспроизведения.');
        }

        const res = await this.voiceEngine.playTrack(found.voiceChannel, track, {
          playNow: Boolean(cmd.play_now),
        });
        if (res.startedImmediately) {
          this.voiceEngine._sendNowPlayingToTextChannel(found.guild.id).catch(() => {});
        }
        const msg = res.startedImmediately
          ? `Включаю в «${found.voiceChannel.name}»: ${track.title} — ${track.artist}`
          : `Добавлено в очередь (#${res.position}): ${track.title} — ${track.artist}`;
        return await sendResult(true, msg);
      }

      if (type === 'play_playlist') {
        if (!found) {
          return await sendResult(
            false,
            'Зайдите в любой голосовой канал на сервере с ботом и повторите попытку!'
          );
        }
        const botChannelId = this.voiceEngine.getGuildChannelId?.(found.guild.id);
        if (botChannelId && botChannelId !== found.voiceChannel.id) {
          return await sendResult(
            false,
            'Бот сейчас занят в другом голосовом канале на этом сервере.'
          );
        }

        const requester = found.member?.displayName || found.member?.user?.username || 'MusicMatch Web';
        const rawTracks = Array.isArray(cmd.tracks) ? cmd.tracks.slice(0, MAX_PLAYLIST_TRACKS) : [];
        const tracks = rawTracks.map((t) => normalizeTrack(t, requester)).filter(Boolean);
        if (tracks.length === 0) {
          return await sendResult(false, 'Плейлист не содержит треков для воспроизведения.');
        }

        const res = await this.voiceEngine.playTracks(found.voiceChannel, tracks);
        if (res.limitReached && res.added === 0) {
          return await sendResult(false, res.message || 'Очередь заполнена.');
        }
        if (res.startedImmediately) {
          this.voiceEngine._sendNowPlayingToTextChannel(found.guild.id).catch(() => {});
        }
        const plName = String(cmd.playlist_name || 'Плейлист').trim();
        const limitNote = res.limitReached && res.message ? ` ${res.message}` : '';
        return await sendResult(
          true,
          `Плейлист «${plName}» добавлен в «${found.voiceChannel.name}» (${res.added} треков).${limitNote}`
        );
      }

      if (type === 'control') {
        const action = String(cmd.action || '').trim().toLowerCase();
        const value = String(cmd.value ?? '').trim();
        const canControlWithoutVoice = REMOTE_CONTROL_ACTIONS_WITHOUT_VOICE.has(action);

        if (!found && !canControlWithoutVoice) {
          return await sendResult(
            false,
            'Зайдите в любой голосовой канал на сервере с ботом и повторите попытку!'
          );
        }

        let guildId = found?.guild?.id || null;
        let botChannelId = guildId ? this.voiceEngine.getGuildChannelId(guildId) : null;

        if (canControlWithoutVoice && !botChannelId) {
          const guild = this._findControlGuildForUser(discordUserId);
          if (guild) {
            guildId = guild.id;
            botChannelId = this.voiceEngine.getGuildChannelId(guild.id);
          }
        }

        if (!guildId || !botChannelId) {
          return await sendResult(false, 'Бот сейчас не подключён к голосовому каналу.');
        }
        if (
          found &&
          !canControlWithoutVoice &&
          botChannelId !== found.voiceChannel.id
        ) {
          return await sendResult(
            false,
            'Вы должны находиться в одном голосовом канале с ботом для управления плеером.'
          );
        }

        let res;
        switch (action) {
          case 'pause':
            res = this.voiceEngine.pause(guildId);
            break;
          case 'resume':
            res = this.voiceEngine.resume(guildId);
            break;
          case 'skip':
            res = this.voiceEngine.skip(guildId);
            break;
          case 'previous':
            res = this.voiceEngine.previous(guildId);
            break;
          case 'stop':
            res = this.voiceEngine.stop(guildId);
            break;
          case 'leave':
            res = this.voiceEngine.leave(guildId);
            break;
          case 'shuffle':
            res = this.voiceEngine.shuffle(guildId);
            break;
          case 'loop':
            res = ['off', 'track', 'queue'].includes(value.toLowerCase())
              ? this.voiceEngine.setLoop(guildId, value.toLowerCase())
              : this.voiceEngine.cycleLoop(guildId);
            break;
          case 'volume':
            res = this.voiceEngine.setVolume(
              guildId,
              value === '' ? Number.NaN : Number(value)
            );
            break;
          default:
            res = { ok: false, message: `Неизвестная команда управления: ${action}` };
        }
        if (res.ok && action !== 'leave' && typeof this.voiceEngine.refreshPlayerMessage === 'function') {
          this.voiceEngine.refreshPlayerMessage(guildId);
        }
        return await sendResult(res.ok, res.message);
      }

      return await sendResult(false, `Неподдерживаемый тип команды: ${type}`);
    } catch (err) {
      return await sendResult(false, err?.message || 'Ошибка выполнения команды.');
    }
  }

  start() {
    if (this.running) return;
    if (!this.isConfigured) {
      console.warn(
        '[Bridge] DISCORD_INTERNAL_SECRET не задан — синхронизация с сайтом MusicMatch отключена.'
      );
      return;
    }

    this.running = true;
    this._stopController = new AbortController();

    this.sendHeartbeat().catch((err) => {
      console.warn('[Bridge] Initial heartbeat failed:', err.message);
    });

    this._heartbeatTimer = setInterval(() => {
      this.sendHeartbeat().catch((err) => {
        console.warn('[Bridge] Heartbeat failed:', err.message);
      });
    }, this.heartbeatIntervalMs);
    if (typeof this._heartbeatTimer.unref === 'function') {
      this._heartbeatTimer.unref();
    }

    this._pollPromise = this._pollLoop();
  }

  async _pollLoop() {
    let backoffMs = 1_000;
    const signal = this._stopController.signal;

    while (this.running && !signal.aborted) {
      try {
        const commands = await this.pollCommands({ signal });
        backoffMs = 1_000;
        for (const cmd of commands) {
          if (!this.running || signal.aborted) break;
          await this.executeRemoteCommand(cmd);
        }
      } catch (err) {
        if (!this.running || signal.aborted) {
          break;
        }
        if (err?.name !== 'AbortError') {
          console.warn(`[Bridge] Command poll error (retry in ${backoffMs}ms):`, err.message);
        }
        await delay(backoffMs, signal);
        backoffMs = Math.min(backoffMs * 2, 15_000);
      }
    }
  }

  stop() {
    this.running = false;
    if (this._heartbeatTimer) {
      clearInterval(this._heartbeatTimer);
      this._heartbeatTimer = null;
    }
    if (this._debounceTimer) {
      clearTimeout(this._debounceTimer);
      this._debounceTimer = null;
    }
    if (this._stopController) {
      this._stopController.abort();
      this._stopController = null;
    }
  }
}
