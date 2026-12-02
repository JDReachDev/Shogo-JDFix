@echo off
title Shogo-JDFpsFix - Uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0files\uninstall.ps1" %*
