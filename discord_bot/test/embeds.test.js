import test from 'node:test';
import assert from 'node:assert/strict';
import { ButtonStyle } from 'discord.js';
import {
  COLOR_AMBER,
  buildHelpEmbed,
  buildNowPlayingEmbed,
  buildPlayerControls,
  buildPlaylistSelectComponents,
  buildProgressBar,
  buildQueueEmbed,
  buildSearchSelectComponents,
  formatDuration,
} from '../src/embeds.js';
import { setCustomEmojis } from '../src/iconSync.js';
import { getSlashCommandsJson } from '../src/commands.js';
import { GuildQueue } from '../src/queueManager.js';

test('formatDuration and buildProgressBar format cleanly', () => {
  assert.equal(formatDuration(0), '00:00');
  assert.equal(formatDuration(84), '01:24');
  assert.equal(formatDuration(225), '03:45');
  assert.equal(formatDuration(3661), '1:01:01');
  assert.equal(formatDuration(-5), '00:00');

  const bar = buildProgressBar(84, 225, 14);
  assert.ok(bar.endsWith(' 01:24 / 03:45'));
  const barGraphic = bar.split(' ')[0];
  assert.equal([...barGraphic].length, 14);
  assert.ok(barGraphic.includes('●'));

  const unknownDurBar = buildProgressBar(15, 0, 14);
  assert.equal(unknownDurBar, '●───────────── 00:15 / --:--');
});

test('buildNowPlayingEmbed and buildPlayerControls include exact button rows', () => {
  const q = new GuildQueue('g1');
  q.enqueue({
    videoId: '4NRXx6U8ABQ',
    title: 'Blinding Lights',
    artist: 'The Weeknd',
    thumbnailUrl: 'https://i.ytimg.com/vi/4NRXx6U8ABQ/hqdefault.jpg',
    durationSeconds: 201,
    source: 'youtube',
    requestedBy: 'Tester',
  });
  q.enqueue({
    videoId: 'kJQP7kiw5Fk',
    title: 'Despacito',
    artist: 'Luis Fonsi',
    durationSeconds: 229,
  });

  const embed = buildNowPlayingEmbed(q, 'https://musicmatch.example.com').toJSON();
  assert.equal(embed.title, 'Blinding Lights');
  assert.ok(embed.description.includes('The Weeknd'));
  assert.equal(embed.thumbnail.url, 'https://i.ytimg.com/vi/4NRXx6U8ABQ/hqdefault.jpg');

  const rows = buildPlayerControls(q).map((r) => r.toJSON());
  assert.equal(rows.length, 2);
  assert.deepEqual(
    rows[0].components.map((c) => c.custom_id),
    ['mm:prev', 'mm:toggle', 'mm:skip', 'mm:loop', 'mm:shuffle']
  );
  assert.deepEqual(
    rows[1].components.map((c) => c.custom_id),
    ['mm:voldown', 'mm:volup', 'mm:queue', 'mm:stop', 'mm:leave']
  );
});

test('buildQueueEmbed paginates queues cleanly', () => {
  const q = new GuildQueue('g2');
  const tracks = Array.from({ length: 24 }, (_, idx) => ({
    videoId: `vid_${idx}`,
    title: `Track #${idx + 1}`,
    artist: 'Artist',
    durationSeconds: 180,
  }));
  q.enqueueMany(tracks); // 1 current + 23 in queue => 3 pages

  const p1 = buildQueueEmbed(q, 1);
  assert.equal(p1.page, 1);
  assert.equal(p1.totalPages, 3);
  assert.equal(p1.components.length, 1);
  const p1Buttons = p1.components[0].toJSON().components;
  assert.equal(p1Buttons[0].disabled, true);
  assert.equal(p1Buttons[1].custom_id, 'mm:qpage:2');
  assert.equal(p1Buttons[1].disabled, false);

  const p3 = buildQueueEmbed(q, 99);
  assert.equal(p3.page, 3);
  assert.equal(p3.totalPages, 3);
  const p3Buttons = p3.components[0].toJSON().components;
  assert.equal(p3Buttons[0].custom_id, 'mm:qpage:2');
  assert.equal(p3Buttons[1].disabled, true);
});

