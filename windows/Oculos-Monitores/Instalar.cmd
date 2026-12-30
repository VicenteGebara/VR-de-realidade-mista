@echo off
rem Instala o ajudante para este usuario do Windows. Nao precisa de administrador.
set "D=%LOCALAPPDATA%\OculosMonitores"
if not exist "%~dp0Oculos-Monitores.ps1" (
  echo Extraia o arquivo .zip inteiro antes de abrir este.
  pause
  exit /b 1
)
if not exist "%D%" mkdir "%D%"
copy /y "%~dp0Oculos-Monitores.ps1" "%D%\" >nul
set "C=powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File \"%D%\Oculos-Monitores.ps1\""
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v OculosMonitores /t REG_SZ /d "%C%" /f >nul || goto erro
start "" powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%D%\Oculos-Monitores.ps1"
echo.
echo Pronto. O ajudante esta ligado e comeca sozinho com o Windows.
echo No Oculos, use os botoes de tela com + e com - na barra da janela do computador.
pause
exit /b 0
:erro
echo Nao consegui instalar.
pause
exit /b 1
