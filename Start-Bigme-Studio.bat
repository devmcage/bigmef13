@echo off
setlocal
title Bigme Studio
cd /d "%~dp0"

where node >nul 2>nul
if errorlevel 1 (
  echo Node.js is required to start Bigme Studio.
  echo Install Node.js from https://nodejs.org and then double-click this file again.
  pause
  exit /b 1
)

if not exist "build\web\index.html" (
  echo The web app build is missing from build\web.
  echo See WEB_TESTING.md for build instructions.
  pause
  exit /b 1
)

echo Starting Bigme Studio. Your browser will open when the app is ready.
echo Keep this window open while using the app. Press Ctrl+C to stop it.
echo.
node "tool\serve.mjs" --open-browser
if errorlevel 1 (
  echo.
  echo Bigme Studio could not start. See the message above.
  pause
  exit /b 1
)
