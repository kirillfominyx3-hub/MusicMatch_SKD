// MusicMatch Discord Activity / Mini Control Window (Editorial Dark)
// Served directly by Cloudflare Worker at /activity (zero external build step).

export const ACTIVITY_HTML = `<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover" />
<title>MusicMatch • Discord Activity</title>
<style>
  :root {
    --bg: #0a0a0d;
    --surface: #121217;
    --elevated: #18181f;
    --line: rgba(255,255,255,0.08);
    --line-hi: rgba(255,255,255,0.18);
    --text: #f4f4f5;
    --muted: rgba(255,255,255,0.56);
    --dim: rgba(255,255,255,0.36);
    --ok: #34d399;
    --err: #f87171;
    --r: 14px;
  }
  * { box-sizing: border-box; }
  html, body {
    margin: 0; padding: 0; height: 100%;
    background: var(--bg); color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Inter, Roboto, sans-serif;
    -webkit-font-smoothing: antialiased;
  }
  body { display: flex; flex-direction: column; overflow: hidden; }
  button, input, textarea { font: inherit; color: inherit; }
  .hidden { display: none !important; }

  /* Header */
  header {
    display: flex; align-items: center; justify-content: space-between;
    padding: 12px 16px; border-bottom: 1px solid var(--line);
    background: #0d0d11; flex: 0 0 auto; gap: 10px;
  }
  .brand { display: flex; align-items: center; gap: 10px; min-width: 0; }
  .logo {
    width: 30px; height: 30px; border-radius: 9px;
    background: var(--elevated); border: 1px solid var(--line-hi);
    display: grid; place-items: center; flex: 0 0 auto;
    font-weight: 800; font-size: 13px;
  }
  .brand-title { font-weight: 700; font-size: 14px; letter-spacing: -0.2px; }
  .status-pill {
    display: inline-flex; align-items: center; gap: 6px;
    padding: 5px 10px; border-radius: 999px;
    background: var(--surface); border: 1px solid var(--line);
    font-size: 11.5px; color: var(--muted); white-space: nowrap;
  }
  .dot { width: 7px; height: 7px; border-radius: 50%; background: var(--dim); }
  .dot.on { background: var(--ok); }

  /* Tabs */
  nav {
    display: flex; gap: 6px; padding: 10px 16px 0; flex: 0 0 auto;
    border-bottom: 1px solid var(--line); background: #0b0b0f;
  }
  nav button {
    background: transparent; border: none; border-bottom: 2px solid transparent;
    padding: 8px 12px 10px; font-size: 13px; font-weight: 600;
    color: var(--muted); cursor: pointer; transition: .15s;
  }
  nav button:hover { color: var(--text); }
  nav button.active { color: #fff; border-bottom-color: #fff; }

  /* Main scrollable area */
  main { flex: 1 1 auto; overflow-y: auto; padding: 14px 16px 110px; }
  .card {
    background: var(--surface); border: 1px solid var(--line);
    border-radius: var(--r); padding: 14px; margin-bottom: 12px;
  }
  .row { display: flex; align-items: center; gap: 8px; }
  .grow { flex: 1 1 auto; min-width: 0; }
  .input {
    width: 100%; background: #0b0b0f; border: 1px solid var(--line);
    border-radius: 10px; padding: 10px 12px; font-size: 13.5px;
    outline: none; transition: .15s;
  }
  .input:focus { border-color: rgba(255,255,255,0.42); }
  .btn {
    border: 1px solid var(--line-hi); background: var(--elevated);
    border-radius: 10px; padding: 9px 14px; font-size: 13px; font-weight: 600;
    cursor: pointer; transition: .14s; white-space: nowrap;
  }
  .btn:hover { background: #22222a; }
  .btn:disabled { opacity: 0.45; cursor: default; }
  .btn.primary { background: #fff; color: #0a0a0d; border-color: #fff; }
  .btn.primary:hover { background: #e4e4e7; }
  .btn.danger { color: var(--err); border-color: rgba(248,113,113,0.30); background: transparent; }
  .btn.sm { padding: 6px 10px; font-size: 12px; border-radius: 8px; }

  .pills { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 12px; }
  .pill {
    padding: 6px 12px; border-radius: 999px; font-size: 12px; font-weight: 600;
    border: 1px solid var(--line); background: var(--surface); color: var(--muted);
    cursor: pointer;
  }
  .pill.active { background: #fff; color: #0a0a0d; border-color: #fff; }

  /* Track rows */
  .track {
    display: flex; align-items: center; gap: 11px;
    padding: 8px 10px; border-radius: 11px; transition: .12s;
  }
  .track:hover { background: rgba(255,255,255,0.045); }
  .art {
    width: 44px; height: 44px; border-radius: 8px; object-fit: cover;
    background: var(--elevated); flex: 0 0 auto;
  }
  .meta { flex: 1 1 auto; min-width: 0; }
  .title { font-size: 13.5px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sub { font-size: 11.5px; color: var(--muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; margin-top: 2px; }
  .dur { font-size: 11.5px; color: var(--dim); font-variant-numeric: tabular-nums; flex: 0 0 auto; }

  /* Playlist cards */
  .pl-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px; }
  .pl-card {
    background: var(--surface); border: 1px solid var(--line);
    border-radius: 12px; padding: 12px; cursor: pointer; transition: .14s;
  }
  .pl-card:hover { border-color: var(--line-hi); background: #16161d; }
  .pl-cover {
    width: 38px; height: 38px; border-radius: 9px; margin-bottom: 10px;
    display: grid; place-items: center; font-size: 16px; color: #fff;
  }

  /* Bottom Player Dock */
  footer {
    position: fixed; left: 0; right: 0; bottom: 0;
    background: rgba(14,14,18,0.96); backdrop-filter: blur(12px);
    border-top: 1px solid var(--line);
    padding: 10px 16px calc(10px + env(safe-area-inset-bottom));
    display: flex; align-items: center; gap: 12px; flex-wrap: wrap;
  }
  .dock-info { display: flex; align-items: center; gap: 10px; flex: 1 1 180px; min-width: 0; }
  .dock-ctrl { display: flex; align-items: center; gap: 6px; }
  .icon-btn {
    width: 34px; height: 34px; border-radius: 50%; border: 1px solid var(--line);
    background: var(--elevated); color: #fff; cursor: pointer; display: grid; place-items: center;
    font-size: 13px;
  }
  .icon-btn:hover { background: #262630; }
  .icon-btn.play { width: 38px; height: 38px; background: #fff; color: #0a0a0d; border-color: #fff; font-weight: 700; }
  input[type=range] { width: 84px; accent-color: #fff; }

  /* Login screen */
  .login-wrap {
    flex: 1 1 auto; display: grid; place-items: center; padding: 24px;
  }
  .login-box {
    width: 100%; max-width: 360px; background: var(--surface);
    border: 1px solid var(--line); border-radius: 18px; padding: 24px;
  }
  .login-box h1 { margin: 0 0 6px; font-size: 20px; letter-spacing: -0.4px; }
  .login-box p { margin: 0 0 18px; font-size: 13px; color: var(--muted); }
  .field { margin-bottom: 12px; }
  .field label { display: block; font-size: 12px; color: var(--muted); margin-bottom: 5px; font-weight: 600; }

  /* Toast */
  #toast {
    position: fixed; top: 58px; left: 50%; transform: translateX(-50%);
    background: #1d1d26; border: 1px solid var(--line-hi); color: #fff;
    padding: 8px 14px; border-radius: 999px; font-size: 12.5px; font-weight: 500;
    box-shadow: 0 10px 30px rgba(0,0,0,0.5); z-index: 99; opacity: 0; pointer-events: none; transition: .2s;
  }
  #toast.show { opacity: 1; }
  .empty { text-align: center; padding: 34px 16px; color: var(--muted); font-size: 13px; }
</style>
</head>
<body>
<header>
  <div class="brand">
    <div class="logo">♫</div>
    <div>
      <div class="brand-title">MusicMatch</div>
    </div>
  </div>
  <div class="status-pill"><span id="vcDot" class="dot"></span><span id="vcLabel">Загрузка…</span></div>
</header>

<div id="toast"></div>

<!-- Auth screen -->
<div id="loginView" class="login-wrap hidden">
  <form id="loginForm" class="login-box">
    <h1>Вход в MusicMatch</h1>
    <p>Управляйте Discord-ботом, поиском и плейлистами в отдельном окне.</p>
    <div class="field">
      <label>Email</label>
      <input id="emailInput" class="input" type="email" required placeholder="you@example.com" />
    </div>
    <div class="field">
      <label>Пароль</label>
      <input id="passInput" class="input" type="password" required placeholder="••••••" />
    </div>
    <div id="loginErr" style="color:var(--err);font-size:12px;margin-bottom:10px;" class="hidden"></div>
    <button class="btn primary" style="width:100%;" type="submit">Войти</button>
  </form>
</div>

<!-- Main app -->
<div id="appView" class="hidden" style="display:flex;flex-direction:column;flex:1 1 auto;min-height:0;">
  <nav>
    <button data-tab="search" class="active">Поиск</button>
    <button data-tab="playlists">Плейлисты</button>
    <button data-tab="trends">Тренды</button>
    <button data-tab="status">Статус</button>
  </nav>

  <main>
    <!-- Search -->
    <section id="tab-search">
      <form id="searchForm" class="card row">
        <input id="searchInput" class="input grow" placeholder="Название трека или ссылка YouTube / SoundCloud / VK…" />
        <button class="btn primary" type="submit">Найти</button>
      </form>
      <div id="searchResults"></div>
    </section>

    <!-- Playlists -->
    <section id="tab-playlists" class="hidden">
      <div id="plListView">
        <div class="row" style="justify-content:space-between;margin-bottom:10px;">
          <div style="font-weight:700;font-size:15px;">Ваши плейлисты</div>
          <button id="showCreatePlBtn" class="btn primary sm">+ Новый</button>
        </div>
        <form id="createPlForm" class="card hidden">
          <div class="field"><input id="plNameInput" class="input" placeholder="Название плейлиста" required maxlength="60" /></div>
          <div class="field"><input id="plDescInput" class="input" placeholder="Описание (необязательно)" maxlength="160" /></div>
          <div class="row" style="justify-content:flex-end;">
            <button type="button" id="cancelCreatePlBtn" class="btn sm">Отмена</button>
            <button type="submit" class="btn primary sm">Создать</button>
          </div>
        </form>
        <div id="plGrid" class="pl-grid"></div>
      </div>

      <div id="plDetailView" class="hidden">
        <div class="row" style="margin-bottom:10px;">
          <button id="plBackBtn" class="btn sm">← Назад</button>
          <div id="plDetailTitle" class="grow" style="font-weight:700;font-size:15px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;"></div>
          <button id="plPlayAllBtn" class="btn primary sm">▶ Играть</button>
          <button id="plDeleteBtn" class="btn danger sm">Удалить</button>
        </div>
        <form id="plAddForm" class="card row">
          <input id="plAddInput" class="input grow" placeholder="Добавить по названию или ссылке YouTube…" />
          <button class="btn primary sm" type="submit">Добавить</button>
        </form>
        <div id="plAddResults"></div>
        <div id="plTracks"></div>
      </div>
    </section>

    <!-- Trends -->
    <section id="tab-trends" class="hidden">
      <div class="pills" id="trendPills">
        <button class="pill active" data-src="youtube">YouTube</button>
        <button class="pill" data-src="vk">VK Музыка</button>
        <button class="pill" data-src="soundcloud">SoundCloud</button>
        <button class="pill" data-src="spotify">Spotify</button>
      </div>
      <div id="trendResults"></div>
    </section>

    <!-- Status -->
    <section id="tab-status" class="hidden">
      <div class="card">
        <div style="font-weight:700;margin-bottom:8px;">Discord-бот</div>
        <div id="statusDetails" class="sub" style="font-size:13px;white-space:normal;line-height:1.6;">Загрузка…</div>
      </div>
      <div class="card row" style="justify-content:space-between;">
        <div class="sub" style="font-size:13px;">Аккаунт: <strong id="accountName" style="color:#fff;">—</strong></div>
        <button id="logoutBtn" class="btn danger sm">Выйти</button>
      </div>
    </section>
  </main>

  <footer>
    <div class="dock-info">
      <img id="npArt" class="art" alt="" src="" style="display:none;" />
      <div class="meta">
        <div id="npTitle" class="title">Ничего не играет</div>
        <div id="npArtist" class="sub">Запустите трек через поиск или плейлист</div>
      </div>
    </div>
    <div class="dock-ctrl">
      <button class="icon-btn" data-act="previous" title="Предыдущий">⏮</button>
      <button class="icon-btn play" id="playToggleBtn" data-act="toggle" title="Пауза / Пуск">▶</button>
      <button class="icon-btn" data-act="skip" title="Следующий">⏭</button>
      <button class="icon-btn" data-act="shuffle" title="Перемешать">🔀</button>
      <button class="icon-btn" data-act="loop" title="Повтор">🔁</button>
      <input id="volRange" type="range" min="0" max="150" value="100" title="Громкость" />
      <button class="icon-btn" data-act="leave" title="Выйти из войса" style="color:var(--err);">✕</button>
    </div>
  </footer>
</div>

<script type="module">
const API = '/api';
const $ = (id) => document.getElementById(id);
let token = localStorage.getItem('mm_act_token') || '';
let username = localStorage.getItem('mm_act_user') || '';
let playlists = [];
let activePlaylist = null;
let lastStatus = null;
let pollTimer = null;

function toast(msg) {
  const el = $('toast');
  el.textContent = msg;
  el.classList.add('show');
  clearTimeout(toast._t);
  toast._t = setTimeout(() => el.classList.remove('show'), 2600);
}
function fmtDur(s) {
  s = Number(s) || 0;
  if (s <= 0) return '--:--';
  const m = Math.floor(s / 60), sec = Math.floor(s % 60);
  return m + ':' + String(sec).padStart(2, '0');
}
async function api(path, opts = {}) {
  const headers = { 'Content-Type': 'application/json', ...(opts.headers || {}) };
  if (token) headers.Authorization = 'Bearer ' + token;
  const res = await fetch(API + path, { ...opts, headers });
  const text = await res.text();
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = null; }
  if (!res.ok) {
    const err = new Error(data?.detail || data?.error || ('HTTP ' + res.status));
    err.status = res.status;
    throw err;
  }
  return data;
}
function esc(s) {
  return String(s || '').replace(/[&<>"']/g, (c) => ({ '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;' }[c]));
}
function isUrl(q) { return /^https?:\\/\\//i.test((q || '').trim()); }

function showLogin() {
  $('loginView').classList.remove('hidden');
  $('appView').classList.add('hidden');
  $('vcLabel').textContent = 'Не авторизован';
  $('vcDot').classList.remove('on');
  clearInterval(pollTimer);
}
function showApp() {
  $('loginView').classList.add('hidden');
  $('appView').classList.remove('hidden');
  $('accountName').textContent = username || 'MusicMatch';
  refreshStatus();
  loadPlaylists();
  loadTrends('youtube');
  clearInterval(pollTimer);
  pollTimer = setInterval(refreshStatus, 5000);
}

$('loginForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  $('loginErr').classList.add('hidden');
  try {
    const res = await api('/auth/login', {
      method: 'POST',
      body: JSON.stringify({ email: $('emailInput').value.trim(), password: $('passInput').value }),
    });
    token = res.token || res.access_token || '';
    username = res.user?.username || res.username || $('emailInput').value.trim();
    if (!token) throw new Error('Сервер не вернул токен');
    localStorage.setItem('mm_act_token', token);
    localStorage.setItem('mm_act_user', username);
    showApp();
  } catch (err) {
    $('loginErr').textContent = err.message;
    $('loginErr').classList.remove('hidden');
  }
});

$('logoutBtn').addEventListener('click', () => {
  token = ''; username = '';
  localStorage.removeItem('mm_act_token');
  localStorage.removeItem('mm_act_user');
  showLogin();
});

// Tabs
document.querySelectorAll('nav button').forEach((btn) => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('nav button').forEach((b) => b.classList.remove('active'));
    btn.classList.add('active');
    const tab = btn.dataset.tab;
    ['search','playlists','trends','status'].forEach((t) => $('tab-' + t).classList.toggle('hidden', t !== tab));
    if (tab === 'playlists') loadPlaylists();
  });
});

// Status polling
async function refreshStatus() {
  try {
    const st = await api('/discord/status');
    lastStatus = st;
    const voice = st?.voice || {};
    const inVoice = Boolean(voice.in_voice);
    $('vcDot').classList.toggle('on', inVoice);
    $('vcLabel').textContent = inVoice ? (voice.channel_name || 'В голосовом') : (st?.linked ? 'Бот готов' : 'Не привязан');
    const cur = voice.current_track || null;
    if (cur) {
      $('npTitle').textContent = cur.title || 'Трек';
      $('npArtist').textContent = cur.artist || '';
      if (cur.thumbnail_url) { $('npArt').src = cur.thumbnail_url; $('npArt').style.display = 'block'; }
      else { $('npArt').style.display = 'none'; }
      $('playToggleBtn').textContent = voice.paused ? '▶' : '⏸';
    } else {
      $('npTitle').textContent = 'Ничего не играет';
      $('npArtist').textContent = inVoice ? 'Выберите трек из поиска или плейлиста' : 'Подключитесь к голосовому каналу';
      $('npArt').style.display = 'none';
      $('playToggleBtn').textContent = '▶';
    }
    if (typeof voice.volume === 'number') $('volRange').value = String(voice.volume);
    $('statusDetails').innerHTML =
      'Бот онлайн: <strong style="color:#fff">' + (st?.bot_online ? 'Да' : 'Нет') + '</strong><br>' +
      'Привязка Discord: <strong style="color:#fff">' + (st?.linked ? esc(st.discord_username || 'Да') : 'Нет (/link в Discord)') + '</strong><br>' +
      'Голосовой канал: <strong style="color:#fff">' + (inVoice ? esc(voice.channel_name || 'Подключён') : 'Нет') + '</strong><br>' +
      'В очереди: <strong style="color:#fff">' + (voice.queue_length || 0) + '</strong>';
  } catch (err) {
    if (err.status === 401) showLogin();
  }
}

async function sendControl(action, value) {
  try {
    await api('/discord/control', { method: 'POST', body: JSON.stringify({ action, value }) });
    setTimeout(refreshStatus, 500);
  } catch (err) {
    toast('Ошибка: ' + err.message);
  }
}
document.querySelectorAll('[data-act]').forEach((btn) => {
  btn.addEventListener('click', () => {
    const act = btn.dataset.act;
    if (act === 'toggle') sendControl(lastStatus?.voice?.paused ? 'resume' : 'pause');
    else sendControl(act);
  });
});
let volDeb = null;
$('volRange').addEventListener('input', (e) => {
  clearTimeout(volDeb);
  volDeb = setTimeout(() => sendControl('volume', Number(e.target.value)), 220);
});

async function playInDiscord(track, playNow = true) {
  try {
    await api('/discord/play', {
      method: 'POST',
      body: JSON.stringify({
        track: {
          id: track.id || track.videoId,
          videoId: track.videoId || track.id,
          title: track.title || 'Без названия',
          artist: track.artist || '',
          duration: Number(track.duration || track.durationSeconds || 0),
          thumbnail_url: track.thumbnail_url || track.thumbnailUrl || '',
          source: track.source || 'youtube',
        },
        play_now: playNow,
      }),
    });
    toast((playNow ? '▶ Включено: ' : '+ В очередь: ') + (track.title || 'трек'));
    setTimeout(refreshStatus, 700);
  } catch (err) {
    toast('Ошибка: ' + err.message);
  }
}

function renderTrackList(container, tracks, opts = {}) {
  if (!tracks?.length) {
    container.innerHTML = '<div class="empty">Ничего не найдено</div>';
    return;
  }
  container.innerHTML = '';
  tracks.forEach((t) => {
    const row = document.createElement('div');
    row.className = 'track';
    const art = t.thumbnail_url || t.thumbnailUrl || '';
    row.innerHTML =
      '<img class="art" src="' + esc(art) + '" onerror="this.style.visibility=\\'hidden\\'" />' +
      '<div class="meta"><div class="title">' + esc(t.title) + '</div><div class="sub">' + esc(t.artist) + '</div></div>' +
      '<div class="dur">' + fmtDur(t.duration || t.durationSeconds) + '</div>';
    if (opts.onPick) {
      const b = document.createElement('button');
      b.className = 'btn primary sm'; b.textContent = opts.pickLabel || '+ Добавить';
      b.onclick = () => opts.onPick(t);
      row.appendChild(b);
    } else {
      const p = document.createElement('button');
      p.className = 'btn primary sm'; p.textContent = '▶';
      p.onclick = () => playInDiscord(t, true);
      const q = document.createElement('button');
      q.className = 'btn sm'; q.textContent = '+';
      q.onclick = () => playInDiscord(t, false);
      row.append(p, q);
      if (opts.onRemove) {
        const rm = document.createElement('button');
        rm.className = 'btn danger sm'; rm.textContent = '✕';
        rm.onclick = () => opts.onRemove(t);
        row.appendChild(rm);
      }
    }
    container.appendChild(row);
  });
}

// Search
$('searchForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  const q = $('searchInput').value.trim();
  if (!q) return;
  $('searchResults').innerHTML = '<div class="empty">Ищем…</div>';
  try {
    const data = await api('/music/search?q=' + encodeURIComponent(q) + '&limit=15');
    const list = Array.isArray(data) ? data : (data?.tracks || data?.results || []);
    renderTrackList($('searchResults'), list);
  } catch (err) {
    $('searchResults').innerHTML = '<div class="empty">Ошибка: ' + esc(err.message) + '</div>';
  }
});

// Trends
document.querySelectorAll('#trendPills .pill').forEach((p) => {
  p.addEventListener('click', () => {
    document.querySelectorAll('#trendPills .pill').forEach((x) => x.classList.remove('active'));
    p.classList.add('active');
    loadTrends(p.dataset.src);
  });
});
async function loadTrends(src) {
  $('trendResults').innerHTML = '<div class="empty">Загрузка чарта…</div>';
  try {
    const path = src === 'vk' ? '/music/vk-hits' : src === 'soundcloud' ? '/music/soundcloud-viral' : src === 'spotify' ? '/music/spotify-hits' : '/music/trending?limit=25';
    const data = await api(path);
    const list = Array.isArray(data) ? data : (data?.tracks || []);
    renderTrackList($('trendResults'), list);
  } catch (err) {
    $('trendResults').innerHTML = '<div class="empty">Ошибка: ' + esc(err.message) + '</div>';
  }
}

// Playlists
async function loadPlaylists() {
  try {
    const data = await api('/playlists');
    playlists = Array.isArray(data) ? data : (data?.playlists || []);
    renderPlaylists();
  } catch (err) {
    if (err.status !== 401) $('plGrid').innerHTML = '<div class="empty">Ошибка загрузки плейлистов</div>';
  }
}
function renderPlaylists() {
  if (!playlists.length) {
    $('plGrid').innerHTML = '<div class="empty" style="grid-column:1/-1;">Плейлистов пока нет. Нажмите «+ Новый».</div>';
    return;
  }
  $('plGrid').innerHTML = '';
  playlists.forEach((pl) => {
    const c = document.createElement('div');
    c.className = 'pl-card';
    const color = pl.cover_color || pl.coverColor || '#5E5CE6';
    const cnt = pl.track_count ?? pl.tracks?.length ?? 0;
    c.innerHTML =
      '<div class="pl-cover" style="background:' + esc(color) + '">♫</div>' +
      '<div class="title">' + esc(pl.name) + '</div>' +
      '<div class="sub">' + cnt + ' треков</div>';
    c.onclick = () => openPlaylist(pl.id);
    $('plGrid').appendChild(c);
  });
}
async function openPlaylist(id) {
  try {
    const pl = await api('/playlists/' + encodeURIComponent(id));
    activePlaylist = pl;
    $('plListView').classList.add('hidden');
    $('plDetailView').classList.remove('hidden');
    $('plDetailTitle').textContent = pl.name || 'Плейлист';
    $('plAddResults').innerHTML = '';
    const handleRemove = async (t) => {
      try {
        const updated = await api('/playlists/' + encodeURIComponent(pl.id) + '/tracks/' + encodeURIComponent(t.id || t.videoId), { method: 'DELETE' });
        activePlaylist = updated;
        renderTrackList($('plTracks'), updated.tracks || [], { onRemove: handleRemove });
        toast('Удалено из плейлиста');
      } catch (err) { toast('Ошибка: ' + err.message); }
    };
    renderTrackList($('plTracks'), pl.tracks || [], { onRemove: handleRemove });
  } catch (err) { toast('Ошибка: ' + err.message); }
}

$('plBackBtn').addEventListener('click', () => {
  $('plDetailView').classList.add('hidden');
  $('plListView').classList.remove('hidden');
  loadPlaylists();
});
$('showCreatePlBtn').addEventListener('click', () => $('createPlForm').classList.toggle('hidden'));
$('cancelCreatePlBtn').addEventListener('click', () => $('createPlForm').classList.add('hidden'));
$('createPlForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  try {
    const created = await api('/playlists', {
      method: 'POST',
      body: JSON.stringify({ name: $('plNameInput').value.trim(), description: $('plDescInput').value.trim(), cover_color: '#5E5CE6' }),
    });
    $('plNameInput').value = ''; $('plDescInput').value = '';
    $('createPlForm').classList.add('hidden');
    toast('Плейлист создан!');
    openPlaylist(created.id);
  } catch (err) { toast('Ошибка: ' + err.message); }
});
$('plPlayAllBtn').addEventListener('click', async () => {
  if (!activePlaylist) return;
  try {
    await api('/discord/play-playlist', { method: 'POST', body: JSON.stringify({ playlist_id: activePlaylist.id }) });
    toast('▶ Плейлист запущен в Discord');
    setTimeout(refreshStatus, 700);
  } catch (err) { toast('Ошибка: ' + err.message); }
});
$('plDeleteBtn').addEventListener('click', async () => {
  if (!activePlaylist || !confirm('Удалить плейлист «' + activePlaylist.name + '»?')) return;
  try {
    await api('/playlists/' + encodeURIComponent(activePlaylist.id), { method: 'DELETE' });
    toast('Плейлист удалён');
    $('plDetailView').classList.add('hidden');
    $('plListView').classList.remove('hidden');
    loadPlaylists();
  } catch (err) { toast('Ошибка: ' + err.message); }
});
$('plAddForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  if (!activePlaylist) return;
  const q = $('plAddInput').value.trim();
  if (!q) return;
  $('plAddResults').innerHTML = '<div class="empty">Ищем…</div>';
  try {
    const data = await api('/music/search?q=' + encodeURIComponent(q) + '&limit=8');
    const list = Array.isArray(data) ? data : (data?.tracks || data?.results || []);
    if (isUrl(q) && list.length) {
      await addTrackToActive(list[0]);
      $('plAddInput').value = '';
      $('plAddResults').innerHTML = '';
      return;
    }
    renderTrackList($('plAddResults'), list, {
      pickLabel: '+ В плейлист',
      onPick: async (t) => {
        await addTrackToActive(t);
        $('plAddResults').innerHTML = '';
        $('plAddInput').value = '';
      },
    });
  } catch (err) {
    $('plAddResults').innerHTML = '<div class="empty">Ошибка: ' + esc(err.message) + '</div>';
  }
});
async function addTrackToActive(t) {
  if (!activePlaylist) return;
  try {
    const updated = await api('/playlists/' + encodeURIComponent(activePlaylist.id) + '/tracks', {
      method: 'POST',
      body: JSON.stringify({
        id: t.id || t.videoId,
        videoId: t.videoId || t.id,
        title: t.title || 'Без названия',
        artist: t.artist || '',
        duration: Number(t.duration || t.durationSeconds || 0),
        thumbnail_url: t.thumbnail_url || t.thumbnailUrl || '',
        source: t.source || 'youtube',
      }),
    });
    toast('+ Добавлено: ' + t.title);
    openPlaylist(updated.id || activePlaylist.id);
  } catch (err) { toast('Ошибка: ' + err.message); }
}

async function bootstrapAuth() {
  const hash = location.hash || '';
  const match = hash.match(/[#&]auth=([^&]+)/);
  if (match && match[1]) {
    const oneTime = decodeURIComponent(match[1]);
    // Сразу очищаем одноразовый токен из адресной строки
    history.replaceState(null, '', location.pathname + location.search);
    try {
      const res = await api('/discord/activity-exchange', {
        method: 'POST',
        body: JSON.stringify({ token: oneTime }),
      });
      if (res?.token) {
        token = res.token;
        username = res.user?.username || 'MusicMatch';
        localStorage.setItem('mm_act_token', token);
        localStorage.setItem('mm_act_user', username);
        showApp();
        toast('Вы вошли как @' + username);
        return;
      }
    } catch (err) {
      toast(err.message || 'Ссылка устарела');
    }
  }
  if (token) showApp(); else showLogin();
}
bootstrapAuth();
</script>
</body>
</html>`;
