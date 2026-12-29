// MusicMatch Discord Activity / Mini Control Window (Editorial Dark)
// Served directly by Cloudflare Worker at /activity (zero external build step).

export const ACTIVITY_HTML = `<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover" />
<title>MusicMatch • Control</title>
<style>
  :root {
    --bg: #08080b;
    --bg-soft: #0d0d12;
    --surface: rgba(255,255,255,0.035);
    --surface-hover: rgba(255,255,255,0.068);
    --elevated: #14141b;
    --line: rgba(255,255,255,0.075);
    --line-hi: rgba(255,255,255,0.16);
    --text: #f4f4f6;
    --muted: rgba(244,244,246,0.56);
    --dim: rgba(244,244,246,0.34);
    --accent: #7c83ff;
    --accent-soft: rgba(124,131,255,0.16);
    --ok: #34d399;
    --err: #fb7185;
    --r: 14px;
    --maxw: 980px;
  }
  * { box-sizing: border-box; }
  html, body {
    margin: 0; padding: 0; height: 100%;
    background: var(--bg); color: var(--text);
    font-family: Inter, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    -webkit-font-smoothing: antialiased;
  }
  body {
    display: flex; flex-direction: column; overflow: hidden;
    background:
      radial-gradient(900px 420px at 50% -120px, rgba(124,131,255,0.12), transparent 65%),
      var(--bg);
  }
  button, input, textarea { font: inherit; color: inherit; }
  svg { display: block; flex: 0 0 auto; }
  .hidden { display: none !important; }

  /* Scrollbar */
  main::-webkit-scrollbar { width: 8px; }
  main::-webkit-scrollbar-track { background: transparent; }
  main::-webkit-scrollbar-thumb { background: rgba(255,255,255,0.10); border-radius: 99px; }
  main::-webkit-scrollbar-thumb:hover { background: rgba(255,255,255,0.20); }

  /* Header */
  header {
    flex: 0 0 auto;
    border-bottom: 1px solid var(--line);
    background: rgba(10,10,14,0.82);
    backdrop-filter: blur(14px);
    z-index: 20;
  }
  .header-inner {
    max-width: var(--maxw); margin: 0 auto;
    padding: 12px 20px;
    display: flex; align-items: center; justify-content: space-between; gap: 14px;
  }
  .brand { display: flex; align-items: center; gap: 11px; min-width: 0; }
  .logo {
    width: 34px; height: 34px; border-radius: 10px;
    background: linear-gradient(135deg, #232336, #13131c);
    border: 1px solid var(--line-hi);
    display: grid; place-items: center; flex: 0 0 auto;
    color: #fff;
    box-shadow: 0 4px 16px rgba(0,0,0,0.35);
  }
  .brand-title { font-weight: 700; font-size: 14.5px; letter-spacing: -0.25px; line-height: 1.15; }
  .brand-sub { font-size: 11px; color: var(--dim); margin-top: 1px; }

  .status-pill {
    display: inline-flex; align-items: center; gap: 7px;
    padding: 6px 12px; border-radius: 999px;
    background: var(--surface); border: 1px solid var(--line);
    font-size: 12px; font-weight: 500; color: var(--muted); white-space: nowrap;
  }
  .dot { width: 7px; height: 7px; border-radius: 50%; background: var(--dim); }
  .dot.on { background: var(--ok); box-shadow: 0 0 10px rgba(52,211,153,0.65); }

  /* Tabs */
  nav {
    flex: 0 0 auto;
    border-bottom: 1px solid var(--line);
    background: rgba(10,10,14,0.62);
    backdrop-filter: blur(10px);
  }
  .nav-inner {
    max-width: var(--maxw); margin: 0 auto;
    padding: 9px 20px;
    display: flex; gap: 6px; overflow-x: auto;
  }
  nav button {
    display: inline-flex; align-items: center; gap: 7px;
    background: transparent; border: 1px solid transparent;
    border-radius: 999px;
    padding: 7px 14px; font-size: 12.5px; font-weight: 600;
    color: var(--muted); cursor: pointer; transition: .15s ease;
    white-space: nowrap;
  }
  nav button:hover { color: var(--text); background: var(--surface); }
  nav button.active {
    color: #0a0a0d; background: #fff; border-color: #fff;
  }

  /* Main */
  main { flex: 1 1 auto; overflow-y: auto; padding: 18px 20px 116px; }
  .container { max-width: var(--maxw); margin: 0 auto; }

  .card {
    background: var(--surface); border: 1px solid var(--line);
    border-radius: var(--r); padding: 14px; margin-bottom: 14px;
  }
  .row { display: flex; align-items: center; gap: 10px; }
  .grow { flex: 1 1 auto; min-width: 0; }

  /* Search box */
  .search-bar {
    display: flex; align-items: center; gap: 10px;
    background: rgba(255,255,255,0.04);
    border: 1px solid var(--line-hi);
    border-radius: 14px;
    padding: 6px 6px 6px 14px;
    margin-bottom: 16px;
    transition: border-color .15s, box-shadow .15s;
  }
  .search-bar:focus-within {
    border-color: rgba(255,255,255,0.36);
    box-shadow: 0 0 0 3px rgba(124,131,255,0.14);
  }
  .search-bar .search-ico { color: var(--dim); }
  .search-bar input {
    flex: 1 1 auto; min-width: 0;
    background: transparent; border: none; outline: none;
    padding: 8px 0; font-size: 13.5px; color: var(--text);
  }
  .search-bar input::placeholder { color: var(--dim); }

  .input {
    width: 100%; background: rgba(0,0,0,0.28); border: 1px solid var(--line-hi);
    border-radius: 10px; padding: 10px 12px; font-size: 13.5px;
    outline: none; transition: .15s;
  }
  .input:focus { border-color: rgba(255,255,255,0.42); }

  .btn {
    display: inline-flex; align-items: center; justify-content: center; gap: 6px;
    border: 1px solid var(--line-hi); background: var(--elevated);
    border-radius: 10px; padding: 9px 15px; font-size: 12.5px; font-weight: 600;
    cursor: pointer; transition: .14s ease; white-space: nowrap;
  }
  .btn:hover { background: #1e1e28; border-color: rgba(255,255,255,0.24); }
  .btn:disabled { opacity: 0.45; cursor: default; }
  .btn.primary { background: #fff; color: #0a0a0d; border-color: #fff; }
  .btn.primary:hover { background: #e8e8ee; }
  .btn.danger { color: var(--err); border-color: rgba(251,113,133,0.28); background: transparent; }
  .btn.danger:hover { background: rgba(251,113,133,0.10); }
  .btn.sm { padding: 7px 12px; font-size: 12px; border-radius: 9px; }

  .pills { display: flex; flex-wrap: wrap; gap: 7px; margin-bottom: 14px; }
  .pill {
    padding: 6px 13px; border-radius: 999px; font-size: 12px; font-weight: 600;
    border: 1px solid var(--line); background: var(--surface); color: var(--muted);
    cursor: pointer; transition: .14s;
  }
  .pill:hover { color: var(--text); border-color: var(--line-hi); }
  .pill.active { background: #fff; color: #0a0a0d; border-color: #fff; }

  /* Track list */
  .track-list { display: flex; flex-direction: column; gap: 6px; }
  .track {
    display: flex; align-items: center; gap: 13px;
    padding: 9px 12px; border-radius: 13px;
    border: 1px solid transparent;
    background: rgba(255,255,255,0.02);
    transition: background .14s, border-color .14s;
  }
  .track:hover {
    background: var(--surface-hover);
    border-color: var(--line);
  }
  .track.playing {
    background: var(--accent-soft);
    border-color: rgba(124,131,255,0.34);
  }
  .art-wrap {
    width: 48px; height: 48px; border-radius: 9px;
    background: var(--elevated); flex: 0 0 auto;
    overflow: hidden; border: 1px solid var(--line);
    display: grid; place-items: center; color: var(--dim);
  }
  .art { width: 100%; height: 100%; object-fit: cover; display: block; }
  .meta { flex: 1 1 auto; min-width: 0; }
  .title {
    font-size: 13.5px; font-weight: 600; letter-spacing: -0.1px;
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
  }
  .sub {
    font-size: 12px; color: var(--muted);
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis; margin-top: 2px;
  }
  .src-badge {
    font-size: 10px; font-weight: 700; letter-spacing: 0.4px;
    padding: 2px 6px; border-radius: 5px;
    background: rgba(255,255,255,0.07); color: var(--muted);
    text-transform: uppercase; flex: 0 0 auto;
  }
  .dur {
    font-size: 12px; color: var(--dim);
    font-variant-numeric: tabular-nums;
    width: 42px; text-align: right; flex: 0 0 auto;
  }
  .t-actions { display: flex; align-items: center; gap: 6px; flex: 0 0 auto; }
  .t-btn {
    width: 34px; height: 34px; border-radius: 50%;
    border: 1px solid var(--line-hi); background: rgba(255,255,255,0.04);
    color: var(--text); cursor: pointer;
    display: grid; place-items: center; transition: .14s;
  }
  .t-btn:hover { background: rgba(255,255,255,0.12); border-color: rgba(255,255,255,0.28); }
  .t-btn.play { background: #fff; color: #0a0a0d; border-color: #fff; }
  .t-btn.play:hover { background: #e6e6ec; transform: scale(1.04); }
  .t-btn.danger { color: var(--err); border-color: rgba(251,113,133,0.26); }
  .t-btn.danger:hover { background: rgba(251,113,133,0.12); }

  /* Playlist grid */
  .pl-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(210px, 1fr)); gap: 12px; }
  .pl-card {
    background: var(--surface); border: 1px solid var(--line);
    border-radius: 14px; padding: 15px; cursor: pointer; transition: .14s;
  }
  .pl-card:hover { border-color: var(--line-hi); background: var(--surface-hover); transform: translateY(-1px); }
  .pl-cover {
    width: 42px; height: 42px; border-radius: 11px; margin-bottom: 12px;
    display: grid; place-items: center; color: #fff;
    box-shadow: inset 0 1px 0 rgba(255,255,255,0.25);
  }

  /* Bottom Player Dock */
  footer {
    position: fixed; left: 0; right: 0; bottom: 0; z-index: 30;
    background: rgba(13,13,18,0.92);
    backdrop-filter: blur(20px);
    border-top: 1px solid var(--line-hi);
    box-shadow: 0 -12px 32px rgba(0,0,0,0.45);
  }
  .dock-inner {
    max-width: 1240px; margin: 0 auto;
    padding: 11px 20px calc(11px + env(safe-area-inset-bottom));
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr);
    align-items: center; gap: 16px;
  }
  .dock-info { display: flex; align-items: center; gap: 12px; min-width: 0; }
  .dock-art {
    width: 46px; height: 46px; border-radius: 10px;
    object-fit: cover; background: var(--elevated);
    border: 1px solid var(--line); flex: 0 0 auto;
  }
  .dock-ctrl { display: flex; align-items: center; justify-content: center; gap: 8px; }
  .dock-right { display: flex; align-items: center; justify-content: flex-end; gap: 10px; }

  .icon-btn {
    width: 34px; height: 34px; border-radius: 50%;
    border: 1px solid transparent; background: transparent;
    color: var(--muted); cursor: pointer;
    display: grid; place-items: center; transition: .14s;
  }
  .icon-btn:hover { color: #fff; background: rgba(255,255,255,0.08); }
  .icon-btn.active { color: var(--accent); background: var(--accent-soft); }
  .icon-btn.play {
    width: 42px; height: 42px;
    background: #fff; color: #0a0a0d; border-color: #fff;
    box-shadow: 0 4px 16px rgba(255,255,255,0.14);
  }
  .icon-btn.play:hover { background: #e8e8ee; transform: scale(1.04); }
  .icon-btn.leave { color: var(--dim); border-color: var(--line); }
  .icon-btn.leave:hover { color: var(--err); border-color: rgba(251,113,133,0.35); background: rgba(251,113,133,0.10); }

  .vol-wrap { display: flex; align-items: center; gap: 8px; color: var(--muted); }
  input[type=range] {
    width: 96px; height: 4px; -webkit-appearance: none; appearance: none;
    background: rgba(255,255,255,0.16); border-radius: 99px; outline: none; cursor: pointer;
  }
  input[type=range]::-webkit-slider-thumb {
    -webkit-appearance: none; appearance: none;
    width: 12px; height: 12px; border-radius: 50%;
    background: #fff; border: none; box-shadow: 0 1px 4px rgba(0,0,0,0.4);
  }

  /* Login screen */
  .login-wrap { flex: 1 1 auto; display: grid; place-items: center; padding: 24px; }
  .login-box {
    width: 100%; max-width: 370px;
    background: rgba(20,20,27,0.9); border: 1px solid var(--line-hi);
    border-radius: 18px; padding: 26px;
    box-shadow: 0 24px 64px rgba(0,0,0,0.5);
  }
  .login-box h1 { margin: 0 0 6px; font-size: 20px; letter-spacing: -0.4px; }
  .login-box p { margin: 0 0 18px; font-size: 13px; color: var(--muted); line-height: 1.45; }
  .field { margin-bottom: 12px; }
  .field label { display: block; font-size: 12px; color: var(--muted); margin-bottom: 5px; font-weight: 600; }

  /* Status table */
  .kv { display: grid; grid-template-columns: 150px 1fr; gap: 8px 14px; font-size: 13px; }
  .kv .k { color: var(--muted); }
  .kv .v { color: #fff; font-weight: 500; }

  /* Toast */
  #toast {
    position: fixed; top: 70px; left: 50%; transform: translateX(-50%) translateY(-6px);
    background: #1a1a24; border: 1px solid var(--line-hi); color: #fff;
    padding: 9px 15px; border-radius: 999px; font-size: 12.5px; font-weight: 500;
    box-shadow: 0 12px 32px rgba(0,0,0,0.55); z-index: 99;
    opacity: 0; pointer-events: none; transition: .18s ease;
    display: inline-flex; align-items: center; gap: 8px;
  }
  #toast.show { opacity: 1; transform: translateX(-50%) translateY(0); }
  #toast.err { border-color: rgba(251,113,133,0.45); color: #fecdd3; }
  .empty { text-align: center; padding: 44px 16px; color: var(--muted); font-size: 13px; }

  @media (max-width: 720px) {
    .dock-inner { grid-template-columns: 1fr; gap: 10px; }
    .dock-right { justify-content: space-between; }
    .src-badge { display: none; }
    main { padding: 14px 12px 158px; }
    .header-inner, .nav-inner { padding-left: 12px; padding-right: 12px; }
  }
</style>
</head>
<body>
<header>
  <div class="header-inner">
    <div class="brand">
      <div class="logo">
        <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/></svg>
      </div>
      <div>
        <div class="brand-title">MusicMatch</div>
        <div class="brand-sub">Панель управления Discord</div>
      </div>
    </div>
    <div class="status-pill"><span id="vcDot" class="dot"></span><span id="vcLabel">Загрузка…</span></div>
  </div>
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
    <div class="nav-inner">
      <button data-tab="search" class="active">
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>
        Поиск
      </button>
      <button data-tab="playlists">
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15V6"/><path d="M18.5 18a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5Z"/><path d="M12 12H3"/><path d="M16 6H3"/><path d="M12 18H3"/></svg>
        Плейлисты
      </button>
      <button data-tab="trends">
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="22 7 13.5 15.5 8.5 10.5 2 17"/><polyline points="16 7 22 7 22 13"/></svg>
        Тренды
      </button>
      <button data-tab="status">
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 12h-2.48a2 2 0 0 0-1.93 1.46l-2.35 8.36a.25.25 0 0 1-.48 0L9.24 2.18a.25.25 0 0 0-.48 0l-2.35 8.36A2 2 0 0 1 4.49 12H2"/></svg>
        Статус
      </button>
    </div>
  </nav>

  <main>
    <div class="container">
      <!-- Search -->
      <section id="tab-search">
        <form id="searchForm" class="search-bar">
          <svg class="search-ico" width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>
          <input id="searchInput" placeholder="Название трека или ссылка YouTube / SoundCloud / VK…" />
          <button class="btn primary" type="submit">Найти</button>
        </form>
        <div id="searchResults" class="track-list">
          <div class="empty">Введите название песни или вставьте ссылку, чтобы включить её в голосовом канале.</div>
        </div>
      </section>

      <!-- Playlists -->
      <section id="tab-playlists" class="hidden">
        <div id="plListView">
          <div class="row" style="justify-content:space-between;margin-bottom:14px;">
            <div style="font-weight:700;font-size:16px;letter-spacing:-0.2px;">Ваши плейлисты</div>
            <div class="row" style="gap:8px;">
              <button id="showImportPlBtn" class="btn sm">
                <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/></svg>
                Импорт
              </button>
              <button id="showCreatePlBtn" class="btn primary sm">
                <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>
                Новый
              </button>
            </div>
          </div>
          <form id="importPlForm" class="card hidden">
            <div style="font-size:12.5px;color:var(--muted);margin-bottom:10px;">
              Вставьте ссылку на публичный плейлист или альбом <strong>YouTube</strong>, <strong>Spotify</strong>, <strong>VK Музыка</strong> или <strong>SoundCloud</strong> (до <strong>1000 треков</strong>).
            </div>
            <div class="field"><input id="plImportUrlInput" class="input" type="url" placeholder="https://open.spotify.com/playlist/... или youtube.com/playlist?list=..." required /></div>
            <div class="field"><input id="plImportNameInput" class="input" placeholder="Своё название (необязательно)" maxlength="60" /></div>
            <div class="row" style="justify-content:flex-end;">
              <button type="button" id="cancelImportPlBtn" class="btn sm">Отмена</button>
              <button type="submit" id="submitImportPlBtn" class="btn primary sm">Перенести плейлист</button>
            </div>
          </form>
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
          <div class="row" style="margin-bottom:14px;">
            <button id="plBackBtn" class="btn sm">
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>
              Назад
            </button>
            <div id="plDetailTitle" class="grow" style="font-weight:700;font-size:16px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;"></div>
            <button id="plPlayAllBtn" class="btn primary sm">
              <svg width="13" height="13" viewBox="0 0 24 24" fill="currentColor"><polygon points="6 4 20 12 6 20 6 4"/></svg>
              Играть всё
            </button>
            <button id="plDeleteBtn" class="btn danger sm" title="Удалить плейлист">
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6h18"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/></svg>
            </button>
          </div>
          <form id="plAddForm" class="search-bar">
            <svg class="search-ico" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>
            <input id="plAddInput" placeholder="Добавить трек по названию или ссылке YouTube…" />
            <button class="btn primary sm" type="submit">Добавить</button>
          </form>
          <div id="plAddResults" class="track-list" style="margin-bottom:12px;"></div>
          <div id="plTracks" class="track-list"></div>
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
        <div id="trendResults" class="track-list"></div>
      </section>

      <!-- Status -->
      <section id="tab-status" class="hidden">
        <div class="card">
          <div style="font-weight:700;font-size:14.5px;margin-bottom:12px;">Состояние Discord-бота</div>
          <div id="statusDetails" class="kv">Загрузка…</div>
        </div>
        <div class="card row" style="justify-content:space-between;">
          <div class="sub" style="font-size:13px;">Аккаунт: <strong id="accountName" style="color:#fff;">—</strong></div>
          <button id="logoutBtn" class="btn danger sm">Выйти</button>
        </div>
      </section>
    </div>
  </main>

  <footer>
    <div class="dock-inner">
      <div class="dock-info">
        <img id="npArt" class="dock-art" alt="" src="" style="display:none;" />
        <div class="meta">
          <div id="npTitle" class="title">Ничего не играет</div>
          <div id="npArtist" class="sub">Запустите трек через поиск или плейлист</div>
        </div>
      </div>

      <div class="dock-ctrl">
        <button class="icon-btn" id="shuffleBtn" data-act="shuffle" title="Перемешать">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 18h1.4c1.3 0 2.5-.6 3.3-1.7l6.1-8.6c.7-1.1 2-1.7 3.3-1.7H22"/><path d="m18 2 4 4-4 4"/><path d="M2 6h1.9c1.5 0 2.9.9 3.6 2.2"/><path d="M22 18h-5.9c-1.3 0-2.6-.7-3.3-1.8l-.5-.8"/><path d="m18 14 4 4-4 4"/></svg>
        </button>
        <button class="icon-btn" data-act="previous" title="Предыдущий">
          <svg width="17" height="17" viewBox="0 0 24 24" fill="currentColor"><polygon points="19 20 9 12 19 4 19 20"/><rect x="5" y="4" width="2.5" height="16" rx="1"/></svg>
        </button>
        <button class="icon-btn play" id="playToggleBtn" data-act="toggle" title="Пауза / Пуск">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><polygon points="7 4 20 12 7 20 7 4"/></svg>
        </button>
        <button class="icon-btn" data-act="skip" title="Следующий">
          <svg width="17" height="17" viewBox="0 0 24 24" fill="currentColor"><polygon points="5 4 15 12 5 20 5 4"/><rect x="16.5" y="4" width="2.5" height="16" rx="1"/></svg>
        </button>
        <button class="icon-btn" id="loopBtn" data-act="loop" title="Повтор">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m17 2 4 4-4 4"/><path d="M3 11v-1a4 4 0 0 1 4-4h14"/><path d="m7 22-4-4 4-4"/><path d="M21 13v1a4 4 0 0 1-4 4H3"/></svg>
        </button>
      </div>

      <div class="dock-right">
        <div class="vol-wrap">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/></svg>
          <input id="volRange" type="range" min="0" max="150" value="100" title="Громкость" />
        </div>
        <button class="icon-btn leave" data-act="leave" title="Отключить бота из голосового">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" x2="9" y1="12" y2="12"/></svg>
        </button>
      </div>
    </div>
  </footer>
</div>

<script type="module">
const API = '/api';
const $ = (id) => document.getElementById(id);

const ICONS = {
  play: '<svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor"><polygon points="6 4 20 12 6 20 6 4"/></svg>',
  playLg: '<svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><polygon points="7 4 20 12 7 20 7 4"/></svg>',
  pauseLg: '<svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="4" width="4.5" height="16" rx="1"/><rect x="13.5" y="4" width="4.5" height="16" rx="1"/></svg>',
  plus: '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>',
  trash: '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6h18"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/></svg>',
  note: '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/></svg>',
};

let token = localStorage.getItem('mm_act_token') || '';
let username = localStorage.getItem('mm_act_user') || '';
let playlists = [];
let activePlaylist = null;
let lastStatus = null;
let pollTimer = null;

function toast(msg, isErr = false) {
  const el = $('toast');
  el.textContent = msg;
  el.classList.toggle('err', isErr);
  el.classList.add('show');
  clearTimeout(el._t);
  el._t = setTimeout(() => el.classList.remove('show'), 2600);
}
function esc(s) {
  return String(s ?? '').replace(/[&<>"']/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
}
function fmtDur(sec) {
  const n = Math.floor(Number(sec || 0));
  if (!Number.isFinite(n) || n <= 0) return '--:--';
  const m = Math.floor(n / 60), s = n % 60;
  return m + ':' + String(s).padStart(2, '0');
}
function isUrl(s) { return /^https?:\\/\\//i.test((s || '').trim()); }
function safeHttpUrl(u) {
  const s = String(u || '').trim();
  if (!s) return '';
  try {
    const parsed = new URL(s);
    return parsed.protocol === 'https:' || parsed.protocol === 'http:' ? parsed.href : '';
  } catch { return ''; }
}
function safeHexColor(c) {
  const s = String(c || '').trim();
  return /^#[0-9A-Fa-f]{6}$/.test(s) ? s : '#5E5CE6';
}
function srcLabel(s) {
  const v = String(s || '').toLowerCase();
  if (v.includes('vk')) return 'VK';
  if (v.includes('sound')) return 'SC';
  if (v.includes('spot')) return 'SP';
  return 'YT';
}
function extractTrack(t) {
  const id = String(t?.video_id || t?.videoId || t?.id || '').trim();
  const dur = Math.floor(Number(t?.duration_seconds ?? t?.durationSeconds ?? t?.duration ?? 0) || 0);
  const thumb = String(t?.thumbnail_url || t?.thumbnailUrl || t?.thumbnails?.[0]?.url || '').trim();
  return {
    video_id: id,
    title: String(t?.title || 'Без названия').trim(),
    artist: String(t?.artist || '').trim(),
    thumbnail_url: thumb,
    duration_seconds: dur,
    source: String(t?.source || 'youtube').trim(),
  };
}

async function api(path, opts = {}) {
  const headers = Object.assign({ 'Content-Type': 'application/json' }, opts.headers || {});
  if (token) headers['Authorization'] = 'Bearer ' + token;
  const res = await fetch(API + path, Object.assign({}, opts, { headers }));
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

function showLogin() {
  clearInterval(pollTimer);
  $('appView').classList.add('hidden');
  $('loginView').classList.remove('hidden');
  $('vcDot').classList.remove('on');
  $('vcLabel').textContent = 'Не авторизован';
}
function showApp() {
  $('loginView').classList.add('hidden');
  $('appView').classList.remove('hidden');
  $('accountName').textContent = username || 'MusicMatch';
  refreshStatus();
  loadPlaylists();
  loadTrends('youtube');
  clearInterval(pollTimer);
  pollTimer = setInterval(refreshStatus, 4000);
}

$('loginForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  $('loginErr').classList.add('hidden');
  try {
    const data = await api('/auth/login', {
      method: 'POST',
      body: JSON.stringify({ email: $('emailInput').value.trim(), password: $('passInput').value }),
    });
    token = data.access_token || data.token || '';
    username = data.user?.username || data.username || $('emailInput').value.trim();
    if (!token) throw new Error('Сервер не вернул токен');
    localStorage.setItem('mm_act_token', token);
    localStorage.setItem('mm_act_user', username);
    showApp();
  } catch (err) {
    $('loginErr').textContent = err.message || 'Ошибка входа';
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

    const cur = voice.now_playing || voice.current_track || null;
    const curId = cur?.video_id || cur?.videoId || '';
    if (cur) {
      $('npTitle').textContent = cur.title || 'Трек';
      $('npArtist').textContent = cur.artist || '';
      const art = safeHttpUrl(cur.thumbnail_url || cur.thumbnailUrl || '');
      if (art) { $('npArt').src = art; $('npArt').style.display = 'block'; }
      else { $('npArt').style.display = 'none'; }
      $('playToggleBtn').innerHTML = voice.paused ? ICONS.playLg : ICONS.pauseLg;
    } else {
      $('npTitle').textContent = 'Ничего не играет';
      $('npArtist').textContent = inVoice ? 'Выберите трек из поиска или плейлиста' : 'Подключитесь к голосовому каналу';
      $('npArt').style.display = 'none';
      $('playToggleBtn').innerHTML = ICONS.playLg;
    }

    $('loopBtn').classList.toggle('active', Boolean(voice.loop_mode && voice.loop_mode !== 'off' && voice.loop_mode !== 'none'));
    if (typeof voice.volume === 'number' && document.activeElement !== $('volRange')) {
      $('volRange').value = String(voice.volume);
    }

    document.querySelectorAll('.track[data-vid]').forEach((el) => {
      el.classList.toggle('playing', Boolean(curId) && el.dataset.vid === curId);
    });

    $('statusDetails').innerHTML =
      '<div class="k">Бот онлайн</div><div class="v">' + (st?.bot_online ? 'Да' : 'Нет') + '</div>' +
      '<div class="k">Привязка Discord</div><div class="v">' + (st?.linked ? esc(st.discord_username || 'Привязан') : 'Нет (введите /link в Discord)') + '</div>' +
      '<div class="k">Голосовой канал</div><div class="v">' + (inVoice ? esc(voice.channel_name || 'Подключён') : 'Не подключён') + '</div>' +
      '<div class="k">Повтор</div><div class="v">' + esc(voice.loop_mode || 'off') + '</div>' +
      '<div class="k">В очереди</div><div class="v">' + (voice.queue_length || 0) + '</div>';
  } catch (err) {
    if (err.status === 401) showLogin();
  }
}

async function searchOrResolve(q, limit = 15) {
  const trimmed = (q || '').trim();
  if (!trimmed) return [];
  if (isUrl(trimmed)) {
    // VK URL -> backend resolver
    if (/vk\.com|vkvideo\.ru|vk\.ru/i.test(trimmed)) {
      const data = await api('/music/vk/resolve?url=' + encodeURIComponent(trimmed) + '&limit=' + Math.min(25, limit));
      return Array.isArray(data) ? data : (data?.tracks || []);
    }
    // YouTube / Spotify / SoundCloud URL -> Cloudflare same-origin resolver (zero CORS)
    const r = await fetch('/activity/resolve?url=' + encodeURIComponent(trimmed));
    const resolved = await r.json().catch(() => null);
    if (!r.ok) throw new Error(resolved?.detail || 'Не удалось распознать ссылку');
    if (Array.isArray(resolved?.tracks) && resolved.tracks.length) {
      return resolved.tracks;
    }
    if (resolved?.query) {
      const data = await api('/music/search?q=' + encodeURIComponent(resolved.query) + '&limit=' + limit);
      return Array.isArray(data) ? data : (data?.tracks || data?.results || []);
    }
    return [];
  }
  const data = await api('/music/search?q=' + encodeURIComponent(trimmed) + '&limit=' + limit);
  return Array.isArray(data) ? data : (data?.tracks || data?.results || []);
}

async function sendControl(action, value) {
  try {
    const payload = { action };
    if (value !== undefined && value !== null) payload.value = String(value);
    await api('/discord/control', { method: 'POST', body: JSON.stringify(payload) });
    setTimeout(refreshStatus, 450);
  } catch (err) {
    toast('Ошибка: ' + err.message, true);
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
  volDeb = setTimeout(() => sendControl('volume', String(e.target.value)), 220);
});

async function playInDiscord(rawTrack, playNow = true) {
  const track = extractTrack(rawTrack);
  if (!track.video_id) {
    toast('Не удалось определить ID трека', true);
    return;
  }
  try {
    await api('/discord/play', {
      method: 'POST',
      body: JSON.stringify(Object.assign({}, track, { play_now: playNow })),
    });
    toast((playNow ? 'Включено: ' : 'В очередь: ') + track.title);
    setTimeout(refreshStatus, 650);
  } catch (err) {
    toast('Ошибка: ' + err.message, true);
  }
}

function renderTrackList(container, tracks, opts = {}) {
  if (!tracks?.length) {
    container.innerHTML = '<div class="empty">Ничего не найдено</div>';
    return;
  }
  const curId = lastStatus?.voice?.now_playing?.video_id || '';
  container.innerHTML = '';
  tracks.forEach((raw) => {
    const t = extractTrack(raw);
    const row = document.createElement('div');
    row.className = 'track' + (curId && t.video_id === curId ? ' playing' : '');
    row.dataset.vid = t.video_id;

    const safeThumb = safeHttpUrl(t.thumbnail_url);
    const artHtml = safeThumb
      ? '<img class="art" src="' + esc(safeThumb) + '" loading="lazy" />'
      : ICONS.note;

    row.innerHTML =
      '<div class="art-wrap">' + artHtml + '</div>' +
      '<div class="meta"><div class="title">' + esc(t.title) + '</div><div class="sub">' + esc(t.artist) + '</div></div>' +
      '<span class="src-badge">' + esc(srcLabel(t.source)) + '</span>' +
      '<div class="dur">' + fmtDur(t.duration_seconds) + '</div>';

    const actions = document.createElement('div');
    actions.className = 't-actions';

    if (opts.onPick) {
      const b = document.createElement('button');
      b.className = 'btn primary sm';
      b.textContent = opts.pickLabel || 'Добавить';
      b.onclick = () => opts.onPick(raw);
      actions.appendChild(b);
    } else {
      const p = document.createElement('button');
      p.className = 't-btn play';
      p.title = 'Играть сейчас';
      p.innerHTML = ICONS.play;
      p.onclick = () => playInDiscord(raw, true);

      const q = document.createElement('button');
      q.className = 't-btn';
      q.title = 'Добавить в очередь';
      q.innerHTML = ICONS.plus;
      q.onclick = () => playInDiscord(raw, false);

      actions.append(p, q);
      if (opts.onRemove) {
        const rm = document.createElement('button');
        rm.className = 't-btn danger';
        rm.title = 'Удалить из плейлиста';
        rm.innerHTML = ICONS.trash;
        rm.onclick = () => opts.onRemove(raw);
        actions.appendChild(rm);
      }
    }
    row.appendChild(actions);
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
    const list = await searchOrResolve(q, 15);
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
    $('plGrid').innerHTML = '<div class="empty" style="grid-column:1/-1;">Плейлистов пока нет. Нажмите «Новый».</div>';
    return;
  }
  $('plGrid').innerHTML = '';
  playlists.forEach((pl) => {
    const c = document.createElement('div');
    c.className = 'pl-card';
    const color = safeHexColor(pl.cover_color || pl.coverColor);
    const cnt = pl.track_count ?? pl.tracks?.length ?? 0;
    c.innerHTML =
      '<div class="pl-cover">' + ICONS.note + '</div>' +
      '<div class="title">' + esc(pl.name) + '</div>' +
      '<div class="sub">' + cnt + ' треков</div>';
    const cov = c.querySelector('.pl-cover');
    if (cov) cov.style.backgroundColor = color;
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
      const tr = extractTrack(t);
      try {
        const updated = await api('/playlists/' + encodeURIComponent(pl.id) + '/tracks/' + encodeURIComponent(tr.video_id), { method: 'DELETE' });
        activePlaylist = updated;
        renderTrackList($('plTracks'), updated.tracks || [], { onRemove: handleRemove });
        toast('Удалено из плейлиста');
      } catch (err) { toast('Ошибка: ' + err.message, true); }
    };
    renderTrackList($('plTracks'), pl.tracks || [], { onRemove: handleRemove });
  } catch (err) { toast('Ошибка: ' + err.message, true); }
}

$('plBackBtn').addEventListener('click', () => {
  $('plDetailView').classList.add('hidden');
  $('plListView').classList.remove('hidden');
  loadPlaylists();
});
$('showCreatePlBtn').addEventListener('click', () => {
  $('importPlForm').classList.add('hidden');
  $('createPlForm').classList.toggle('hidden');
});
$('cancelCreatePlBtn').addEventListener('click', () => $('createPlForm').classList.add('hidden'));
$('showImportPlBtn').addEventListener('click', () => {
  $('createPlForm').classList.add('hidden');
  $('importPlForm').classList.toggle('hidden');
});
$('cancelImportPlBtn').addEventListener('click', () => $('importPlForm').classList.add('hidden'));
$('importPlForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  const url = $('plImportUrlInput').value.trim();
  const name = $('plImportNameInput').value.trim();
  if (!url) return;
  const btn = $('submitImportPlBtn');
  btn.disabled = true;
  btn.textContent = 'Импортируем…';
  try {
    const created = await api('/playlists/import', {
      method: 'POST',
      body: JSON.stringify({ url, name, cover_color: '#5E5CE6', max_tracks: 1000 }),
    });
    $('plImportUrlInput').value = '';
    $('plImportNameInput').value = '';
    $('importPlForm').classList.add('hidden');
    const imp = created.imported_count || created.track_count || 0;
    const tot = created.total_source || created.total_found || imp;
    toast(tot > imp ? 'Перенесено ' + imp + ' из ' + tot : 'Перенесено ' + imp + ' треков (1 в 1)');
    openPlaylist(created.id);
  } catch (err) {
    toast('Ошибка импорта: ' + err.message, true);
  } finally {
    btn.disabled = false;
    btn.textContent = 'Перенести плейлист';
  }
});
$('createPlForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  try {
    const created = await api('/playlists', {
      method: 'POST',
      body: JSON.stringify({ name: $('plNameInput').value.trim(), description: $('plDescInput').value.trim(), cover_color: '#5E5CE6' }),
    });
    $('plNameInput').value = ''; $('plDescInput').value = '';
    $('createPlForm').classList.add('hidden');
    toast('Плейлист создан');
    openPlaylist(created.id);
  } catch (err) { toast('Ошибка: ' + err.message, true); }
});
$('plPlayAllBtn').addEventListener('click', async () => {
  if (!activePlaylist) return;
  const tracks = (activePlaylist.tracks || []).map(extractTrack).filter((t) => t.video_id);
  if (!tracks.length) {
    toast('Плейлист пуст — сначала добавьте треки', true);
    return;
  }
  try {
    await api('/discord/play-playlist', {
      method: 'POST',
      body: JSON.stringify({ name: activePlaylist.name || 'Плейлист', tracks }),
    });
    toast('Плейлист запущен в Discord');
    setTimeout(refreshStatus, 700);
  } catch (err) { toast('Ошибка: ' + err.message, true); }
});
$('plDeleteBtn').addEventListener('click', async () => {
  if (!activePlaylist || !confirm('Удалить плейлист «' + activePlaylist.name + '»?')) return;
  try {
    await api('/playlists/' + encodeURIComponent(activePlaylist.id), { method: 'DELETE' });
    toast('Плейлист удалён');
    $('plDetailView').classList.add('hidden');
    $('plListView').classList.remove('hidden');
    loadPlaylists();
  } catch (err) { toast('Ошибка: ' + err.message, true); }
});
$('plAddForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  if (!activePlaylist) return;
  const q = $('plAddInput').value.trim();
  if (!q) return;
  $('plAddResults').innerHTML = '<div class="empty">Ищем…</div>';
  try {
    const list = await searchOrResolve(q, 8);
    if (isUrl(q) && list.length === 1) {
      await addTrackToActive(list[0]);
      $('plAddInput').value = '';
      $('plAddResults').innerHTML = '';
      return;
    }
    if (isUrl(q) && list.length > 1) {
      renderTrackList($('plAddResults'), list, {
        pickLabel: 'В плейлист',
        onPick: async (t) => {
          await addTrackToActive(t);
          $('plAddResults').innerHTML = '';
          $('plAddInput').value = '';
        },
      });
      return;
    }
    renderTrackList($('plAddResults'), list, {
      pickLabel: 'В плейлист',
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
async function addTrackToActive(raw) {
  if (!activePlaylist) return;
  const t = extractTrack(raw);
  if (!t.video_id) {
    toast('Не удалось определить ID трека', true);
    return;
  }
  try {
    const updated = await api('/playlists/' + encodeURIComponent(activePlaylist.id) + '/tracks', {
      method: 'POST',
      body: JSON.stringify({
        track: {
          id: t.video_id,
          videoId: t.video_id,
          title: t.title,
          artist: t.artist,
          duration_seconds: t.duration_seconds,
          thumbnailUrl: t.thumbnail_url,
          source: t.source,
        },
      }),
    });
    activePlaylist = updated;
    const handleRemove = async (x) => {
      const tr = extractTrack(x);
      try {
        const up = await api('/playlists/' + encodeURIComponent(updated.id) + '/tracks/' + encodeURIComponent(tr.video_id), { method: 'DELETE' });
        activePlaylist = up;
        renderTrackList($('plTracks'), up.tracks || [], { onRemove: handleRemove });
        toast('Удалено из плейлиста');
      } catch (err) { toast('Ошибка: ' + err.message, true); }
    };
    renderTrackList($('plTracks'), updated.tracks || [], { onRemove: handleRemove });
    toast('Добавлено: ' + t.title);
  } catch (err) { toast('Ошибка: ' + err.message, true); }
}

// One-time magic login from /menu link (#auth=TOKEN)
async function boot() {
  const hash = location.hash || '';
  const m = hash.match(/auth=([A-Za-z0-9_-]{16,128})/);
  if (m && m[1]) {
    const code = m[1];
    try { history.replaceState(null, '', location.pathname + location.search); } catch {}
    try {
      const data = await api('/discord/activity-exchange', {
        method: 'POST',
        body: JSON.stringify({ token: code }),
      });
      token = data.access_token || data.token || '';
      username = data.user?.username || data.username || 'MusicMatch';
      if (token) {
        localStorage.setItem('mm_act_token', token);
        localStorage.setItem('mm_act_user', username);
        showApp();
        return;
      }
    } catch (err) {
      toast('Ссылка устарела — войдите вручную', true);
    }
  }
  if (token) showApp(); else showLogin();
}
boot();
</script>
</body>
</html>`;
