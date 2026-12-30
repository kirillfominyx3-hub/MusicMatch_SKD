# Папка `mobile_features/`

Изолированная папка для разработки новых **Android/мобильных фич** MusicMatch с помощью любого другого ИИ (например, браузерного).

## Как дать задачу новому ИИ
Скопируй ему файл [`AI_INSTRUCTIONS.md`](./AI_INSTRUCTIONS.md) и напиши:

> «Ты делаешь новую мобильную фичу для MusicMatch. Прочитай `mobile_features/AI_INSTRUCTIONS.md` и строго следуй ему. Создавай код в новой подпапке `mobile_features/<название_фичи>/`, зарегистрируй экспорт в `mobile_features/index.dart` и дай короткую инструкцию, куда добавить 1–2 строки подключения в `lib/`.»

## Как подключить готовую фичу к основному приложению
1. Убедись, что фича экспортируется в [`index.dart`](./index.dart).
2. Подключи её там, где нужно (маршрут в `lib/core/router/app_router.dart`, кнопка в настройках или меню трека).
3. Проверь: `flutter analyze mobile_features/` → **0 ошибок**.
4. Для выпуска APK обнови версию в `pubspec.yaml` и `kAppVersion` в `lib/core/services/app_update_service.dart`, затем запушь тег `v*`.
