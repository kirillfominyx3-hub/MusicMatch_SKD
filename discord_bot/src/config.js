const DEFAULT_API_URL = 'https://musicmatch.bond/api';
const DEFAULT_APP_URL = 'https://musicmatch.bond';
const DEFAULT_PORT = 8090;
const BOT_INVITE_PERMISSIONS = '36785152';

function stripTrailingSlashes(url) {
  return String(url || '').trim().replace(/\/+$/, '');
}

function parsePort(value, fallback = DEFAULT_PORT) {
  const parsed = Number.parseInt(String(value ?? ''), 10);
  if (!Number.isInteger(parsed) || parsed <= 0 || parsed > 65535) {
    return fallback;
  }
  return parsed;
}

export function loadConfig(env = process.env) {
  return {
    discordBotToken: String(env.DISCORD_BOT_TOKEN || '').trim(),
    internalSecret: String(env.DISCORD_INTERNAL_SECRET || '').trim(),
    musicmatchApiUrl: stripTrailingSlashes(env.MUSICMATCH_API_URL || DEFAULT_API_URL),
    appPublicUrl: stripTrailingSlashes(env.APP_PUBLIC_URL || DEFAULT_APP_URL),
    port: parsePort(env.PORT, DEFAULT_PORT),
  };
}

export function buildInviteUrl(botId) {
  const id = String(botId || '').trim();
  if (!id) {
    return '';
  }
  return `https://discord.com/oauth2/authorize?client_id=${encodeURIComponent(id)}&permissions=${BOT_INVITE_PERMISSIONS}&scope=bot%20applications.commands`;
}

export const config = loadConfig();
