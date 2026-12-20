@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo Запуск авто-деплоя MusicMatch (проверка GitHub каждые 45 сек)...
node scripts\auto_deploy.mjs %*
pause
