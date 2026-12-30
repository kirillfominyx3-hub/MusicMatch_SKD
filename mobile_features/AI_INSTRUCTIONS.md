# Инструкции для нового ИИ (папка `mobile_features/`)

Ты работаешь над **мобильными фичами (Android / Flutter)** для проекта **MusicMatch**.
Вся новая функциональность создаётся **изолированно внутри папки `mobile_features/`**, а затем аккуратно подключается к основному приложению (`lib/`) одной строкой импорта/маршрута или через `mobile_features/index.dart`.

---

## 1. Общая информация о проекте

- **Репозиторий:** `https://github.com/kirillfominyx3-hub/MusicMatch_SKD.git` (ветка `main`).
- **Локальная папка:** `D:\MusicMatch-main` (Windows PowerShell 5.1 — используй `;`, не `&&`).
- **Текущая версия приложения:** `1.2.7+10` (`pubspec.yaml` и `kAppVersion` в `lib/core/services/app_update_service.dart` **всегда должны совпадать**).
- **Стек:**
  - Frontend (Android + Web): **Flutter `3.50.4` / Dart `3.14.4`**, `flutter_riverpod` (`StateNotifierProvider`), `go_router`, `hive_flutter`, `dio`, `just_audio`, `just_audio_background`, `cached_network_image`, `path_provider`, `file_picker`, `archive`.
  - Backend: **Go** (`backend_go/`), SQLite (`/app/data/musicmatch.db`), `yt-dlp[default,curl-cffi,deno]`, `bgutil-pot v0.8.1`, **Backblaze B2 Private** (`musicmatch-audio`, S3 API, SigV4 presigned `302`).
  - Hosting: **Railway** (`musicmatch-api`, `rootDirectory: "/backend_go"`, `dockerfilePath: "Dockerfile"`), **Cloudflare Worker** (`worker.js` → `https://musicmatch.bond/api`).
- **Подпись Android APK:** **постоянный релизный ключ уже настроен** через 4 GitHub Secrets (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `ANDROID_STORE_PASSWORD`).
  - Релизы собираются автоматически при пуше тега `v*` через `.github/workflows/release.yml` (только Android, iOS отключён).
  - Новые версии обновляются **поверх старых** без конфликта пакета.

---

## 2. Как работать с папкой `mobile_features/`

1. **Каждая новая фича — отдельная подпапка**, например:
   ```
   mobile_features/
   ├── AI_INSTRUCTIONS.md        # этот файл
   ├── README.md                 # краткая памятка пользователю
   ├── index.dart                # единая точка экспорта всех готовых фич
   ├── _template/
   │   └── feature_template.dart # шаблон новой фичи
   └── <feature_name>/
       ├── <feature_name>_provider.dart
       ├── <feature_name>_screen.dart (или _sheet.dart / _widget.dart)
       └── <feature_name>_io.dart / _stub.dart (если нужен dart:io)
   ```
2. **Не ломай Web-сборку (`deploy-web.yml`).**
   - Если фича использует `dart:io`, `File`, `Directory` или `path_provider` — обязательно делай условный импорт:
     ```dart
     import '<name>_stub.dart' if (dart.library.io) '<name>_io.dart' as io;
     ```
   - Либо оборачивай Android-only UI в `if (!kIsWeb)`.
3. **Подключение к основному проекту:**
   - Экспортируй экран/виджет/провайдер из `mobile_features/index.dart`.
   - Показывай пользователю **минимальный diff** для подключения (1–3 строки в нужном экране: `lib/features/player/presentation/...`, `lib/features/playlists/...`, `lib/features/profile/presentation/widgets/profile_settings_page.dart` или `lib/core/router/app_router.dart`).
   - **Не переписывай** существующие файлы `lib/` целиком, если можно сделать точечную вставку.

---

## 3. Дизайн и UX правила MusicMatch

- **Стиль:** чистая тёмная монохромная тема (`#0A0A0D` фон, `#141419` карточки, `#FFFFFF` / `Colors.white70` / `Colors.white54` текст, без дешёвого неона и кислотных цветных пятен на фоне плеера).
- **Обложки треков (`CachedNetworkImage`):**
  - **ВСЕГДА** указывай только `memCacheWidth` (например, `120` для `40px`, `162` для `54px`, `320` для больших карточек).
  - **НИКОГДА** не указывай `memCacheHeight` — это растягивает 16:9 / 4:3 обложки YouTube в искажённый квадрат.
