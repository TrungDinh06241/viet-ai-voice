@echo off
chcp 65001 >nul
cd /d "%~dp0"

echo ========================================================
echo   VietAI Voice Changer - Doi Giong AI Nam/Nu Tieng Viet
echo ========================================================
echo.

python -c "import fastapi, uvicorn, edge_tts, speech_recognition, qrcode, cryptography, PIL" 2>nul
if errorlevel 1 (
    echo Dang cai dat cac thu vien Python con thieu...
    python -m pip install -r requirements.txt
    if errorlevel 1 (
        echo [LOI] Khong cai duoc thu vien. Hay kiem tra Python va ket noi mang.
        pause
        exit /b 1
    )
)

echo Dang mo trinh duyet tai http://localhost:8088 ...
start "" "http://localhost:8088"
python server.py
pause
