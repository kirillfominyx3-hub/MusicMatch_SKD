import crypto from 'node:crypto';
import {
  ActionRowBuilder,
  ButtonBuilder,
  ButtonStyle,
  EmbedBuilder,
  MessageFlags,
  ModalBuilder,
  SlashCommandBuilder,
  TextInputBuilder,
  TextInputStyle,
} from 'discord.js';
import { config } from './config.js';
import {
  COLOR_BLURPLE,
  COLOR_CYAN,
  COLOR_ERROR,
  COLOR_SUCCESS,
  buildHelpEmbed,
  buildMenuAccountPayload,
  buildMenuAddTrackResultsPayload,
  buildMenuHomePayload,
  buildMenuPlayerPayload,
  buildMenuPlaylistDetailPayload,
  buildMenuPlaylistsPayload,
  buildMenuQueuePayload,
  buildMenuRemoveTrackPayload,
  buildMenuTrendsPayload,
  buildNowPlayingEmbed,
  buildPlayerControls,
  buildPlaylistSelectComponents,
  buildQueueEmbed,
  buildSearchSelectComponents,
  formatDuration,
} from './embeds.js';
import { getTrending, isVKMusicUrl, resolveQueryOrUrl, searchTracks } from './musicApi.js';

const CACHE_TTL_MS = 5 * 60 * 1000;
const MAX_PLAYLIST_TRACKS = 100;

export function buildSlashCommands() {
  return [
    new SlashCommandBuilder()
      .setName('play')
      .setDescription('Включить трек по названию или ссылке (YouTube / VK / Spotify / SoundCloud)')
      .addStringOption((opt) =>
        opt
          .setName('query')
          .setDescription('Название трека, исполнитель или ссылка')
          .setRequired(true)
          .setAutocomplete(true)
      )
      .addBooleanOption((opt) =>
        opt
          .setName('play_now')
          .setDescription('Включить немедленно, не дожидаясь очереди')
          .setRequired(false)
      ),

    new SlashCommandBuilder()
      .setName('search')
      .setDescription('Найти треки в MusicMatch и выбрать нужный из списка')
      .addStringOption((opt) =>
        opt
          .setName('query')
          .setDescription('Поисковый запрос')
          .setRequired(true)
      ),

    new SlashCommandBuilder()
      .setName('trending')
      .setDescription('Показать популярные треки MusicMatch')
      .addStringOption((opt) =>
        opt
          .setName('source')
          .setDescription('Источник чарта')
          .setRequired(false)
          .addChoices(
            { name: 'Все источники', value: 'all' },
            { name: 'VK Музыка', value: 'vk' },
            { name: 'YouTube', value: 'youtube' },
            { name: 'Spotify', value: 'spotify' },
            { name: 'SoundCloud', value: 'soundcloud' }
          )
      )
      .addBooleanOption((opt) =>
        opt
          .setName('play_all')
          .setDescription('Сразу добавить подборку в очередь')
          .setRequired(false)
      ),

    new SlashCommandBuilder()
      .setName('skip')
      .setDescription('Пропустить текущий трек'),

    new SlashCommandBuilder()
      .setName('previous')
      .setDescription('Вернуться к предыдущему треку'),

    new SlashCommandBuilder()
      .setName('pause')
      .setDescription('Поставить воспроизведение на паузу'),

    new SlashCommandBuilder()
      .setName('resume')
      .setDescription('Продолжить воспроизведение'),

    new SlashCommandBuilder()
      .setName('stop')
      .setDescription('Остановить воспроизведение и очистить очередь'),

    new SlashCommandBuilder()
      .setName('join')
      .setDescription('Подключить бота к вашему голосовому каналу'),

    new SlashCommandBuilder()
      .setName('leave')
      .setDescription('Отключить бота от голосового канала'),

    new SlashCommandBuilder()
      .setName('queue')
      .setDescription('Показать текущую очередь треков')
      .addIntegerOption((opt) =>
        opt
          .setName('page')
          .setDescription('Номер страницы очереди')
          .setMinValue(1)
          .setRequired(false)
      ),

    new SlashCommandBuilder()
      .setName('nowplaying')
      .setDescription('Показать текущий трек и пульт управления'),

    new SlashCommandBuilder()
      .setName('volume')
      .setDescription('Изменить громкость плеера (0–200%)')
      .addIntegerOption((opt) =>
        opt
          .setName('level')
          .setDescription('Уровень громкости от 0 до 200')
          .setMinValue(0)
          .setMaxValue(200)
          .setRequired(true)
      ),

    new SlashCommandBuilder()
      .setName('loop')
      .setDescription('Выбрать режим повтора')
      .addStringOption((opt) =>
        opt
          .setName('mode')
          .setDescription('Режим повтора')
          .setRequired(true)
          .addChoices(
            { name: 'Выкл (off)', value: 'off' },
            { name: 'Текущий трек (track)', value: 'track' },
            { name: 'Вся очередь (queue)', value: 'queue' }
          )
      ),

    new SlashCommandBuilder()
      .setName('shuffle')
      .setDescription('Перемешать треки в очереди'),

    new SlashCommandBuilder()
      .setName('remove')
      .setDescription('Удалить трек из очереди по номеру')
      .addIntegerOption((opt) =>
        opt
          .setName('position')
          .setDescription('Номер трека в очереди (начиная с 1)')
          .setMinValue(1)
          .setRequired(true)
      ),

    new SlashCommandBuilder()
      .setName('clear')
      .setDescription('Очистить предстоящую очередь (текущий трек продолжит играть)'),

    new SlashCommandBuilder()
      .setName('link')
      .setDescription('Привязать аккаунт MusicMatch (по коду или получить ссылку на профиль)')
      .addStringOption((opt) =>
        opt
          .setName('code')
          .setDescription('Одноразовый код из Профиля, например MM-4K9X2P')
          .setRequired(false)
      ),

    new SlashCommandBuilder()
      .setName('connect')
      .setDescription('Подключить аккаунт MusicMatch к Discord (код или ссылка)')
      .addStringOption((opt) =>
        opt
          .setName('code')
          .setDescription('Одноразовый код из Профиля, например MM-4K9X2P')
          .setRequired(false)
      ),

    new SlashCommandBuilder()
      .setName('bind')
      .setDescription('Быстрая привязка профиля MusicMatch к Discord')
      .addStringOption((opt) =>
        opt
          .setName('code')
          .setDescription('Одноразовый код из Профиля, например MM-4K9X2P')
          .setRequired(false)
      ),

    new SlashCommandBuilder()
      .setName('site')
      .setDescription('Ссылки на сайт MusicMatch, профиль и приглашение бота'),

    new SlashCommandBuilder()
      .setName('unlink')
      .setDescription('Отвязать аккаунт MusicMatch от вашего Discord'),

    new SlashCommandBuilder()
      .setName('likes')
      .setDescription('Включить ваши любимые треки из MusicMatch'),

    new SlashCommandBuilder()
      .setName('playlist')
      .setDescription('Выбрать и включить ваш плейлист из MusicMatch'),

    new SlashCommandBuilder()
      .setName('help')
      .setDescription('Показать список всех команд MusicMatch Discord Bot'),

    new SlashCommandBuilder()
      .setName('menu')
      .setDescription('Открыть интерактивное меню управления, плейлистов и поиска'),
  ];
}

