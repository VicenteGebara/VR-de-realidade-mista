@echo off
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v OculosMonitores /f >nul 2>&1
powershell.exe -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*OculosMonitores\Oculos-Monitores.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"
if exist "%LOCALAPPDATA%\OculosMonitores" rmdir /s /q "%LOCALAPPDATA%\OculosMonitores"
echo O ajudante foi retirado. Os monitores virtuais continuam como estao.
pause
