import {
  ActionRowBuilder,
  ButtonBuilder,
  ButtonStyle,
  EmbedBuilder,
  StringSelectMenuBuilder,
} from 'discord.js';
import { config } from './config.js';
import { getEmojiRef, getInlineEmoji } from './iconSync.js';

export const COLOR_BLURPLE = 0x5865f2;
export const COLOR_CYAN = 0x38bdf8;
export const COLOR_AMBER = 0xf59e0b;
export const COLOR_SUCCESS = 0x34d399;
export const COLOR_ERROR = 0xf87171;
export const COLOR_DARK = 0x18181f;
export const COLOR_EDITORIAL = 0x27272a;

function parseHexColor(hex, fallback = COLOR_DARK) {
  const s = String(hex || '').trim().replace(/^#/, '');
  if (/^[0-9a-f]{6}$/i.test(s)) {
    return parseInt(s, 16);
  }
  return fallback;
}

function formatSourceBadge(source) {
  switch (String(source || '').toLowerCase()) {
    case 'vk':
      return 'VK';
    case 'soundcloud':
      return 'SoundCloud';
    case 'spotify':
      return 'Spotify';
    case 'youtube':
    default:
      return 'YouTube';
  }
}

const QUEUE_PAGE_SIZE = 10;

function truncate(text, maxLen) {
  const str = String(text || '');
  if (str.length <= maxLen) return str;
  return `${str.slice(0, Math.max(0, maxLen - 1))}…`;
}

function isHttpUrl(url) {
  return typeof url === 'string' && /^https?:\/\/\S+$/i.test(url.trim());
}

export function formatDuration(seconds) {
  const num = Number(seconds);
  if (!Number.isFinite(num) || num < 0) {
    return '00:00';
  }
  const total = Math.floor(num);
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  const secs = total % 60;
  const mm = String(minutes).padStart(2, '0');
  const ss = String(secs).padStart(2, '0');
  if (hours > 0) {
    return `${hours}:${mm}:${ss}`;
  }
  return `${mm}:${ss}`;
}

export function formatLoopMode(loopMode) {
  switch (loopMode) {
    case 'track':
      return 'Трек';
    case 'queue':
      return 'Очередь';
    default:
      return 'Выкл';
  }
}

export function buildProgressBar(posSec, durSec, width = 14) {
  const safeWidth = Math.max(4, Math.floor(Number(width) || 14));
  const safePos = Math.max(0, Math.floor(Number(posSec) || 0));
  const safeDur = Math.max(0, Math.floor(Number(durSec) || 0));

  if (safeDur <= 0) {
    return `●${'─'.repeat(safeWidth - 1)} ${formatDuration(safePos)} / --:--`;
  }

  const clampedPos = Math.min(safePos, safeDur);
  const ratio = clampedPos / safeDur;
  const knobIndex = Math.min(safeWidth - 1, Math.round(ratio * (safeWidth - 1)));
  const filled = '━'.repeat(knobIndex);
  const remaining = '─'.repeat(safeWidth - 1 - knobIndex);
  return `${filled}●${remaining} ${formatDuration(clampedPos)} / ${formatDuration(safeDur)}`;
}

export function buildNowPlayingEmbed(guildQueue, appUrl = config.appPublicUrl, options = {}) {
  const current = guildQueue?.current || null;
  const botAvatarUrl = isHttpUrl(options?.botAvatarUrl) ? options.botAvatarUrl : undefined;
  const musicEmoji = getInlineEmoji('mm_music', '🎵');

  if (!current) {
    const embed = new EmbedBuilder()
      .setColor(COLOR_DARK)
      .setAuthor({
        name: 'MUSICMATCH • VOICE',
        iconURL: botAvatarUrl,
        url: isHttpUrl(appUrl) ? appUrl : undefined,
      })
      .setTitle('Эфир свободен')
      .setDescription(
        `${musicEmoji} Откройте \`/menu\` для интерактивного пульта, плейлистов и поиска — или запустите трек через \`/play\`.`
      )
      .setFooter({ text: 'MusicMatch • editorial dark' });
    if (isHttpUrl(appUrl)) {
      embed.setURL(appUrl);
    }
    return embed;
  }

  const posSec =
    typeof guildQueue.getPositionSeconds === 'function'
      ? guildQueue.getPositionSeconds()
      : Number(guildQueue.positionSeconds || 0);
  const progress = buildProgressBar(posSec, current.durationSeconds);
  const statusEmoji = guildQueue.paused
    ? getInlineEmoji('mm_pause', '⏸️')
    : getInlineEmoji('mm_play', '▶️');
  const nextEmoji = getInlineEmoji('mm_next', '⏭️');
  const volEmoji =
    (guildQueue.volume ?? 100) <= 50
      ? getInlineEmoji('mm_voldown', '🔉')
      : getInlineEmoji('mm_volup', '🔊');
  const loopEmoji =
    guildQueue.loopMode === 'track'
      ? getInlineEmoji('mm_loop_one', '🔂')
      : getInlineEmoji('mm_loop', '🔁');
  const queueEmoji = getInlineEmoji('mm_queue', '📋');

  const nextTrack = guildQueue.queue?.[0] || null;
  const sourceBadge = formatSourceBadge(current.source);
  const descLines = [
    `${musicEmoji} **${truncate(current.artist || 'Неизвестный исполнитель', 180)}**  ·  \`${sourceBadge}\``,
    '',
    `${statusEmoji} \`${progress}\``,
  ];
  if (nextTrack) {
    descLines.push(
      '',
      `${nextEmoji} **Далее:** ${truncate(nextTrack.title || 'Без названия', 60)} — ${truncate(
        nextTrack.artist || 'Неизвестный',
        40
      )}`
    );
  }

  const footerParts = [];
  if (current.requestedBy) {
    footerParts.push(`Запросил: ${truncate(current.requestedBy, 45)}`);
  }
  if (options?.voiceChannelName) {
    footerParts.push(`${truncate(options.voiceChannelName, 32)}`);
  }
  footerParts.push('MusicMatch');

  const embed = new EmbedBuilder()
    .setColor(guildQueue.paused ? COLOR_AMBER : COLOR_DARK)
    .setAuthor({
      name: guildQueue.paused ? 'НА ПАУЗЕ • MUSICMATCH' : 'СЕЙЧАС В ЭФИРЕ • MUSICMATCH',
      iconURL: botAvatarUrl,
      url: isHttpUrl(appUrl) ? appUrl : undefined,
    })
    .setTitle(truncate(current.title || 'Без названия', 256))
    .setDescription(descLines.join('\n'))
    .addFields(
      { name: 'Громкость', value: `${volEmoji} **${guildQueue.volume ?? 100}%**`, inline: true },
      { name: 'Повтор', value: `${loopEmoji} **${formatLoopMode(guildQueue.loopMode)}**`, inline: true },
      { name: 'Очередь', value: `${queueEmoji} **${guildQueue.queue?.length ?? 0}**`, inline: true }
    )
    .setFooter({ text: footerParts.join(' • ') });

  if (isHttpUrl(appUrl)) {
    embed.setURL(appUrl);
  }
  if (isHttpUrl(current.thumbnailUrl)) {
    embed.setThumbnail(current.thumbnailUrl);
  }

  return embed;
}

export function buildPlayerControls(guildQueue) {
  const hasCurrent = Boolean(guildQueue?.current);
  const hasHistory = Boolean(guildQueue?.history?.length);
  const paused = Boolean(guildQueue?.paused);
  const loopMode = guildQueue?.loopMode || 'off';
  const queueLen = guildQueue?.queue?.length ?? 0;

  const loopEmoji =
    loopMode === 'track'
      ? getEmojiRef('mm_loop_one', '🔂')
      : getEmojiRef('mm_loop', '🔁');
  const loopLabel = loopMode === 'track' ? 'Трек' : loopMode === 'queue' ? 'Очередь' : 'Повтор';
  const loopStyle =
    loopMode === 'track'
      ? ButtonStyle.Primary
      : loopMode === 'queue'
      ? ButtonStyle.Success
      : ButtonStyle.Secondary;

  const row1 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:prev')
      .setEmoji(getEmojiRef('mm_prev', '⏮️'))
      .setLabel('Назад')
      .setStyle(ButtonStyle.Secondary)
      .setDisabled(!hasHistory),
    new ButtonBuilder()
      .setCustomId('mm:toggle')
      .setEmoji(paused ? getEmojiRef('mm_play', '▶️') : getEmojiRef('mm_pause', '⏸️'))
      .setLabel(paused ? 'Играть' : 'Пауза')
      .setStyle(paused ? ButtonStyle.Success : ButtonStyle.Primary)
      .setDisabled(!hasCurrent),
    new ButtonBuilder()
      .setCustomId('mm:skip')
      .setEmoji(getEmojiRef('mm_next', '⏭️'))
      .setLabel('Дальше')
      .setStyle(ButtonStyle.Primary)
      .setDisabled(!hasCurrent),
    new ButtonBuilder()
      .setCustomId('mm:loop')
      .setEmoji(loopEmoji)
      .setLabel(loopLabel)
      .setStyle(loopStyle),
    new ButtonBuilder()
      .setCustomId('mm:shuffle')
      .setEmoji(getEmojiRef('mm_shuffle', '🔀'))
      .setLabel('Микс')
      .setStyle(ButtonStyle.Secondary)
      .setDisabled(queueLen < 2)
  );

  const row2 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:voldown')
      .setEmoji(getEmojiRef('mm_voldown', '🔉'))
      .setLabel('-15%')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:volup')
      .setEmoji(getEmojiRef('mm_volup', '🔊'))
      .setLabel('+15%')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:queue')
      .setEmoji(getEmojiRef('mm_queue', '📋'))
      .setLabel(queueLen > 0 ? `Очередь (${queueLen})` : 'Очередь')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:stop')
      .setEmoji(getEmojiRef('mm_stop', '⏹️'))
      .setLabel('Стоп')
      .setStyle(ButtonStyle.Danger)
      .setDisabled(!hasCurrent && queueLen === 0),
    new ButtonBuilder()
      .setCustomId('mm:leave')
      .setEmoji(getEmojiRef('mm_leave', '🚪'))
      .setLabel('Выйти')
      .setStyle(ButtonStyle.Danger)
  );

  return [row1, row2];
}

