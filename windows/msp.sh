#!/bin/sh
# Lanceur pour Git Bash / MSYS (le shell Bash de Claude Code sous Windows).
d=$(cd "$(dirname "$0")" && pwd)
exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$d/msp.ps1")" "$@"
