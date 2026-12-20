import { spawn } from 'node:child_process';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const REPO_URL = process.env.MM_REPO_URL || 'https://github.com/gribocek/MusicMatch.git';
export const BRANCH = process.env.MM_BRANCH || 'main';
export const POLL_SECONDS = Math.max(15, Number(process.env.POLL_SECONDS || 45));

export const RAILWAY_PROJECT_ID =
  process.env.RAILWAY_PROJECT_ID || 'e4b4e856-7a3b-4926-8b28-53457e50da2d';
export const RAILWAY_ENVIRONMENT_ID =
  process.env.RAILWAY_ENVIRONMENT_ID || '1b685305-466f-44c8-85fa-4a853ef2b938';

export const SERVICES = {
  backend_go: {
    name: 'musicmatch-api',
    serviceId: process.env.RAILWAY_API_SERVICE_ID || '249db2a2-da15-4f75-b0f2-7e4af65c5b8e',
    subdir: 'backend_go',
  },
  discord_bot: {
    name: 'discord-bot',
    serviceId: process.env.RAILWAY_BOT_SERVICE_ID || '7ac031fb-bd6d-42ef-99cc-d5237e745384',
    subdir: 'discord_bot',
  },
};

export function parseLsRemoteSha(output) {
  const line = String(output || '')
    .split(/\r?\n/)
    .map((l) => l.trim())
    .find(Boolean);
  if (!line) return '';
  const sha = line.split(/\s+/)[0] || '';
  return /^[0-9a-f]{40}$/i.test(sha) ? sha.toLowerCase() : '';
}

export function classifyChangedServices(changedFiles) {
  let deployApi = false;
  let deployBot = false;

  for (const rawFile of changedFiles || []) {
    const file = String(rawFile || '').replace(/\\/g, '/').replace(/^\.\//, '');
    if (file.startsWith('backend_go/')) {
      deployApi = true;
    } else if (file.startsWith('discord_bot/')) {
      deployBot = true;
    }
  }

  const targets = [];
  if (deployApi) targets.push(SERVICES.backend_go);
  if (deployBot) targets.push(SERVICES.discord_bot);
  return targets;
}

function nowLabel() {
  return new Date().toLocaleTimeString('ru-RU', { hour12: false });
}

function log(msg) {
  console.log(`[${nowLabel()}] ${msg}`);
}

function runCmd(cmd, args, { cwd = process.cwd(), env = process.env } = {}) {
  return new Promise((resolve, reject) => {
    const useShell = process.platform === 'win32' && (cmd === 'railway' || cmd === 'npx');
    const actualCmd = useShell ? `${cmd}.cmd` : cmd;
    const child = spawn(actualCmd, args, {
      cwd,
      env,
      shell: useShell,
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
    });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (chunk) => {
      stdout += chunk.toString('utf8');
    });
    child.stderr.on('data', (chunk) => {
      stderr += chunk.toString('utf8');
    });
    child.on('error', reject);
    child.on('close', (code) => {
      if (code === 0) {
        resolve({ stdout, stderr });
      } else {
        const err = new Error(`${cmd} ${args.join(' ')} exited with ${code}: ${(stderr || stdout).trim()}`);
        err.code = code;
        reject(err);
      }
    });
  });
}

function getMirrorDir() {
  const base =
    process.env.LOCALAPPDATA ||
    process.env.XDG_STATE_HOME ||
    path.join(os.homedir(), '.local', 'share');
  return path.join(base, 'MusicMatch', 'deploy-mirror');
}

async function ensureMirrorRepo(mirrorDir) {
  const gitDir = path.join(mirrorDir, '.git');
  try {
    await fs.access(gitDir);
    return;
  } catch {
    await fs.mkdir(path.dirname(mirrorDir), { recursive: true });
    await fs.rm(mirrorDir, { recursive: true, force: true });
    log(`Клонирую чистое зеркало ${REPO_URL} (ветка ${BRANCH}) в ${mirrorDir}...`);
    await runCmd('git', ['clone', '--branch', BRANCH, '--single-branch', REPO_URL, mirrorDir]);
  }
}

async function readSavedSha(shaFile) {
  try {
    const val = (await fs.readFile(shaFile, 'utf8')).trim().toLowerCase();
    return /^[0-9a-f]{40}$/.test(val) ? val : '';
  } catch {
    return '';
  }
}

async function writeSavedSha(shaFile, sha) {
  await fs.mkdir(path.dirname(shaFile), { recursive: true });
  await fs.writeFile(shaFile, `${sha}\n`, 'utf8');
}

