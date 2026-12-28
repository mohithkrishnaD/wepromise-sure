@echo off
cd /d "%~dp0"
echo Creating local backup in .\backups\ ...
docker compose -f compose.local.yml run --rm backup create
if errorlevel 1 (
    echo Backup failed. Make sure Docker Desktop and the database are running.
) else (
    echo Backup completed in .\backups\
)
pause
