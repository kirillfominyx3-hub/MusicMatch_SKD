import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  ActivityType,
  Client,
  Events,
  GatewayIntentBits,
  REST,
  Routes,
} from 'discord.js';
import { generateDependencyReport } from '@discordjs/voice';
import { MusicMatchBridge } from './bridge.js';
import { InteractionRouter, getSlashCommandsJson } from './commands.js';
import { buildInviteUrl, config } from './config.js';
import { syncBotBrandingAndEmojis } from './iconSync.js';
import { VoiceEngine } from './voiceEngine.js';

export function createHealthServer(getHealthPayload) {
  return http.createServer((req, res) => {
    const urlPath = (req.url || '/').split('?')[0];
    if (req.method === 'GET' && urlPath === '/health') {
      const payload = getHealthPayload();
      const body = JSON.stringify(payload);
      res.writeHead(200, {
        'Content-Type': 'application/json; charset=utf-8',
        'Content-Length': Buffer.byteLength(body),
      });
      res.end(body);
      return;
    }
    const notFound = JSON.stringify({ error: 'not found' });
    res.writeHead(404, {
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Length': Buffer.byteLength(notFound),
    });
    res.end(notFound);
  });
}

async function registerGlobalSlashCommands(token, clientId) {
  const commandsJson = getSlashCommandsJson();
  const rest = new REST({ version: '10' }).setToken(token);
  await rest.put(Routes.applicationCommands(clientId), {
    body: commandsJson,
  });
  console.log(`[Discord] Зарегистрировано глобальных slash-команд: ${commandsJson.length}`);
}

async function main() {
  let discordReady = false;
  let client = null;

  const bridge = new MusicMatchBridge({
    apiUrl: config.musicmatchApiUrl,
    internalSecret: config.internalSecret,
  });

  const voiceEngine = new VoiceEngine({
    apiUrl: config.musicmatchApiUrl,
    appUrl: config.appPublicUrl,
    onStateChange: () => bridge.triggerImmediateHeartbeat(),
  });

  bridge.setVoiceEngine(voiceEngine);

  const router = new InteractionRouter({
    voiceEngine,
    bridge,
    apiUrl: config.musicmatchApiUrl,
    appUrl: config.appPublicUrl,
  });

  const server = createHealthServer(() => ({
    status: 'ok',
    discord_ready: discordReady,
    bot_id: client?.user?.id || '',
    bot_username: client?.user?.tag || client?.user?.username || '',
    guilds: client?.guilds?.cache?.size ?? 0,
    active_players: voiceEngine.getActivePlayerCount(),
  }));

  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(config.port, '0.0.0.0', () => {
      server.off('error', reject);
      console.log(`[Health] HTTP сервер запущен на http://0.0.0.0:${config.port}/health`);
      resolve();
    });
  });

  let isShuttingDown = false;
  const shutdown = async (signalName) => {
    if (isShuttingDown) return;
    isShuttingDown = true;
    console.log(`[Shutdown] Получен сигнал ${signalName}, завершаем работу...`);

    try {
      bridge.stop();
    } catch (err) {
      console.error('[Shutdown] Ошибка остановки bridge:', err);
    }

    try {
      voiceEngine.destroyAll();
    } catch (err) {
      console.error('[Shutdown] Ошибка остановки voiceEngine:', err);
    }

    if (client) {
      try {
        discordReady = false;
        client.destroy();
      } catch (err) {
        console.error('[Shutdown] Ошибка отключения Discord client:', err);
      }
    }

    await new Promise((resolve) => {
      server.close(() => resolve());
      setTimeout(resolve, 3_000).unref();
    });

    console.log('[Shutdown] Завершение выполнено чисто.');
    process.exit(0);
  };

  process.on('SIGINT', () => shutdown('SIGINT'));
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('unhandledRejection', (reason) => {
    console.error('[Process] Unhandled Rejection:', reason);
  });
  process.on('uncaughtException', (err) => {
    console.error('[Process] Uncaught Exception:', err);
  });

  if (!config.discordBotToken) {
    console.warn(
      '[Discord] DISCORD_BOT_TOKEN не задан. Бот не подключается к Discord Gateway; /health продолжает работать.'
    );
    return;
  }

  console.log('[Voice] Проверка зависимостей @discordjs/voice (включая DAVE E2EE):');
  console.log(generateDependencyReport());

  client = new Client({
    intents: [GatewayIntentBits.Guilds, GatewayIntentBits.GuildVoiceStates],
  });

  voiceEngine.setClient(client);
  bridge.setClient(client);

  client.once(Events.ClientReady, async (readyClient) => {
    discordReady = true;
    const inviteUrl = buildInviteUrl(readyClient.user.id);
    console.log(`[Discord] Авторизован как ${readyClient.user.tag} (ID: ${readyClient.user.id})`);
    console.log(`[Discord] Ссылка для приглашения: ${inviteUrl}`);

    try {
      await syncBotBrandingAndEmojis(readyClient);
    } catch (err) {
      console.warn('[IconSync] Startup branding/emoji sync error:', err.message);
    }

    try {
      readyClient.user.setPresence({
        activities: [{ name: 'MusicMatch • /play', type: ActivityType.Listening }],
        status: 'online',
      });
    } catch (err) {
      console.warn('[Discord] Не удалось установить статус:', err.message);
    }

    try {
      await registerGlobalSlashCommands(config.discordBotToken, readyClient.user.id);
    } catch (err) {
      console.error('[Discord] Ошибка регистрации slash-команд:', err);
    }

    bridge.start();
  });

  client.on(Events.VoiceStateUpdate, (oldState, newState) => {
    voiceEngine.handleVoiceStateUpdate(oldState, newState);
  });

  client.on(Events.InteractionCreate, (interaction) => {
    router.handleInteraction(interaction);
  });

  client.on(Events.GuildCreate, () => {
    bridge.triggerImmediateHeartbeat();
  });

  client.on(Events.GuildDelete, (guild) => {
    voiceEngine.destroyGuild(guild.id);
    bridge.triggerImmediateHeartbeat();
  });

  client.on(Events.Error, (err) => {
    console.error('[Discord] Client error:', err);
  });

  try {
    await client.login(config.discordBotToken);
  } catch (err) {
    console.error('[Discord] Не удалось войти по DISCORD_BOT_TOKEN:', err.message);
  }
}

function canonicalPath(p) {
  const resolved = path.resolve(p);
  try {
    return fs.realpathSync(resolved);
  } catch {
    return resolved;
  }
}

const currentFile = canonicalPath(fileURLToPath(import.meta.url));
const entryFile = process.argv[1] ? canonicalPath(process.argv[1]) : '';
const isDirectRun =
  Boolean(entryFile) &&
  (process.platform === 'win32'
    ? currentFile.toLowerCase() === entryFile.toLowerCase()
    : currentFile === entryFile);

if (isDirectRun) {
  main().catch((err) => {
    console.error('[Fatal]', err);
    process.exit(1);
  });
}