async function deployTarget(mirrorDir, target, dryRun) {
  if (dryRun) {
    log(`[DRY-RUN] Задеплоил бы ${target.name} (${target.subdir}/) из ${mirrorDir}`);
    return;
  }
  log(`Запускаю деплой ${target.name} (${target.subdir}/) в Railway...`);
  const { stdout, stderr } = await runCmd(
    'railway',
    [
      'up',
      '--detach',
      '--project',
      RAILWAY_PROJECT_ID,
      '--environment',
      RAILWAY_ENVIRONMENT_ID,
      '--service',
      target.serviceId,
    ],
    { cwd: mirrorDir }
  );
  const output = (stdout || stderr || '').trim();
  log(`Деплой ${target.name} отправлен:\n${output}`);
}

async function checkAndDeploy({ mirrorDir, shaFile, dryRun, deployOnStart }) {
  const { stdout: lsOut } = await runCmd('git', ['ls-remote', REPO_URL, `refs/heads/${BRANCH}`]);
  const remoteSha = parseLsRemoteSha(lsOut);
  if (!remoteSha) {
    throw new Error(`Не удалось получить SHA ветки ${BRANCH} из ${REPO_URL}`);
  }

  const lastSha = await readSavedSha(shaFile);

  if (!lastSha) {
    await ensureMirrorRepo(mirrorDir);
    await runCmd('git', ['fetch', 'origin', BRANCH], { cwd: mirrorDir });
    await runCmd('git', ['reset', '--hard', `origin/${BRANCH}`], { cwd: mirrorDir });

    if (deployOnStart) {
      log(`Первый запуск (--deploy-on-start): деплою оба сервиса на ${remoteSha.slice(0, 7)}...`);
      await deployTarget(mirrorDir, SERVICES.backend_go, dryRun);
      await deployTarget(mirrorDir, SERVICES.discord_bot, dryRun);
    } else {
      log(`Базовый коммит зафиксирован: ${remoteSha.slice(0, 7)}. Жду новых пушей в ${BRANCH}...`);
    }
    if (!dryRun) {
      await writeSavedSha(shaFile, remoteSha);
    }
    return;
  }

  if (remoteSha === lastSha) {
    return;
  }

  log(`Обнаружен новый коммит в ${BRANCH}: ${lastSha.slice(0, 7)} -> ${remoteSha.slice(0, 7)}`);
  await ensureMirrorRepo(mirrorDir);
  await runCmd('git', ['fetch', 'origin', BRANCH], { cwd: mirrorDir });
  await runCmd('git', ['reset', '--hard', `origin/${BRANCH}`], { cwd: mirrorDir });

  let changedFiles = [];
  try {
    const { stdout: diffOut } = await runCmd(
      'git',
      ['diff', '--name-only', lastSha, remoteSha],
      { cwd: mirrorDir }
    );
    changedFiles = diffOut
      .split(/\r?\n/)
      .map((s) => s.trim())
      .filter(Boolean);
  } catch {
    // Если oldSha не найден (force-push / shallow), деплоим оба сервиса безопасно
    changedFiles = ['backend_go/', 'discord_bot/'];
  }

  const targets = classifyChangedServices(changedFiles);
  if (targets.length === 0) {
    log(
      `Изменения не затронули backend_go/ или discord_bot/ (${changedFiles.length} файл.), деплой Railway не нужен.`
    );
  } else {
    for (const target of targets) {
      await deployTarget(mirrorDir, target, dryRun);
    }
  }

  if (!dryRun) {
    await writeSavedSha(shaFile, remoteSha);
  }
}

async function main() {
  const args = new Set(process.argv.slice(2));
  const dryRun = args.has('--dry-run');
  const once = args.has('--once');
  const deployOnStart = args.has('--deploy-on-start');

  const mirrorDir = getMirrorDir();
  const shaFile = path.join(path.dirname(mirrorDir), 'last_deployed_sha.txt');

  log('==================================================');
  log(`MusicMatch Auto-Deploy Watcher запущен`);
  log(`Репозиторий: ${REPO_URL} (${BRANCH})`);
  log(`Интервал проверки: каждые ${POLL_SECONDS} сек${dryRun ? ' [DRY-RUN]' : ''}`);
  log(`Зеркало: ${mirrorDir}`);
  log('Для остановки нажмите Ctrl+C');
  log('==================================================');

  let running = false;
  let stopped = false;

  const tick = async () => {
    if (running || stopped) return;
    running = true;
    try {
      await checkAndDeploy({ mirrorDir, shaFile, dryRun, deployOnStart });
    } catch (err) {
      console.error(`[${nowLabel()}] Ошибка проверки/деплоя: ${err.message}`);
    } finally {
      running = false;
    }
  };

  await tick();
  if (once) return;

  const timer = setInterval(tick, POLL_SECONDS * 1000);
  const shutdown = (sig) => {
    stopped = true;
    clearInterval(timer);
    log(`Остановка watcher по сигналу ${sig}...`);
    process.exit(0);
  };
  process.on('SIGINT', () => shutdown('SIGINT'));
  process.on('SIGTERM', () => shutdown('SIGTERM'));
}

const currentFile = path.resolve(fileURLToPath(import.meta.url));
const entryFile = process.argv[1] ? path.resolve(process.argv[1]) : '';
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