export function buildQueuePaginationRow(page, totalPages) {
  return new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId(`mm:qpage:${Math.max(1, page - 1)}`)
      .setLabel('◀️ Назад')
      .setStyle(ButtonStyle.Secondary)
      .setDisabled(page <= 1),
    new ButtonBuilder()
      .setCustomId(`mm:qpage:${Math.min(totalPages, page + 1)}`)
      .setLabel('Вперёд ▶️')
      .setStyle(ButtonStyle.Secondary)
      .setDisabled(page >= totalPages)
  );
}

export function buildQueueEmbed(guildQueue, requestedPage = 1) {
  const queue = Array.isArray(guildQueue?.queue) ? guildQueue.queue : [];
  const current = guildQueue?.current || null;
  const totalPages = Math.max(1, Math.ceil(queue.length / QUEUE_PAGE_SIZE));
  const page = Math.max(1, Math.min(totalPages, Math.floor(Number(requestedPage) || 1)));
  const start = (page - 1) * QUEUE_PAGE_SIZE;
  const slice = queue.slice(start, start + QUEUE_PAGE_SIZE);

  const lines = [];
  if (current) {
    const dur = current.durationSeconds > 0 ? formatDuration(current.durationSeconds) : '--:--';
    lines.push(
      `**Сейчас играет:**\n🎶 **${truncate(current.title, 70)}** — ${truncate(current.artist, 45)} \`[${dur}]\``
    );
  } else {
    lines.push('**Сейчас ничего не играет.**');
  }

  if (slice.length > 0) {
    lines.push('\n**Далее в очереди:**');
    slice.forEach((track, i) => {
      const idx = start + i + 1;
      const dur = track.durationSeconds > 0 ? formatDuration(track.durationSeconds) : '--:--';
      lines.push(
        `\`${idx}.\` **${truncate(track.title, 60)}** — ${truncate(track.artist, 40)} \`[${dur}]\``
      );
    });
  } else {
    lines.push('\n*Очередь пуста. Добавьте треки командой `/play`!*');
  }

  const totalQueueSec = queue.reduce(
    (sum, t) => sum + (Number(t?.durationSeconds) > 0 ? Number(t.durationSeconds) : 0),
    0
  );

  const embed = new EmbedBuilder()
    .setColor(COLOR_DARK)
    .setTitle(`Очередь · ${queue.length}`)
    .setDescription(lines.join('\n'))
    .setFooter({
      text: `Стр. ${page}/${totalPages} • Повтор: ${formatLoopMode(guildQueue?.loopMode)} • Громкость: ${guildQueue?.volume ?? 100}%${
        totalQueueSec > 0 ? ` • Итого: ${formatDuration(totalQueueSec)}` : ''
      }`,
    });

  const components = totalPages > 1 ? [buildQueuePaginationRow(page, totalPages)] : [];

  return { embed, components, page, totalPages };
}

