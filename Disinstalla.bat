@echo off
title Shogo-JDFpsFix - Disinstallazione
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0files\uninstall.ps1" %*
