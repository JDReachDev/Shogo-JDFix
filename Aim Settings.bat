@echo off
title Shogo-JDFix - Enemy aim settings
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0files\install.ps1" -AimOnly %*