export function buildSearchSelectComponents(tracks, searchToken) {
  const safeTracks = Array.isArray(tracks) ? tracks.slice(0, 10) : [];
  if (safeTracks.length === 0) {
    return [];
  }

  const options = safeTracks.map((track, idx) => {
    const dur = track.durationSeconds > 0 ? formatDuration(track.durationSeconds) : '--:--';
    return {
      label: truncate(`${idx + 1}. ${track.title || 'Без названия'}`, 100),
      description: truncate(`${track.artist || 'Неизвестный исполнитель'} • ${dur}`, 100),
      value: String(idx),
    };
  });

  const menu = new StringSelectMenuBuilder()
    .setCustomId(`mm:pick:${searchToken}`)
    .setPlaceholder('Выберите трек для воспроизведения...')
    .addOptions(options);

  return [new ActionRowBuilder().addComponents(menu)];
}

export function buildPlaylistSelectComponents(playlists, token) {
  const safePlaylists = Array.isArray(playlists) ? playlists.slice(0, 25) : [];
  if (safePlaylists.length === 0) {
    return [];
  }

  const options = safePlaylists.map((pl, idx) => {
    const trackCount = Array.isArray(pl?.tracks) ? pl.tracks.length : 0;
    return {
      label: truncate(pl?.name || `Плейлист #${idx + 1}`, 100),
      description: truncate(`Треков: ${trackCount}`, 100),
      value: String(idx),
    };
  });

  const menu = new StringSelectMenuBuilder()
    .setCustomId(`mm:playlist:${token}`)
    .setPlaceholder('Выберите плейлист MusicMatch...')
    .addOptions(options);

  return [new ActionRowBuilder().addComponents(menu)];
}

