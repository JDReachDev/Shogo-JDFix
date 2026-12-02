@echo off
title Shogo-JDFix - Install
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0files\install.ps1" %*