test('search select, playlist select, help embed, and all 22 slash commands', () => {
  const searchRows = buildSearchSelectComponents(
    [{ videoId: 'a', title: 'Song A', artist: 'Artist A', durationSeconds: 120 }],
    'tok123'
  );
  assert.equal(searchRows.length, 1);
  assert.equal(searchRows[0].toJSON().components[0].custom_id, 'mm:pick:tok123');

  const plRows = buildPlaylistSelectComponents(
    [{ id: 'p1', name: 'Favorites', tracks: [{ videoId: 'a' }] }],
    'pltok'
  );
  assert.equal(plRows.length, 1);
  assert.equal(plRows[0].toJSON().components[0].custom_id, 'mm:playlist:pltok');

  const help = buildHelpEmbed('https://musicmatch.example.com').toJSON();
  assert.ok(help.title.includes('MusicMatch'));
  assert.equal(help.url, 'https://musicmatch.example.com');

  const commands = getSlashCommandsJson().map((c) => c.name);
  assert.equal(commands.length, 26);
  assert.ok(commands.includes('menu'));
  const expected = [
    'play',
    'search',
    'trending',
    'skip',
    'previous',
    'pause',
    'resume',
    'stop',
    'join',
    'leave',
    'queue',
    'nowplaying',
    'volume',
    'loop',
    'shuffle',
    'remove',
    'clear',
    'link',
    'connect',
    'bind',
    'site',
    'unlink',
    'likes',
    'playlist',
    'help',
  ];
  assert.deepEqual([...commands].sort(), [...expected].sort());
});

test('buildNowPlayingEmbed and buildPlayerControls adapt pause state and custom application emojis', () => {
  const q = new GuildQueue('g-ui');
  q.enqueue({
    videoId: 'abc',
    title: 'Midnight City',
    artist: 'M83',
    durationSeconds: 243,
    requestedBy: 'DJ',
  });
  q.enqueue({
    videoId: 'def',
    title: 'Wait',
    artist: 'M83',
    durationSeconds: 343,
  });

  setCustomEmojis([
    { id: '9001', name: 'mm_play' },
    { id: '9002', name: 'mm_pause' },
    { id: '9003', name: 'mm_next' },
    { id: '9004', name: 'mm_music' },
  ]);

  try {
    const playingEmbed = buildNowPlayingEmbed(q, 'https://musicmatch.example.com', {
      voiceChannelName: 'Лаунж',
      botAvatarUrl: 'https://cdn.discordapp.com/avatars/1/a.png',
    }).toJSON();
    assert.ok(playingEmbed.description.includes('<:mm_music:9004>'));
    assert.ok(playingEmbed.description.includes('<:mm_pause:9002>') === false);
    assert.ok(playingEmbed.description.includes('<:mm_play:9001>'));
    assert.ok(playingEmbed.description.includes('Далее:'));
    assert.ok(playingEmbed.footer.text.includes('🔊 Лаунж'));

    const playingRow1 = buildPlayerControls(q)[0].toJSON().components;
    const playingToggle = playingRow1.find((c) => c.custom_id === 'mm:toggle');
    const skipBtn = playingRow1.find((c) => c.custom_id === 'mm:skip');
    assert.equal(playingToggle.label, 'Пауза');
    assert.equal(playingToggle.style, ButtonStyle.Primary);
    assert.deepEqual(playingToggle.emoji, { id: '9002', name: 'mm_pause' });
    assert.equal(skipBtn.label, 'Дальше');
    assert.deepEqual(skipBtn.emoji, { id: '9003', name: 'mm_next' });

    q.markPaused(true);
    const pausedEmbed = buildNowPlayingEmbed(q, 'https://musicmatch.example.com').toJSON();
    assert.equal(pausedEmbed.color, COLOR_AMBER);
    const pausedToggle = buildPlayerControls(q)[0]
      .toJSON()
      .components.find((c) => c.custom_id === 'mm:toggle');
    assert.equal(pausedToggle.label, 'Играть');
    assert.equal(pausedToggle.style, ButtonStyle.Success);
    assert.deepEqual(pausedToggle.emoji, { id: '9001', name: 'mm_play' });
  } finally {
    setCustomEmojis([]);
  }
});