export function getSlashCommandsJson() {
  return buildSlashCommands().map((cmd) => cmd.toJSON());
}

export class InteractionRouter {
  constructor({
    voiceEngine,
    bridge,
    apiUrl = config.musicmatchApiUrl,
    appUrl = config.appPublicUrl,
  }) {
    this.voiceEngine = voiceEngine;
    this.bridge = bridge;
    this.apiUrl = apiUrl;
    this.appUrl = appUrl;
    this.searchCache = new Map();
    this.playlistCache = new Map();
    this.menuSearchCache = new Map();
  }

  _pruneCache(map) {
    const now = Date.now();
    for (const [k, v] of map.entries()) {
      if (v.expiresAt <= now) {
        map.delete(k);
      }
    }
  }

  _storeSearch(tracks, userId) {
    this._pruneCache(this.searchCache);
    if (this.searchCache.size >= 200) {
      const oldest = this.searchCache.keys().next().value;
      if (oldest !== undefined) this.searchCache.delete(oldest);
    }
    const token = crypto.randomBytes(6).toString('hex');
    this.searchCache.set(token, {
      tracks,
      userId,
      expiresAt: Date.now() + CACHE_TTL_MS,
    });
    return token;
  }

  _storePlaylists(playlists, userId) {
    this._pruneCache(this.playlistCache);
    if (this.playlistCache.size >= 200) {
      const oldest = this.playlistCache.keys().next().value;
      if (oldest !== undefined) this.playlistCache.delete(oldest);
    }
    const token = crypto.randomBytes(6).toString('hex');
    this.playlistCache.set(token, {
      playlists,
      userId,
      expiresAt: Date.now() + CACHE_TTL_MS,
    });
    return token;
  }

  async _replyEphemeral(interaction, content) {
    const payload = { content, flags: MessageFlags.Ephemeral };
    if (interaction.deferred || interaction.replied) {
      return interaction.followUp(payload);
    }
    return interaction.reply(payload);
  }

  _embedOptions(guildId) {
    return typeof this.voiceEngine.getEmbedOptions === 'function'
      ? this.voiceEngine.getEmbedOptions(guildId)
      : {};
  }

  _registerCard(guildId, message) {
    if (message && typeof this.voiceEngine.registerPlayerMessage === 'function') {
      this.voiceEngine.registerPlayerMessage(guildId, message);
    }
  }

  _refreshCard(guildId) {
    if (typeof this.voiceEngine.refreshPlayerMessage === 'function') {
      this.voiceEngine.refreshPlayerMessage(guildId);
    }
  }

  async _replyWithPlayerCard(interaction, guildId, queue, content = undefined) {
    const payload = {
      embeds: [buildNowPlayingEmbed(queue, this.appUrl, this._embedOptions(guildId))],
      components: buildPlayerControls(queue),
    };
    if (content) {
      payload.content = content;
    }
    const replyRes = await interaction.reply(payload);
    let msg = replyRes?.resource?.message || (replyRes?.id ? replyRes : null);
    if (!msg && typeof interaction.fetchReply === 'function') {
      msg = await interaction.fetchReply().catch(() => null);
    }
    this._registerCard(guildId, msg);
  }

  _getMemberVoiceChannel(interaction) {
    return interaction.member?.voice?.channel || null;
  }

  _checkSameVoiceChannel(interaction, { requireBotConnected = true } = {}) {
    const userVc = this._getMemberVoiceChannel(interaction);
    if (!userVc) {
      return {
        ok: false,
        error: '🔊 Сначала зайдите в голосовой канал!',
      };
    }
    const botChannelId = this.voiceEngine.getGuildChannelId(interaction.guildId);
    if (requireBotConnected && !botChannelId) {
      return {
        ok: false,
        error: 'Бот сейчас не находится в голосовом канале.',
      };
    }
    if (botChannelId && botChannelId !== userVc.id) {
      return {
        ok: false,
        error: '🔊 Вы должны находиться в том же голосовом канале, что и бот!',
      };
    }
    return { ok: true, voiceChannel: userVc };
  }

  async handleInteraction(interaction) {
    try {
      if (interaction.isAutocomplete()) {
        await this.handleAutocomplete(interaction);
      } else if (interaction.isChatInputCommand()) {
        await this.handleSlashCommand(interaction);
      } else if (interaction.isButton()) {
        await this.handleButton(interaction);
      } else if (interaction.isStringSelectMenu()) {
        await this.handleSelectMenu(interaction);
      } else if (interaction.isModalSubmit()) {
        await this.handleModalSubmit(interaction);
      }
    } catch (err) {
      console.error('[Commands] Interaction error:', err);
      const message = `❌ Произошла ошибка: ${err?.message || 'неизвестная ошибка'}`;
      try {
        if (interaction.deferred) {
          await interaction.editReply({ content: message, embeds: [], components: [] });
        } else if (interaction.replied) {
          await interaction.followUp({ content: message, flags: MessageFlags.Ephemeral });
        } else {
          await interaction.reply({ content: message, flags: MessageFlags.Ephemeral });
        }
      } catch {
        // interaction expired or already handled
      }
    }
  }