export function buildHelpEmbed(appUrl = config.appPublicUrl) {
  const embed = new EmbedBuilder()
    .setColor(COLOR_DARK)
    .setTitle('MusicMatch — Центр управления и справка')
    .setDescription(
      'Управляйте музыкой, собирайте плейлисты (по названию или ссылке) и запускайте треки из YouTube, VK, SoundCloud и Spotify через единое меню **`/menu`**.'
    )
    .addFields(
      {
        name: 'Интерактивное меню',
        value: '`/menu` — главный экран: пульт плеера, создание и редактирование плейлистов, поиск, тренды, любимые и очередь.',
      },
      {
        name: 'Воспроизведение и поиск',
        value: [
          '`/play <запрос или ссылка>` — включить трек или добавить в очередь',
          '`/search <запрос>` — выбрать трек из результатов поиска',
          '`/trending [источник]` — топ треков MusicMatch',
          '`/nowplaying` — текущий трек и пульт управления',
          '`/queue [страница]` — посмотреть очередь',
        ].join('\n'),
      },
      {
        name: 'Управление и аккаунт',
        value: [
          '`/skip` • `/previous` • `/pause` • `/resume` • `/stop`',
          '`/volume <0-200>` • `/loop <off|track|queue>` • `/shuffle`',
          '`/join` • `/leave` • `/link <код>` • `/unlink` • `/likes` • `/playlist`',
        ].join('\n'),
      }
    )
    .setFooter({ text: 'MusicMatch • Синхронизация с сайтом и Android' });

  if (isHttpUrl(appUrl)) {
    embed.setURL(appUrl);
  }

  return embed;
}

// ============================================================
// СОВРЕМЕННЫЙ ИНТЕРАКТИВНЫЙ ИНТЕРФЕЙС /menu (Editorial Dark)
// ============================================================