- **Производительность на Android:**
  - **НЕ используй `BackdropFilter` / `ImageFilter.blur`** внутри списков, тостов и анимированных элементов (на Android вызывает GPU `saveLayer` фризы).
  - Используй `RepaintBoundary` для сложных виджетов и `ListView.builder` для длинных списков.
  - Тосты показывай через `AppToast.show/success/error/info(context, '...')`.
- **Локальное хранилище:**
  - Для настроек/индексов используй уже открытый Hive-бокс `Hive.box('user_prefs')` (всегда проверяй `Hive.isBoxOpen('user_prefs')`).
  - Для локальных файлов используй `getApplicationDocumentsDirectory()`.

---

## 4. Уже готовые мобильные сервисы (можно переиспользовать!)

| Что | Файл | Что умеет |
|---|---|---|
| Оффлайн-кэш аудио (MVP + LRU) | `lib/core/services/offline_cache_service.dart` | `offlineCacheProvider`: `saveTrack`, `removeTrack`, `savePlaylist`, `clearAll`, `setLimitMB` (512 МБ / 1 / 2 / 5 ГБ), авто-воспроизведение с диска в `player_provider.dart` |
| Локальная музыка с телефона | `lib/features/local_music/local_tracks_provider.dart` | `localTracksProvider`: мультивыбор (`FileType.any` + фильтр расширений), потоковый импорт **`.zip`-архивов** (`archive_io.dart`) |
| Плеер | `lib/features/player/presentation/player_provider.dart` | `playerProvider` (`play`, `playShuffled`, `queue`, `currentTrack`, `isPlaying`) |
| Плейлисты | `lib/features/playlists/presentation/playlists_provider.dart` | `playlistsProvider`, лайки `likedTracksProvider` |
| Настройки | `lib/features/profile/presentation/widgets/profile_settings_page.dart` | Секция «Оффлайн и скачанное», лимит памяти, автообновление |
| Обновление приложения | `lib/core/services/app_update_service.dart` | `kAppVersion`, проверка `/api/app/version` (кэш 5 минут) |
| Модели | `lib/core/domain/track.dart` | Модель `Track` (`id`, `youtubeId`, `title`, `artist`, `thumbnailUrl`, `duration`, `source`, `isLocal`, `localPath`) |

---

## 5. Проверка, релизы и запреты

- **Проверка Dart-кода перед коммитом:**
  ```powershell
  flutter analyze mobile_features/
  ```
  *(В новых файлах должно быть `No issues found!`. В старых файлах Flutter 3.47+ выдаёт `info` о `deprecated_member_use` для `package:flutter/material.dart` — это норма, главное `0` ошибок и `0` предупреждений.)*
- **Выпуск нового Android APK:**
  1. Увеличь `version:` в `pubspec.yaml` (например `1.2.8+11`).
  2. Поставь **точно такую же** строку в `kAppVersion` в `lib/core/services/app_update_service.dart`.
  3. Закоммить и запушь коммит + тег: `git tag v1.2.8; git push origin main v1.2.8`.
- **Запреты (строго):**
  - **НЕ трогай и НЕ коммить `README.md`** (если пользователь не просил).
  - **НЕ запускай `railway up`** на `musicmatch-api` — деплой идёт только через `git push origin main`.
  - **НЕ печатай, НЕ логируй и НЕ коммить секреты** (`.jks`, пароли, `YOUTUBE_COOKIES`, `ADMIN_ACCESS_KEY`, `JWT_SECRET`, `S3_*`).
  - **НЕ включай** `PROXY_HARVESTER_ENABLED` или `S3_PREWARM_ENABLED` на Railway.
  - **НЕ включай R8 minify** в `android/app/build.gradle.kts` без полной проверки release APK (может сломать `just_audio_background`/`sqflite`).
  - **НЕ загружай fallback `scfb_*`** в Backblaze B2 под оригинальным `videoID`.

---

## 6. Хорошие идеи для следующих мобильных фич

1. **Экран «Скачанное / Оффлайн»** — отдельный список всех сохранённых через `offlineCacheProvider` треков с кнопкой «Играть всё оффлайн» и удалением по одному.
2. **Очередь оффлайн-действий** — сохранять лайки и прослушанные секунды без сети и отправлять на сервер при восстановлении интернета.
3. **Таймер сна** — остановка плеера через `15 / 30 / 45 / 60` минут или в конце текущего трека.
4. **Эквалайзер / скорость воспроизведения** (`0.5x – 2.0x` через `AudioPlayer.setSpeed`).
5. **Кэш текстов песен** в Hive для оффлайн-просмотра.
6. **Скачивание только по Wi‑Fi** для сохранения треков/плейлистов (проверка через connectivity).