  async handleAutocomplete(interaction) {
    if (interaction.commandName !== 'play') {
      await interaction.respond([]).catch(() => {});
      return;
    }
    const raw = String(interaction.options.getFocused() || '').trim();
    if (raw.length < 2 || /^https?:\/\//i.test(raw)) {
      await interaction.respond([]).catch(() => {});
      return;
    }
    const cacheKey = raw.toLowerCase();
    if (!this._acCache) this._acCache = new Map();
    const cached = this._acCache.get(cacheKey);
    if (cached && cached.expiresAt > Date.now()) {
      await interaction.respond(cached.choices).catch(() => {});
      return;
    }
    try {
      const apiBase = String(this.apiUrl || '').replace(/\/+$/, '');
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 2200);
      let tracks = [];
      try {
        const resp = await fetch(
          `${apiBase}/music/suggest?q=${encodeURIComponent(raw)}&limit=10`,
          { signal: controller.signal }
        );
        if (resp.ok) {
          const data = await resp.json();
          tracks = Array.isArray(data?.results) ? data.results : [];
        }
      } finally {
        clearTimeout(timer);
      }
      const seen = new Set();
      const choices = [];
      for (const t of tracks || []) {
        const title = String(t.title || '').trim();
        const artist = String(t.artist || '').trim();
        if (!title) continue;
        const vid = String(t.videoId || t.id || '').trim();
        const durSec = Math.floor(Number(t.duration_seconds ?? t.durationSeconds ?? t.duration ?? 0));
        const durStr =
          durSec > 0
            ? ` (${Math.floor(durSec / 60)}:${String(durSec % 60).padStart(2, '0')})`
            : '';
        const labelBase = artist ? `${title} — ${artist}` : title;
        const maxBase = Math.max(10, 100 - durStr.length);
        const name = (labelBase.length > maxBase ? labelBase.slice(0, maxBase - 1) + '…' : labelBase) + durStr;
        const value = /^[A-Za-z0-9_-]{11}$/.test(vid)
          ? `https://www.youtube.com/watch?v=${vid}`
          : labelBase.slice(0, 100);
        if (!value || seen.has(value)) continue;
        seen.add(value);
        choices.push({ name: name.slice(0, 100), value: value.slice(0, 100) });
        if (choices.length >= 10) break;
      }
      if (this._acCache.size > 150) {
        const firstKey = this._acCache.keys().next().value;
        this._acCache.delete(firstKey);
      }
      this._acCache.set(cacheKey, { choices, expiresAt: Date.now() + 15_000 });
      await interaction.respond(choices).catch(() => {});
    } catch {
      await interaction.respond([]).catch(() => {});
    }
  }

  async handleSlashCommand(interaction) {
    const name = interaction.commandName;

    if (name === 'help') {
      await interaction.reply({
        embeds: [buildHelpEmbed(this.appUrl)],
        flags: MessageFlags.Ephemeral,
      });
      return;
    }

    if (name === 'menu') {
      await interaction.deferReply({ flags: MessageFlags.Ephemeral });
      const queue = interaction.guildId ? this.voiceEngine.getQueue(interaction.guildId) : null;
      let linkedUsername = '';
      let activityUrl = '';
      if (this.bridge?.isConfigured) {
        try {
          const act = await this.bridge.createActivityToken(interaction.user.id);
          if (act?.token) {
            linkedUsername = act.username || '';
            const base = String(this.appUrl || 'https://musicmatch.bond').replace(/\/+$/, '');
            activityUrl = `${base}/activity#auth=${encodeURIComponent(act.token)}`;
          }
        } catch {
          try {
            const likes = await this.bridge.getUserLikes(interaction.user.id);
            if (likes?.linked) linkedUsername = likes.username || '';
          } catch {
            // ignore silent link check failure
          }
        }
      }
      const payload = buildMenuHomePayload(queue, {
        ...this._embedOptions(interaction.guildId),
        linkedUsername,
        activityUrl,
        appUrl: this.appUrl,
      });
      await interaction.editReply(payload);
      return;
    }

    if (name === 'site') {
      const base = String(this.appUrl || config.appPublicUrl).replace(/\/+$/, '');
      const profileUrl = `${base}/#/profile`;
      const inviteUrl = interaction.client?.user?.id
        ? `https://discord.com/oauth2/authorize?client_id=${interaction.client.user.id}&permissions=36785152&scope=bot%20applications.commands`
        : null;
      const buttons = [
        new ButtonBuilder()
          .setLabel('Открыть MusicMatch')
          .setStyle(ButtonStyle.Link)
          .setURL(base),
        new ButtonBuilder()
          .setLabel('Профиль (Код привязки)')
          .setStyle(ButtonStyle.Link)
          .setURL(profileUrl),
      ];
      if (inviteUrl) {
        buttons.push(
          new ButtonBuilder()
            .setLabel('Пригласить бота')
            .setStyle(ButtonStyle.Link)
            .setURL(inviteUrl)
        );
      }
      const embed = new EmbedBuilder()
        .setColor(COLOR_CYAN)
        .setTitle('🔗 Ссылки MusicMatch')
        .setDescription(
          `Откройте сайт или перейдите в Профиль, чтобы получить код для \`/link\`, \`/connect\` или \`/bind\`.`
        );
      await interaction.reply({
        embeds: [embed],
        components: [new ActionRowBuilder().addComponents(...buttons)],
        flags: MessageFlags.Ephemeral,
      });
      return;
    }

    if (name === 'link' || name === 'connect' || name === 'bind') {
      await interaction.deferReply({ flags: MessageFlags.Ephemeral });
      const rawCode = (interaction.options.getString('code') || '').trim();
      if (!rawCode) {
        const base = String(this.appUrl || config.appPublicUrl).replace(/\/+$/, '');
        const profileUrl = `${base}/#/profile`;
        const embed = new EmbedBuilder()
          .setColor(COLOR_CYAN)
          .setTitle('🔗 Привязка аккаунта MusicMatch')
          .setDescription(
            [
              '1. Нажмите кнопку **«Открыть Профиль»** ниже и выберите **Привязать Discord**.',
              '2. Скопируйте одноразовый код (`MM-XXXXXX`).',
              `3. Введите здесь \`/${name} code:MM-XXXXXX\`.`,
            ].join('\n')
          );
        const row = new ActionRowBuilder().addComponents(
          new ButtonBuilder()
            .setLabel('Открыть Профиль')
            .setStyle(ButtonStyle.Link)
            .setURL(profileUrl),
          new ButtonBuilder()
            .setLabel('Открыть сайт MusicMatch')
            .setStyle(ButtonStyle.Link)
            .setURL(base)
        );
        await interaction.editReply({ embeds: [embed], components: [row] });
        return;
      }

      try {
        const res = await this.bridge.consumeLink({
          code: rawCode,
          discordUserId: interaction.user.id,
          discordUsername: interaction.user.tag || interaction.user.username,
          guildId: interaction.guildId || '',
          guildName: interaction.guild?.name || '',
        });
        const embed = new EmbedBuilder()
          .setColor(COLOR_SUCCESS)
          .setTitle('✅ Аккаунт MusicMatch успешно привязан!')
          .setDescription(
            `Ваш Discord связан с аккаунтом **${res.username || 'MusicMatch'}**.\nТеперь вы можете запускать треки прямо с сайта и использовать \`/likes\` и \`/playlist\`!`
          );
        await interaction.editReply({ embeds: [embed] });
      } catch (err) {
        const embed = new EmbedBuilder()
          .setColor(COLOR_ERROR)
          .setTitle('❌ Не удалось привязать аккаунт')
          .setDescription(err?.message || 'Код недействителен или истёк.');
        await interaction.editReply({ embeds: [embed] });
      }
      return;
    }

    if (name === 'unlink') {
      await interaction.deferReply({ flags: MessageFlags.Ephemeral });
      try {
        await this.bridge.unlinkUser(interaction.user.id);
        await interaction.editReply({
          content: '✅ Аккаунт MusicMatch успешно отвязан от вашего Discord.',
        });
      } catch (err) {
        await interaction.editReply({
          content: `❌ Не удалось отвязать аккаунт: ${err?.message || 'ошибка сервера'}`,
        });
      }
      return;
    }

    if (!interaction.inGuild()) {
      await this._replyEphemeral(interaction, 'Эта команда доступна только на сервере Discord.');
      return;
    }

    const guildId = interaction.guildId;
    const requester = interaction.member?.displayName || interaction.user.username;

    switch (name) {
      case 'join': {
        const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        await interaction.deferReply();
        await this.voiceEngine.ensureConnection(check.voiceChannel, interaction.channelId);
        await interaction.editReply({
          content: `🔊 Подключился к голосовому каналу **${check.voiceChannel.name}**! Используйте \`/play\`, чтобы включить музыку.`,
        });
        return;
      }

      case 'leave': {
        const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: true });
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.leave(guildId);
        await interaction.reply({ content: res.message });
        return;
      }

      case 'play': {
        const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        await interaction.deferReply();

        const query = interaction.options.getString('query', true);
        const playNow = interaction.options.getBoolean('play_now') || false;

        const tracks = await resolveQueryOrUrl(query, {
          apiUrl: this.apiUrl,
          limit: 5,
          requestedBy: requester,
        });
        if (!tracks.length) {
          await interaction.editReply({
            content: `🔍 По запросу **${query}** ничего не найдено.`,
          });
          return;
        }

        if (isVKMusicUrl(query) && tracks.length > 1 && !playNow) {
          const batch = tracks.slice(0, MAX_PLAYLIST_TRACKS);
          const res = await this.voiceEngine.playTracks(check.voiceChannel, batch, {
            textChannelId: interaction.channelId,
          });
          const plTitle = tracks.playlistTitle || 'VK Музыка';
          const msg = await interaction.editReply({
            content: `🎵 Загружен плейлист **«${plTitle}»** (${res.added} треков)!`,
            embeds: [buildNowPlayingEmbed(res.queue, this.appUrl, this._embedOptions(guildId))],
            components: buildPlayerControls(res.queue),
          });
          this._registerCard(guildId, msg);
          return;
        }

        const track = tracks[0];
        const res = await this.voiceEngine.playTrack(check.voiceChannel, track, {
          playNow,
          textChannelId: interaction.channelId,
        });

        if (res.startedImmediately) {
          const msg = await interaction.editReply({
            embeds: [buildNowPlayingEmbed(res.queue, this.appUrl, this._embedOptions(guildId))],
            components: buildPlayerControls(res.queue),
          });
          this._registerCard(guildId, msg);
        } else {
          this._refreshCard(guildId);
          const addedEmbed = new EmbedBuilder()
            .setColor(COLOR_BLURPLE)
            .setTitle('➕ Добавлено в очередь')
            .setDescription(
              `**${track.title}** — ${track.artist}\nПозиция в очереди: **#${res.position}**${
                track.durationSeconds > 0 ? ` • \`${formatDuration(track.durationSeconds)}\`` : ''
              }`
            )
            .setFooter({ text: `Запросил: ${requester}` });
          if (track.thumbnailUrl) {
            addedEmbed.setThumbnail(track.thumbnailUrl);
          }
          await interaction.editReply({ embeds: [addedEmbed] });
        }
        return;
      }

      case 'search': {
        await interaction.deferReply();
        const query = interaction.options.getString('query', true);
        const tracks = await searchTracks(query, 10, {
          apiUrl: this.apiUrl,
          requestedBy: requester,
        });
        if (!tracks.length) {
          await interaction.editReply({
            content: `🔍 По запросу **${query}** ничего не найдено.`,
          });
          return;
        }

        const token = this._storeSearch(tracks, interaction.user.id);
        const list = tracks
          .map(
            (t, idx) =>
              `\`${idx + 1}.\` **${t.title}** — ${t.artist} \`[${
                t.durationSeconds > 0 ? formatDuration(t.durationSeconds) : '--:--'
              }]\``
          )
          .join('\n');

        const embed = new EmbedBuilder()
          .setColor(COLOR_CYAN)
          .setTitle(`🔍 Результаты поиска: ${query}`)
          .setDescription(list)
          .setFooter({ text: 'Выберите трек из меню ниже (действует 5 минут)' });

        await interaction.editReply({
          embeds: [embed],
          components: buildSearchSelectComponents(tracks, token),
        });
        return;
      }

      case 'trending': {
        await interaction.deferReply();
        const source = interaction.options.getString('source') || 'all';
        const playAll = interaction.options.getBoolean('play_all') || false;
        const tracks = await getTrending(source, 10, {
          apiUrl: this.apiUrl,
          requestedBy: requester,
        });
        if (!tracks.length) {
          await interaction.editReply({
            content: '⚠️ Не удалось загрузить популярные треки. Попробуйте позже.',
          });
          return;
        }

        if (playAll) {
          const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
          if (!check.ok) {
            await interaction.editReply({ content: check.error });
            return;
          }
          const res = await this.voiceEngine.playTracks(check.voiceChannel, tracks, {
            textChannelId: interaction.channelId,
          });
          const msg = await interaction.editReply({
            content: `🔥 Добавлено популярных треков в очередь: **${res.added}**!`,
            embeds: [buildNowPlayingEmbed(res.queue, this.appUrl, this._embedOptions(guildId))],
            components: buildPlayerControls(res.queue),
          });
          this._registerCard(guildId, msg);
          return;
        }

        const token = this._storeSearch(tracks, interaction.user.id);
        const list = tracks
          .map(
            (t, idx) =>
              `\`${idx + 1}.\` **${t.title}** — ${t.artist} \`[${
                t.durationSeconds > 0 ? formatDuration(t.durationSeconds) : '--:--'
              }]\``
          )
          .join('\n');

        const embed = new EmbedBuilder()
          .setColor(COLOR_CYAN)
          .setTitle(`🔥 Популярные треки (${source})`)
          .setDescription(list)
          .setFooter({ text: 'Выберите трек из меню ниже или используйте play_all: True' });

        await interaction.editReply({
          embeds: [embed],
          components: buildSearchSelectComponents(tracks, token),
        });
        return;
      }

      case 'skip': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.skip(guildId);
        if (!res.ok) {
          await this._replyEphemeral(interaction, res.message);
          return;
        }
        const id = interaction.customId || '';
    if (id.startsWith('mm:menu:')) {
      await this._handleMenuButton(interaction, id);
      return;
    }
    const queue = this.voiceEngine.getQueue(guildId);
        if (queue.current) {
          await this._replyWithPlayerCard(interaction, guildId, queue, res.message);
        } else {
          this._refreshCard(guildId);
          await interaction.reply({ content: res.message });
        }
        return;
      }

      case 'previous': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.previous(guildId);
        if (!res.ok) {
          await this._replyEphemeral(interaction, res.message);
          return;
        }
        const id = interaction.customId || '';
    if (id.startsWith('mm:menu:')) {
      await this._handleMenuButton(interaction, id);
      return;
    }
    const queue = this.voiceEngine.getQueue(guildId);
        await this._replyWithPlayerCard(interaction, guildId, queue, res.message);
        return;
      }

      case 'pause': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.pause(guildId);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({
          content: res.message,
          flags: res.ok ? undefined : MessageFlags.Ephemeral,
        });
        return;
      }

      case 'resume': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.resume(guildId);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({
          content: res.message,
          flags: res.ok ? undefined : MessageFlags.Ephemeral,
        });
        return;
      }

      case 'stop': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.stop(guildId);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({
          content: res.message,
          flags: res.ok ? undefined : MessageFlags.Ephemeral,
        });
        return;
      }

      case 'queue': {
        const page = interaction.options.getInteger('page') || 1;
        const id = interaction.customId || '';
    if (id.startsWith('mm:menu:')) {
      await this._handleMenuButton(interaction, id);
      return;
    }
    const queue = this.voiceEngine.getQueue(guildId);
        const { embed, components } = buildQueueEmbed(queue, page);
        await interaction.reply({ embeds: [embed], components });
        return;
      }

      case 'nowplaying': {
        const id = interaction.customId || '';
    if (id.startsWith('mm:menu:')) {
      await this._handleMenuButton(interaction, id);
      return;
    }
    const queue = this.voiceEngine.getQueue(guildId);
        await this._replyWithPlayerCard(interaction, guildId, queue);
        return;
      }

      case 'volume': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const level = interaction.options.getInteger('level', true);
        const res = this.voiceEngine.setVolume(guildId, level);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({ content: res.message });
        return;
      }

      case 'loop': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const mode = interaction.options.getString('mode', true);
        const res = this.voiceEngine.setLoop(guildId, mode);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({ content: res.message });
        return;
      }

      case 'shuffle': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.shuffle(guildId);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({
          content: res.message,
          flags: res.ok ? undefined : MessageFlags.Ephemeral,
        });
        return;
      }

      case 'remove': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const position = interaction.options.getInteger('position', true);
        const res = this.voiceEngine.remove(guildId, position);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({
          content: res.message,
          flags: res.ok ? undefined : MessageFlags.Ephemeral,
        });
        return;
      }

      case 'clear': {
        const check = this._checkSameVoiceChannel(interaction);
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        const res = this.voiceEngine.clear(guildId);
        if (res.ok) this._refreshCard(guildId);
        await interaction.reply({
          content: res.message,
          flags: res.ok ? undefined : MessageFlags.Ephemeral,
        });
        return;
      }

      case 'likes': {
        const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        await interaction.deferReply();
        let data;
        try {
          data = await this.bridge.getUserLikes(interaction.user.id);
        } catch (err) {
          if (err?.status === 404) {
            await interaction.editReply({
              content:
                '🔗 Ваш аккаунт MusicMatch ещё не привязан. Получите код в Профиле на сайте и выполните `/link <код>`.',
            });
            return;
          }
          throw err;
        }

        if (!data.tracks.length) {
          await interaction.editReply({
            content: '💔 У вас пока нет любимых треков в MusicMatch.',
          });
          return;
        }

        const tagged = data.tracks.slice(0, 25).map((t) => ({ ...t, requestedBy: requester }));
        const res = await this.voiceEngine.playTracks(check.voiceChannel, tagged, {
          textChannelId: interaction.channelId,
        });
        const msg = await interaction.editReply({
          content: `❤️ Загружены любимые треки **${data.username || requester}** (${res.added} шт.)!`,
          embeds: [buildNowPlayingEmbed(res.queue, this.appUrl, this._embedOptions(guildId))],
          components: buildPlayerControls(res.queue),
        });
        this._registerCard(guildId, msg);
        return;
      }

      case 'playlist': {
        await interaction.deferReply({ flags: MessageFlags.Ephemeral });
        let data;
        try {
          data = await this.bridge.getUserPlaylists(interaction.user.id);
        } catch (err) {
          if (err?.status === 404) {
            await interaction.editReply({
              content:
                '🔗 Ваш аккаунт MusicMatch ещё не привязан. Получите код в Профиле на сайте и выполните `/link <код>`.',
            });
            return;
          }
          throw err;
        }

        if (!data.playlists.length) {
          await interaction.editReply({
            content: '📂 У вас пока нет плейлистов в MusicMatch.',
          });
          return;
        }

        const token = this._storePlaylists(data.playlists, interaction.user.id);
        const embed = new EmbedBuilder()
          .setColor(COLOR_BLURPLE)
          .setTitle(`📂 Ваши плейлисты MusicMatch (${data.playlists.length})`)
          .setDescription('Выберите плейлист из меню ниже, чтобы включить его в голосовом канале.');

        await interaction.editReply({
          embeds: [embed],
          components: buildPlaylistSelectComponents(data.playlists, token),
        });
        return;
      }

      default:
        await this._replyEphemeral(interaction, `Неизвестная команда: /${name}`);
    }
  }

  async handleButton(interaction) {
    const id = interaction.customId || '';
    if (!id.startsWith('mm:')) {
      return;
    }
    if (!interaction.inGuild()) {
      await this._replyEphemeral(interaction, 'Кнопки управления работают только на сервере.');
      return;
    }

    const guildId = interaction.guildId;
    if (id.startsWith('mm:menu:')) {
      await this._handleMenuButton(interaction, id);
      return;
    }
    const queue = this.voiceEngine.getQueue(guildId);

    if (id.startsWith('mm:qpage:')) {
      const page = Number.parseInt(id.slice('mm:qpage:'.length), 10) || 1;
      const { embed, components } = buildQueueEmbed(queue, page);
      await interaction.update({ embeds: [embed], components });
      return;
    }

    if (id === 'mm:queue') {
      const { embed, components } = buildQueueEmbed(queue, 1);
      await interaction.reply({
        embeds: [embed],
        components,
        flags: MessageFlags.Ephemeral,
      });
      return;
    }

    const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: true });
    if (!check.ok) {
      await this._replyEphemeral(interaction, check.error);
      return;
    }

    let res;
    switch (id) {
      case 'mm:prev':
        res = this.voiceEngine.previous(guildId);
        break;
      case 'mm:pause':
        res = this.voiceEngine.pause(guildId);
        break;
      case 'mm:resume':
        res = this.voiceEngine.resume(guildId);
        break;
      case 'mm:toggle':
        res = this.voiceEngine.togglePause(guildId);
        break;
      case 'mm:skip':
        res = this.voiceEngine.skip(guildId);
        break;
      case 'mm:loop':
        res = this.voiceEngine.cycleLoop(guildId);
        break;
      case 'mm:shuffle':
        res = this.voiceEngine.shuffle(guildId);
        break;
      case 'mm:voldown':
        res = this.voiceEngine.setVolume(guildId, queue.volume - 15);
        break;
      case 'mm:volup':
        res = this.voiceEngine.setVolume(guildId, queue.volume + 15);
        break;
      case 'mm:stop':
        res = this.voiceEngine.stop(guildId);
        break;
      case 'mm:leave': {
        res = this.voiceEngine.leave(guildId, { ignoreMessageId: interaction.message?.id });
        await interaction.update({
          content: res.message,
          embeds: [],
          components: [],
        });
        return;
      }
      default:
        await this._replyEphemeral(interaction, 'Неизвестное действие кнопки.');
        return;
    }

    if (!res.ok) {
      await this._replyEphemeral(interaction, res.message);
      return;
    }

    const updatedQueue = this.voiceEngine.getQueue(guildId);
    await interaction.update({
      embeds: [buildNowPlayingEmbed(updatedQueue, this.appUrl, this._embedOptions(guildId))],
      components: buildPlayerControls(updatedQueue),
    });
    if (interaction.message) {
      this._registerCard(guildId, interaction.message);
    }
  }

  async handleSelectMenu(interaction) {
    const id = interaction.customId || '';
    if (!id.startsWith('mm:')) {
      return;
    }
    if (!interaction.inGuild()) {
      await this._replyEphemeral(interaction, 'Выбор доступен только на сервере Discord.');
      return;
    }

    const requester = interaction.member?.displayName || interaction.user.username;

    if (id.startsWith('mm:pick:')) {
      const token = id.slice('mm:pick:'.length);
      this._pruneCache(this.searchCache);
      const entry = this.searchCache.get(token);
      if (!entry) {
        await this._replyEphemeral(
          interaction,
          '⏳ Список результатов устарел. Выполните `/search` или `/trending` ещё раз.'
        );
        return;
      }
      if (entry.userId && entry.userId !== interaction.user.id) {
        await this._replyEphemeral(interaction, 'Этот список открыл другой пользователь. Вызовите `/search` для себя.');
        return;
      }

      const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
      if (!check.ok) {
        await this._replyEphemeral(interaction, check.error);
        return;
      }

      const idx = Number.parseInt(interaction.values?.[0] ?? '', 10);
      const chosen = entry.tracks[idx];
      if (!chosen) {
        await this._replyEphemeral(interaction, 'Трек не найден в списке.');
        return;
      }

      await interaction.deferReply();
      const track = { ...chosen, requestedBy: requester };
      const res = await this.voiceEngine.playTrack(check.voiceChannel, track, {
        textChannelId: interaction.channelId,
      });

      if (res.startedImmediately) {
        const msg = await interaction.editReply({
          embeds: [buildNowPlayingEmbed(res.queue, this.appUrl, this._embedOptions(interaction.guildId))],
          components: buildPlayerControls(res.queue),
        });
        this._registerCard(interaction.guildId, msg);
      } else {
        this._refreshCard(interaction.guildId);
        await interaction.editReply({
          content: `➕ Добавлено в очередь (#${res.position}): **${track.title}** — ${track.artist}`,
        });
      }
      return;
    }

    if (id.startsWith('mm:playlist:')) {
      const token = id.slice('mm:playlist:'.length);
      this._pruneCache(this.playlistCache);
      const entry = this.playlistCache.get(token);
      if (!entry) {
        await this._replyEphemeral(
          interaction,
          '⏳ Список плейлистов устарел. Выполните `/playlist` ещё раз.'
        );
        return;
      }
      if (entry.userId && entry.userId !== interaction.user.id) {
        await this._replyEphemeral(interaction, 'Этот список открыл другой пользователь. Вызовите `/playlist` для себя.');
        return;
      }

      const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
      if (!check.ok) {
        await this._replyEphemeral(interaction, check.error);
        return;
      }

      const idx = Number.parseInt(interaction.values?.[0] ?? '', 10);
      const playlist = entry.playlists[idx];
      if (!playlist || !playlist.tracks?.length) {
        await this._replyEphemeral(interaction, 'В выбранном плейлисте нет треков.');
        return;
      }

      await interaction.deferReply();
      const tracks = playlist.tracks.slice(0, MAX_PLAYLIST_TRACKS).map((t) => ({ ...t, requestedBy: requester }));
      const res = await this.voiceEngine.playTracks(check.voiceChannel, tracks, {
        textChannelId: interaction.channelId,
      });
      const limitNote = res.limitReached && res.message ? `\n⚠️ ${res.message}` : '';

      const msg = await interaction.editReply({
        content: `📂 Плейлист **«${playlist.name}»** добавлен в очередь (${res.added} треков)!${limitNote}`,
        embeds: [buildNowPlayingEmbed(res.queue, this.appUrl, this._embedOptions(interaction.guildId))],
        components: buildPlayerControls(res.queue),
      });
      this._registerCard(interaction.guildId, msg);
      return;
    }

    if (id === 'mm:menu:plopen') {
      const plId = String(interaction.values?.[0] || '');
      await interaction.deferUpdate();
      const data = await this.bridge.getUserPlaylists(interaction.user.id);
      const pl = data.playlists.find((p) => String(p.id) === plId);
      if (!pl) {
        await this._replyEphemeral(interaction, 'Плейлист не найден.');
        return;
      }
      await interaction.editReply(buildMenuPlaylistDetailPayload(pl));
      return;
    }

    if (id.startsWith('mm:menu:pladdpick:')) {
      const token = id.slice('mm:menu:pladdpick:'.length);
      this._pruneCache(this.menuSearchCache);
      const entry = this.menuSearchCache.get(token);
      if (!entry || entry.userId !== interaction.user.id) {
        await this._replyEphemeral(interaction, '⏳ Список устарел. Попробуйте добавить трек снова.');
        return;
      }
      const idx = Number.parseInt(interaction.values?.[0] ?? '', 10);
      const track = entry.tracks[idx];
      if (!track) {
        await this._replyEphemeral(interaction, 'Трек не найден.');
        return;
      }
      await interaction.deferUpdate();
      const updated = await this.bridge.addTrackToUserPlaylist(
        interaction.user.id,
        entry.playlistId,
        track
      );
      await interaction.editReply(
        buildMenuPlaylistDetailPayload(updated, {
          statusNote: `✅ Добавлен трек **${track.title}**`,
        })
      );
      return;
    }

    if (id.startsWith('mm:menu:plrempick:')) {
      const plId = id.slice('mm:menu:plrempick:'.length);
      const trackId = String(interaction.values?.[0] || '');
      await interaction.deferUpdate();
      const updated = await this.bridge.removeTrackFromUserPlaylist(
        interaction.user.id,
        plId,
        trackId
      );
      await interaction.editReply(
        buildMenuPlaylistDetailPayload(updated, {
          statusNote: '🗑 Трек удалён из плейлиста',
        })
      );
    }
  }

  async _handleMenuButton(interaction, id) {
    const guildId = interaction.guildId;
    const queue = guildId ? this.voiceEngine.getQueue(guildId) : null;

    if (id === 'mm:menu:home') {
      await interaction.deferUpdate();
      let linkedUsername = '';
      let activityUrl = '';
      if (this.bridge?.isConfigured) {
        try {
          const act = await this.bridge.createActivityToken(interaction.user.id);
          if (act?.token) {
            linkedUsername = act.username || '';
            const base = String(this.appUrl || 'https://musicmatch.bond').replace(/\/+$/, '');
            activityUrl = `${base}/activity#auth=${encodeURIComponent(act.token)}`;
          }
        } catch {
          try {
            const likes = await this.bridge.getUserLikes(interaction.user.id);
            if (likes?.linked) linkedUsername = likes.username || '';
          } catch {
            // silent
          }
        }
      }
      await interaction.editReply(
        buildMenuHomePayload(queue, {
          ...this._embedOptions(guildId),
          linkedUsername,
          activityUrl,
          appUrl: this.appUrl,
        })
      );
      return;
    }

    if (id === 'mm:menu:player') {
      await interaction.update(
        buildMenuPlayerPayload(queue, this.appUrl, this._embedOptions(guildId))
      );
      return;
    }

    if (id === 'mm:menu:trends') {
      await interaction.update(buildMenuTrendsPayload());
      return;
    }

    if (id.startsWith('mm:menu:trend:')) {
      const source = id.slice('mm:menu:trend:'.length) || 'youtube';
      const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
      if (!check.ok) {
        await this._replyEphemeral(interaction, check.error);
        return;
      }
      await interaction.deferUpdate();
      const raw = await getTrending(source, 15, { apiUrl: this.apiUrl });
      const list = raw.slice(0, 15).map((t) => ({ ...t, requestedBy: interaction.user.username }));
      if (!list.length) {
        await interaction.editReply({
          content: 'Не удалось загрузить тренды. Попробуйте другой источник.',
          ...buildMenuTrendsPayload(),
        });
        return;
      }
      const res = await this.voiceEngine.playTracks(check.voiceChannel, list, {
        textChannelId: interaction.channelId,
      });
      await interaction.editReply(
        buildMenuPlayerPayload(res.queue, this.appUrl, this._embedOptions(guildId))
      );
      return;
    }

    if (id === 'mm:menu:queue' || id.startsWith('mm:menu:qpage:')) {
      const page = id.startsWith('mm:menu:qpage:')
        ? Number.parseInt(id.slice('mm:menu:qpage:'.length), 10) || 1
        : 1;
      await interaction.update(buildMenuQueuePayload(queue, page));
      return;
    }

    if (id === 'mm:menu:qshuffle') {
      const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: true });
      if (!check.ok) {
        await this._replyEphemeral(interaction, check.error);
        return;
      }
      this.voiceEngine.shuffle(guildId);
      await interaction.update(buildMenuQueuePayload(this.voiceEngine.getQueue(guildId), 1));
      return;
    }

    if (id === 'mm:menu:qclear') {
      const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: true });
      if (!check.ok) {
        await this._replyEphemeral(interaction, check.error);
        return;
      }
      this.voiceEngine.clear(guildId);
      await interaction.update(buildMenuQueuePayload(this.voiceEngine.getQueue(guildId), 1));
      return;
    }

    if (id === 'mm:menu:search') {
      const modal = new ModalBuilder()
        .setCustomId('mm:modal:search')
        .setTitle('Поиск и запуск трека')
        .addComponents(
          new ActionRowBuilder().addComponents(
            new TextInputBuilder()
              .setCustomId('query')
              .setLabel('Название песни или ссылка')
              .setPlaceholder('Например: The Weeknd Blinding Lights или ссылка YouTube')
              .setStyle(TextInputStyle.Short)
              .setRequired(true)
              .setMaxLength(200)
          )
        );
      await interaction.showModal(modal);
      return;
    }

    if (id === 'mm:menu:account') {
      await interaction.deferUpdate();
      let info = { linked: false, username: '' };
      if (this.bridge?.isConfigured) {
        try {
          const data = await this.bridge.getUserLikes(interaction.user.id);
          info = { linked: Boolean(data?.linked), username: data?.username || '' };
        } catch {
          // silent
        }
      }
      await interaction.editReply(buildMenuAccountPayload(info, this.appUrl));
      return;
    }

    if (id === 'mm:menu:likes') {
      const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
      if (!check.ok) {
        await this._replyEphemeral(interaction, check.error);
        return;
      }
      await interaction.deferUpdate();
      let likes;
      try {
        likes = await this.bridge.getUserLikes(interaction.user.id);
      } catch {
        await this._replyEphemeral(interaction, 'Сначала привяжите аккаунт командой `/link <код>`.');
        return;
      }
      if (!likes?.tracks?.length) {
        await this._replyEphemeral(interaction, 'В любимых пока нет треков.');
        return;
      }
      const list = likes.tracks.slice(0, 25).map((t) => ({ ...t, requestedBy: interaction.user.username }));
      const res = await this.voiceEngine.playTracks(check.voiceChannel, list, {
        textChannelId: interaction.channelId,
      });
      await interaction.editReply(
        buildMenuPlayerPayload(res.queue, this.appUrl, this._embedOptions(guildId))
      );
      return;
    }

    if (id === 'mm:menu:playlists') {
      await interaction.deferUpdate();
      try {
        const data = await this.bridge.getUserPlaylists(interaction.user.id);
        await interaction.editReply(
          buildMenuPlaylistsPayload(data.playlists, {
            linked: data.linked,
            username: data.username,
          })
        );
      } catch {
        await interaction.editReply(buildMenuPlaylistsPayload([], { linked: false }));
      }
      return;
    }

    if (id === 'mm:menu:plcreate') {
      const modal = new ModalBuilder()
        .setCustomId('mm:modal:plcreate')
        .setTitle('Новый плейлист')
        .addComponents(
          new ActionRowBuilder().addComponents(
            new TextInputBuilder()
              .setCustomId('name')
              .setLabel('Название плейлиста')
              .setPlaceholder('Например: Ночная поездка')
              .setStyle(TextInputStyle.Short)
              .setRequired(true)
              .setMaxLength(80)
          ),
          new ActionRowBuilder().addComponents(
            new TextInputBuilder()
              .setCustomId('description')
              .setLabel('Описание (необязательно)')
              .setPlaceholder('Атмосферные треки для дороги...')
              .setStyle(TextInputStyle.Paragraph)
              .setRequired(false)
              .setMaxLength(200)
          )
        );
      await interaction.showModal(modal);
      return;
    }

    if (id.startsWith('mm:menu:plview:')) {
      const plId = id.slice('mm:menu:plview:'.length);
      await interaction.deferUpdate();
      const data = await this.bridge.getUserPlaylists(interaction.user.id);
      const pl = data.playlists.find((p) => String(p.id) === plId);
      if (!pl) {
        await interaction.editReply(
          buildMenuPlaylistsPayload(data.playlists, { linked: data.linked, username: data.username })
        );
        return;
      }
      await interaction.editReply(buildMenuPlaylistDetailPayload(pl));
      return;
    }

    if (id.startsWith('mm:menu:plplay:') || id.startsWith('mm:menu:plshuffle:')) {
      const isShuffle = id.startsWith('mm:menu:plshuffle:');
      const plId = id.slice(isShuffle ? 'mm:menu:plshuffle:'.length : 'mm:menu:plplay:'.length);
      const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
      if (!check.ok) {
        await this._replyEphemeral(interaction, check.error);
        return;
      }
      await interaction.deferUpdate();
      const data = await this.bridge.getUserPlaylists(interaction.user.id);
      const pl = data.playlists.find((p) => String(p.id) === plId);
      if (!pl || !pl.tracks?.length) {
        await this._replyEphemeral(interaction, 'Плейлист пуст.');
        return;
      }
      let tracks = pl.tracks.slice(0, MAX_PLAYLIST_TRACKS).map((t) => ({ ...t, requestedBy: interaction.user.username }));
      if (isShuffle) {
        tracks = [...tracks].sort(() => Math.random() - 0.5);
      }
      const res = await this.voiceEngine.playTracks(check.voiceChannel, tracks, {
        textChannelId: interaction.channelId,
      });
      await interaction.editReply(
        buildMenuPlayerPayload(res.queue, this.appUrl, this._embedOptions(guildId))
      );
      return;
    }

    if (id.startsWith('mm:menu:pladd:')) {
      const plId = id.slice('mm:menu:pladd:'.length);
      const modal = new ModalBuilder()
        .setCustomId(`mm:modal:pladd:${plId}`)
        .setTitle('Добавить трек в плейлист')
        .addComponents(
          new ActionRowBuilder().addComponents(
            new TextInputBuilder()
              .setCustomId('query')
              .setLabel('Название песни или ссылка (YouTube / SC / VK)')
              .setPlaceholder('Вставьте ссылку YouTube или введите название трека')
              .setStyle(TextInputStyle.Short)
              .setRequired(true)
              .setMaxLength(250)
          )
        );
      await interaction.showModal(modal);
      return;
    }

    if (id.startsWith('mm:menu:plremopen:')) {
      const plId = id.slice('mm:menu:plremopen:'.length);
      await interaction.deferUpdate();
      const data = await this.bridge.getUserPlaylists(interaction.user.id);
      const pl = data.playlists.find((p) => String(p.id) === plId);
      if (!pl || !pl.tracks?.length) {
        await interaction.editReply(
          buildMenuPlaylistsPayload(data.playlists, { linked: data.linked, username: data.username })
        );
        return;
      }
      await interaction.editReply(buildMenuRemoveTrackPayload(pl));
      return;
    }

    if (id.startsWith('mm:menu:pldel:')) {
      const plId = id.slice('mm:menu:pldel:'.length);
      await interaction.deferUpdate();
      await this.bridge.deleteUserPlaylist(interaction.user.id, plId);
      const data = await this.bridge.getUserPlaylists(interaction.user.id);
      await interaction.editReply(
        buildMenuPlaylistsPayload(data.playlists, { linked: data.linked, username: data.username })
      );
    }
  }

  async handleModalSubmit(interaction) {
    const id = interaction.customId || '';
    const guildId = interaction.guildId;

    if (id === 'mm:modal:search') {
      const query = interaction.fields.getTextInputValue('query').trim();
      if (!query) {
        await this._replyEphemeral(interaction, 'Введите название трека или ссылку.');
        return;
      }
      const isUrl = /^https?:\/\//i.test(query);
      if (isUrl) {
        const check = this._checkSameVoiceChannel(interaction, { requireBotConnected: false });
        if (!check.ok) {
          await this._replyEphemeral(interaction, check.error);
          return;
        }
        await interaction.deferReply({ flags: MessageFlags.Ephemeral });
        const resolved = await resolveQueryOrUrl(query, { apiUrl: this.apiUrl });
        if (!resolved?.length) {
          await interaction.editReply({ content: '❌ По этой ссылке ничего не найдено.' });
          return;
        }
        const list = resolved.slice(0, MAX_PLAYLIST_TRACKS).map((t) => ({ ...t, requestedBy: interaction.user.username }));
        const res = await this.voiceEngine.playTracks(check.voiceChannel, list, {
          textChannelId: interaction.channelId,
        });
        await interaction.editReply(
          buildMenuPlayerPayload(res.queue, this.appUrl, this._embedOptions(guildId))
        );
        return;
      }

      await interaction.deferReply({ flags: MessageFlags.Ephemeral });
      const found = await searchTracks(query, 10, { apiUrl: this.apiUrl });
      if (!found?.length) {
        await interaction.editReply({ content: `Ничего не найдено по запросу **${query}**.` });
        return;
      }
      const token = this._storeSearch(found, interaction.user.id);
      await interaction.editReply({
        content: `🔎 Результаты по запросу **${query}**:`,
        components: buildSearchSelectComponents(found, token),
      });
      return;
    }

    if (id === 'mm:modal:plcreate') {
      const name = interaction.fields.getTextInputValue('name').trim();
      const description = (interaction.fields.getTextInputValue('description') || '').trim();
      await interaction.deferUpdate();
      const created = await this.bridge.createUserPlaylist(interaction.user.id, {
        name,
        description,
      });
      await interaction.editReply(
        buildMenuPlaylistDetailPayload(created, {
          statusNote: '✨ Плейлист создан и синхронизирован с сайтом!',
        })
      );
      return;
    }

    if (id.startsWith('mm:modal:pladd:')) {
      const plId = id.slice('mm:modal:pladd:'.length);
      const query = interaction.fields.getTextInputValue('query').trim();
      if (!query) {
        await this._replyEphemeral(interaction, 'Введите название трека или ссылку.');
        return;
      }
      const isUrl = /^https?:\/\//i.test(query);
      await interaction.deferUpdate();

      if (isUrl) {
        const resolved = await resolveQueryOrUrl(query, { apiUrl: this.apiUrl });
        const track = resolved?.[0];
        if (!track) {
          const data = await this.bridge.getUserPlaylists(interaction.user.id);
          const pl = data.playlists.find((p) => String(p.id) === plId);
          if (pl) {
            await interaction.editReply(
              buildMenuPlaylistDetailPayload(pl, {
                statusNote: '❌ Не удалось распознать ссылку',
              })
            );
          }
          return;
        }
        const updated = await this.bridge.addTrackToUserPlaylist(interaction.user.id, plId, track);
        await interaction.editReply(
          buildMenuPlaylistDetailPayload(updated, {
            statusNote: `✅ Добавлен трек **${track.title}**`,
          })
        );
        return;
      }

      const found = await searchTracks(query, 10, { apiUrl: this.apiUrl });
      const data = await this.bridge.getUserPlaylists(interaction.user.id);
      const pl = data.playlists.find((p) => String(p.id) === plId);
      if (!found?.length || !pl) {
        if (pl) {
          await interaction.editReply(
            buildMenuPlaylistDetailPayload(pl, {
              statusNote: `Ничего не найдено по запросу **${query}**`,
            })
          );
        }
        return;
      }
      this._pruneCache(this.menuSearchCache);
      const token = crypto.randomBytes(6).toString('hex');
      this.menuSearchCache.set(token, {
        playlistId: plId,
        tracks: found,
        userId: interaction.user.id,
        expiresAt: Date.now() + CACHE_TTL_MS,
      });
      await interaction.editReply(buildMenuAddTrackResultsPayload(pl, found, token));
    }
  }
}