export function buildMenuHomePayload(guildQueue, options = {}) {
  const current = guildQueue?.current || null;
  const queueLen = guildQueue?.queue?.length ?? 0;
  const voiceChannelName = options?.voiceChannelName || '';
  const botAvatarUrl = isHttpUrl(options?.botAvatarUrl) ? options.botAvatarUrl : undefined;
  const appUrl = options?.appUrl || config.appPublicUrl;
  const linkedUsername = options?.linkedUsername || '';

  const lines = [];
  if (current) {
    const posSec =
      typeof guildQueue.getPositionSeconds === 'function'
        ? guildQueue.getPositionSeconds()
        : Number(guildQueue.positionSeconds || 0);
    const bar = buildProgressBar(posSec, current.durationSeconds, 12);
    const badge = formatSourceBadge(current.source);
    const stateLabel = guildQueue.paused ? '⏸ Пауза' : '▶ В эфире';
    lines.push(
      `**${stateLabel}**  ·  \`${badge}\``,
      `### ${truncate(current.title || 'Без названия', 72)}`,
      `${truncate(current.artist || 'Неизвестный исполнитель', 60)}`,
      `\`${bar}\``
    );
  } else {
    lines.push(
      '**Эфир свободен**',
      'Нажмите **Поиск**, чтобы включить трек по названию или ссылке, либо откройте **Плейлисты**.'
    );
  }

  const embed = new EmbedBuilder()
    .setColor(current && !guildQueue.paused ? COLOR_EDITORIAL : COLOR_DARK)
    .setAuthor({
      name: 'MUSICMATCH • МЕНЮ УПРАВЛЕНИЯ',
      iconURL: botAvatarUrl,
      url: isHttpUrl(appUrl) ? appUrl : undefined,
    })
    .setDescription(lines.join('\n'))
    .addFields(
      {
        name: 'Войс',
        value: voiceChannelName ? `\`${truncate(voiceChannelName, 24)}\`` : '`Не подключён`',
        inline: true,
      },
      {
        name: 'Очередь',
        value: `\`${queueLen} треков\``,
        inline: true,
      },
      {
        name: 'Аккаунт',
        value: linkedUsername ? `\`@${truncate(linkedUsername, 20)}\`` : '`Не привязан`',
        inline: true,
      }
    )
    .setFooter({ text: 'MusicMatch • Всё управление в одном окне' });

  if (current && isHttpUrl(current.thumbnailUrl)) {
    embed.setThumbnail(current.thumbnailUrl);
  }

  const row1 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:menu:player')
      .setLabel('Пульт')
      .setEmoji('🎛️')
      .setStyle(ButtonStyle.Primary),
    new ButtonBuilder()
      .setCustomId('mm:menu:search')
      .setLabel('Поиск')
      .setEmoji('🔍')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:playlists')
      .setLabel('Плейлисты')
      .setEmoji('📂')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:trends')
      .setLabel('Тренды')
      .setEmoji('🔥')
      .setStyle(ButtonStyle.Secondary)
  );

  const row2 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:menu:likes')
      .setLabel('Любимые')
      .setEmoji('❤️')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:queue')
      .setLabel(queueLen > 0 ? `Очередь (${queueLen})` : 'Очередь')
      .setEmoji('📋')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:account')
      .setLabel('Аккаунт')
      .setEmoji('👤')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:home')
      .setLabel('Обновить')
      .setEmoji('🔄')
      .setStyle(ButtonStyle.Secondary)
  );

  const row3 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setLabel('Открыть окно (Activity)')
      .setEmoji('🖥️')
      .setStyle(ButtonStyle.Link)
      .setURL(`${String(appUrl || 'https://musicmatch.bond').replace(/\/+$/, '')}/activity`)
  );

  return { embeds: [embed], components: [row1, row2, row3] };
}

export function buildMenuPlayerPayload(guildQueue, appUrl = config.appPublicUrl, options = {}) {
  const embed = buildNowPlayingEmbed(guildQueue, appUrl, options);
  const rows = buildPlayerControls(guildQueue);
  const navRow = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:menu:home')
      .setLabel('Меню')
      .setEmoji('⬅️')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:search')
      .setLabel('Найти трек')
      .setEmoji('🔍')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:playlists')
      .setLabel('Плейлисты')
      .setEmoji('📂')
      .setStyle(ButtonStyle.Secondary)
  );
  return { embeds: [embed], components: [...rows, navRow] };
}

