@echo off
cd /d "%~dp0"
echo Stopping Sure local containers (your database and files stay safe)...
docker compose -f compose.local.yml stop
echo Done.
pause
