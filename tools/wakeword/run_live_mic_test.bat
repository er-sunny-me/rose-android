@echo off
cd /d "%~dp0"
echo Starting Hey Rose Wake Word Live Mic Test (WASAPI)...
".venv\Scripts\python.exe" test_hey_rose.py --threshold 0.35
pause