export function buildMenuTrendsPayload() {
  const embed = new EmbedBuilder()
    .setColor(COLOR_DARK)
    .setAuthor({ name: 'MUSICMATCH • ТРЕНДЫ' })
    .setTitle('Выберите источник')
    .setDescription('Запустим актуальный чарт и добавим треки в очередь голосового канала.');

  const row1 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:menu:trend:youtube')
      .setLabel('YouTube')
      .setEmoji('▶️')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:trend:vk')
      .setLabel('VK Музыка')
      .setEmoji('🎵')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:trend:soundcloud')
      .setLabel('SoundCloud')
      .setEmoji('🎧')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId('mm:menu:trend:spotify')
      .setLabel('Spotify')
      .setEmoji('✨')
      .setStyle(ButtonStyle.Secondary)
  );

  const row2 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:menu:home')
      .setLabel('Назад в меню')
      .setEmoji('⬅️')
      .setStyle(ButtonStyle.Secondary)
  );

  return { embeds: [embed], components: [row1, row2] };
}

export function buildMenuQueuePayload(guildQueue, page = 1) {
  const { embed, totalPages, page: safePage } = buildQueueEmbed(guildQueue, page);
  const queueLen = guildQueue?.queue?.length ?? 0;
  const rows = [];
  if (totalPages > 1) {
    rows.push(
      new ActionRowBuilder().addComponents(
        new ButtonBuilder()
          .setCustomId(`mm:menu:qpage:${Math.max(1, safePage - 1)}`)
          .setLabel('◀ Назад')
          .setStyle(ButtonStyle.Secondary)
          .setDisabled(safePage <= 1),
        new ButtonBuilder()
          .setCustomId(`mm:menu:qpage:${Math.min(totalPages, safePage + 1)}`)
          .setLabel('Вперёд ▶')
          .setStyle(ButtonStyle.Secondary)
          .setDisabled(safePage >= totalPages)
      )
    );
  }
  rows.push(
    new ActionRowBuilder().addComponents(
      new ButtonBuilder()
        .setCustomId('mm:menu:home')
        .setLabel('Меню')
        .setEmoji('⬅️')
        .setStyle(ButtonStyle.Secondary),
      new ButtonBuilder()
        .setCustomId('mm:menu:qshuffle')
        .setLabel('Перемешать')
        .setEmoji('🔀')
        .setStyle(ButtonStyle.Secondary)
        .setDisabled(queueLen < 2),
      new ButtonBuilder()
        .setCustomId('mm:menu:qclear')
        .setLabel('Очистить')
        .setEmoji('🗑️')
        .setStyle(ButtonStyle.Danger)
        .setDisabled(queueLen === 0)
    )
  );
  return { embeds: [embed], components: rows };
}

export function buildMenuPlaylistsPayload(playlists, options = {}) {
  const list = Array.isArray(playlists) ? playlists.slice(0, 25) : [];
  const linked = options?.linked !== false;
  const username = options?.username || '';

  const embed = new EmbedBuilder()
    .setColor(COLOR_DARK)
    .setAuthor({ name: `MUSICMATCH • ПЛЕЙЛИСТЫ${username ? ` (@${truncate(username, 20)})` : ''}` });

  const components = [];

  if (!linked) {
    embed
      .setTitle('Аккаунт MusicMatch не привязан')
      .setDescription(
        'Чтобы создавать, редактировать и запускать свои плейлисты с синхронизацией на сайте, привяжите аккаунт командой `/link <код>` (код можно получить в профиле на `musicmatch.bond`).'
      );
    components.push(
      new ActionRowBuilder().addComponents(
        new ButtonBuilder()
          .setCustomId('mm:menu:home')
          .setLabel('Назад в меню')
          .setEmoji('⬅️')
          .setStyle(ButtonStyle.Secondary),
        new ButtonBuilder()
          .setCustomId('mm:menu:account')
          .setLabel('Как привязать')
          .setEmoji('🔗')
          .setStyle(ButtonStyle.Primary)
      )
    );
    return { embeds: [embed], components };
  }

  if (list.length === 0) {
    embed
      .setTitle('Плейлистов пока нет')
      .setDescription('Нажмите **«Создать плейлист»**, а потом добавляйте треки по названию или ссылке YouTube / SoundCloud / Spotify / VK.');
  } else {
    embed
      .setTitle(`Ваши плейлисты (${list.length})`)
      .setDescription(
        list
          .slice(0, 10)
          .map((pl, idx) => {
            const count = Array.isArray(pl?.tracks) ? pl.tracks.length : 0;
            return `\`${idx + 1}.\` **${truncate(pl?.name || 'Плейлист', 48)}** — \`${count} треков\``;
          })
          .join('\n')
      )
      .setFooter({ text: 'Выберите плейлист ниже, чтобы открыть, дополнить или включить' });

    const menu = new StringSelectMenuBuilder()
      .setCustomId('mm:menu:plopen')
      .setPlaceholder('Открыть плейлист…')
      .addOptions(
        list.map((pl, idx) => ({
          label: truncate(pl?.name || `Плейлист #${idx + 1}`, 100),
          description: truncate(
            pl?.description
              ? `${pl.tracks?.length ?? 0} треков • ${pl.description}`
              : `Треков: ${pl?.tracks?.length ?? 0}`,
            100
          ),
          value: String(pl?.id || idx),
        }))
      );
    components.push(new ActionRowBuilder().addComponents(menu));
  }

  components.push(
    new ActionRowBuilder().addComponents(
      new ButtonBuilder()
        .setCustomId('mm:menu:home')
        .setLabel('Меню')
        .setEmoji('⬅️')
        .setStyle(ButtonStyle.Secondary),
      new ButtonBuilder()
        .setCustomId('mm:menu:plcreate')
        .setLabel('Создать плейлист')
        .setEmoji('➕')
        .setStyle(ButtonStyle.Primary),
      new ButtonBuilder()
        .setCustomId('mm:menu:playlists')
        .setLabel('Обновить')
        .setEmoji('🔄')
        .setStyle(ButtonStyle.Secondary)
    )
  );

  return { embeds: [embed], components };
}

