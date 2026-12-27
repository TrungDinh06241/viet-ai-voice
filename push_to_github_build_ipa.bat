@echo off
chcp 65001 >nul
cd /d "%~dp0"

echo =================================================================
echo   Xuat file VietAIVoice.ipa truc tiep cho iPhone
echo   (ESign / Feather / GBox / Scarlet / KSign / TrollStore)
echo =================================================================
echo.
echo Huong dan nhanh:
echo   1. Vao https://github.com/new tao 1 repo TRONG (de che do Public)
echo   2. Copy link HTTPS (vd: https://github.com/TEN_BAN/viet-ai-voice.git)
echo   3. Dan link do vao ben duoi va nhan Enter.
echo.

set /p REPO_URL="Nhap link GitHub repository cua ban: "
if "%REPO_URL%"=="" (
    echo Ban chua nhap link repo. Huy thao tac.
    pause
    exit /b 1
)

where git >nul 2>nul
if errorlevel 1 (
    echo [LOI] Khong tim thay Git. Hay cai Git tai https://git-scm.com/download/win
    pause
    exit /b 1
)

echo %REPO_URL%> ipa_repo.txt

if not exist ".git" (
    git init
    git branch -M main
)

git add ios-app .github/workflows/build-ipa.yml push_to_github_build_ipa.bat README.md
git commit -m "Build VietAIVoice direct IPA for iPhone signer apps" 2>nul

git remote remove origin 2>nul
git remote add origin "%REPO_URL%"
echo.
echo Dang day code len GitHub (neu co cua so dang nhap GitHub hay xac nhan)...
git push -u origin main

if errorlevel 1 (
    echo.
    echo [LOI] Khong day duoc len GitHub. Kiem tra lai quyen truy cap / dang nhap Git.
    pause
    exit /b 1
)

echo.
echo =================================================================
echo   DA DAY THANH CONG! Dang tu dong cho GitHub Actions xuat file
echo   VietAIVoice.ipa va tai ve may (khoang 3-4 phut)...
echo =================================================================
powershell -NoProfile -Command "$u=((Get-Content ipa_repo.txt -Raw).Trim() -replace '\.git$','').TrimEnd('/'); if ($u -match 'github\.com[:/]([^/]+)/([^/]+)$') { $or=$Matches[1]+'/'+$Matches[2]; $dl='https://github.com/'+$or+'/releases/download/latest-ipa/VietAIVoice.ipa'; Write-Host ('Theo doi build tai: https://github.com/'+$or+'/actions'); New-Item -ItemType Directory -Force -Path 'dist' | Out-Null; for ($i=1; $i -le 24; $i++) { try { Invoke-WebRequest -Uri $dl -OutFile 'dist\VietAIVoice.ipa' -UseBasicParsing -ErrorAction Stop; if ((Get-Item 'dist\VietAIVoice.ipa').Length -gt 50000) { Write-Host ''; Write-Host ('[THANH CONG] Da tai: ' + (Resolve-Path 'dist\VietAIVoice.ipa')); Write-Host ('Link IPA truc tiep: ' + $dl); break } } catch { Write-Host ('['+$i+'/24] Dang cho GitHub macOS bien dich...') }; Start-Sleep -Seconds 15 } }"
if exist "dist\VietAIVoice.ipa" (
    echo.
    echo File VietAIVoice.ipa da san sang trong thu muc dist\
    echo Dang mo http://localhost:8088 de ban quet QR tai thang ve iPhone!
    start "" "http://localhost:8088"
) else (
    echo.
    echo Neu GitHub van dang build, hay mo http://localhost:8088 -> tab App iPhone
    echo roi bam "Kiem tra / Tai .IPA tu GitHub" sau 1-2 phut.
    set ACTIONS_URL=%REPO_URL:.git=%/actions
    start "" "%ACTIONS_URL%"
)
pause
