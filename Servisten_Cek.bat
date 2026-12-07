@echo off
rem Faturalari web servisinden (ICE / Teknobit) saati beklemeden hemen ceker ve tabloya yazar.
rem Sadece kontrol icin (SQL'e yazmadan): Servisten_Cek.bat -Deneme
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0FaturaAktarim.ps1" -ServisSimdi %*
echo.
pause