export function buildMenuPlaylistDetailPayload(playlist, options = {}) {
  const tracks = Array.isArray(playlist?.tracks) ? playlist.tracks : [];
  const plId = String(playlist?.id || '');
  const descParts = [];
  if (playlist?.description) {
    descParts.push(`*${truncate(playlist.description, 160)}*`, '');
  }
  if (tracks.length === 0) {
    descParts.push('Плейлист пока пуст. Нажмите **«Добавить трек»** и вставьте название или ссылку на YouTube.');
  } else {
    descParts.push(
      ...tracks.slice(0, 12).map((t, i) => {
        const dur = t.durationSeconds > 0 ? formatDuration(t.durationSeconds) : '--:--';
        return `\`${i + 1}.\` **${truncate(t.title || 'Без названия', 48)}** — ${truncate(t.artist || 'Неизвестный', 30)} \`[${dur}]\``;
      })
    );
    if (tracks.length > 12) {
      descParts.push(`*…и ещё ${tracks.length - 12}*`);
    }
  }
  if (options?.statusNote) {
    descParts.push('', `> ${options.statusNote}`);
  }

  const embed = new EmbedBuilder()
    .setColor(parseHexColor(playlist?.coverColor, COLOR_DARK))
    .setAuthor({ name: 'MUSICMATCH • ПЛЕЙЛИСТ' })
    .setTitle(truncate(playlist?.name || 'Плейлист', 200))
    .setDescription(descParts.join('\n'))
    .setFooter({ text: `Треков: ${tracks.length} • Синхронизировано с MusicMatch` });

  const row1 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId(`mm:menu:plplay:${plId}`)
      .setLabel('Играть всё')
      .setEmoji('▶️')
      .setStyle(ButtonStyle.Primary)
      .setDisabled(tracks.length === 0),
    new ButtonBuilder()
      .setCustomId(`mm:menu:plshuffle:${plId}`)
      .setLabel('Микс')
      .setEmoji('🔀')
      .setStyle(ButtonStyle.Secondary)
      .setDisabled(tracks.length < 2),
    new ButtonBuilder()
      .setCustomId(`mm:menu:pladd:${plId}`)
      .setLabel('Добавить трек')
      .setEmoji('➕')
      .setStyle(ButtonStyle.Success)
  );

  const row2 = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('mm:menu:playlists')
      .setLabel('К списку')
      .setEmoji('⬅️')
      .setStyle(ButtonStyle.Secondary),
    new ButtonBuilder()
      .setCustomId(`mm:menu:plremopen:${plId}`)
      .setLabel('Убрать трек')
      .setEmoji('➖')
      .setStyle(ButtonStyle.Secondary)
      .setDisabled(tracks.length === 0),
    new ButtonBuilder()
      .setCustomId(`mm:menu:pldel:${plId}`)
      .setLabel('Удалить')
      .setEmoji('🗑️')
      .setStyle(ButtonStyle.Danger)
  );

  return { embeds: [embed], components: [row1, row2] };
}

export function buildMenuAddTrackResultsPayload(playlist, tracks, token) {
  const safeTracks = Array.isArray(tracks) ? tracks.slice(0, 10) : [];
  const embed = new EmbedBuilder()
    .setColor(parseHexColor(playlist?.coverColor, COLOR_DARK))
    .setAuthor({ name: `ДОБАВЛЕНИЕ В «${truncate(playlist?.name || 'ПЛЕЙЛИСТ', 32).toUpperCase()}»` })
    .setTitle('Выберите трек из списка')
    .setDescription(
      safeTracks
        .map((t, i) => {
          const dur = t.durationSeconds > 0 ? formatDuration(t.durationSeconds) : '--:--';
          return `\`${i + 1}.\` **${truncate(t.title || 'Без названия', 55)}** — ${truncate(t.artist || 'Неизвестный', 32)} \`[${dur}]\``;
        })
        .join('\n')
    );

  const menu = new StringSelectMenuBuilder()
    .setCustomId(`mm:menu:pladdpick:${token}`)
    .setPlaceholder('Добавить выбранный трек…')
    .addOptions(
      safeTracks.map((t, i) => {
        const dur = t.durationSeconds > 0 ? formatDuration(t.durationSeconds) : '--:--';
        return {
          label: truncate(`${i + 1}. ${t.title || 'Без названия'}`, 100),
          description: truncate(`${t.artist || 'Неизвестный'} • ${dur}`, 100),
          value: String(i),
        };
      })
    );

  const backRow = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId(`mm:menu:plview:${playlist?.id || ''}`)
      .setLabel('Отмена')
      .setEmoji('⬅️')
      .setStyle(ButtonStyle.Secondary)
  );

  return {
    embeds: [embed],
    components: [new ActionRowBuilder().addComponents(menu), backRow],
  };
}

export function buildMenuRemoveTrackPayload(playlist) {
  const tracks = Array.isArray(playlist?.tracks) ? playlist.tracks.slice(0, 25) : [];
  const embed = new EmbedBuilder()
    .setColor(COLOR_DARK)
    .setAuthor({ name: `УДАЛЕНИЕ ИЗ «${truncate(playlist?.name || 'ПЛЕЙЛИСТ', 32).toUpperCase()}»` })
    .setTitle('Какой трек убрать?')
    .setDescription('Выберите трек из выпадающего списка ниже.');

  const menu = new StringSelectMenuBuilder()
    .setCustomId(`mm:menu:plrempick:${playlist?.id || ''}`)
    .setPlaceholder('Выберите трек для удаления…')
    .addOptions(
      tracks.map((t, i) => ({
        label: truncate(`${i + 1}. ${t.title || 'Без названия'}`, 100),
        description: truncate(t.artist || 'Неизвестный', 100),
        value: String(t.id || t.videoId || ''),
      }))
    );

  const backRow = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId(`mm:menu:plview:${playlist?.id || ''}`)
      .setLabel('Назад')
      .setEmoji('⬅️')
      .setStyle(ButtonStyle.Secondary)
  );

  return {
    embeds: [embed],
    components: [new ActionRowBuilder().addComponents(menu), backRow],
  };
}

export function buildMenuAccountPayload(info = {}, appUrl = config.appPublicUrl) {
  const linked = Boolean(info?.linked);
  const username = info?.username || '';
  const embed = new EmbedBuilder()
    .setColor(linked ? COLOR_SUCCESS : COLOR_DARK)
    .setAuthor({ name: 'MUSICMATCH • АККАУНТ' })
    .setTitle(linked ? `Привязан аккаунт @${username}` : 'Аккаунт не привязан')
    .setDescription(
      linked
        ? 'Ваши плейлисты и любимые треки синхронизируются с сайтом и Android-приложением MusicMatch.'
        : [
            '1. Откройте профиль на сайте MusicMatch.',
            '2. В блоке **Discord** нажмите **«Привязать»** и скопируйте код.',
            '3. Введите команду `/link <код>` в Discord.',
          ].join('\n')
    );

  if (isHttpUrl(appUrl)) {
    embed.setURL(appUrl);
  }

  return {
    embeds: [embed],
    components: [
      new ActionRowBuilder().addComponents(
        new ButtonBuilder()
          .setCustomId('mm:menu:home')
          .setLabel('Назад в меню')
          .setEmoji('⬅️')
          .setStyle(ButtonStyle.Secondary)
      ),
    ],
  };
}
