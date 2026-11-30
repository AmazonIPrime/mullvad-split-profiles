#!/bin/sh
# Installe ou met a jour msp pour l'utilisateur courant (Linux, sans root).
#
#   En une ligne :  curl -fsSL https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.sh | sh
#   Depuis le depot : sh install.sh
#
# Variable optionnelle : MSP_REF (branche ou tag a installer, defaut : main).
set -eu

ref="${MSP_REF:-main}"
raw="https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/$ref"
bin="$HOME/.local/bin"
here=""
case "$0" in
    */install.sh|install.sh) d=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd); [ -f "$d/linux/msp" ] && here="$d" ;;
esac

fetch() {   # fetch <chemin dans le depot> <destination>
    if [ -n "$here" ]; then cp "$here/$1" "$2"
    elif command -v curl >/dev/null 2>&1; then curl -fsSL "$raw/$1" -o "$2"
    elif command -v wget >/dev/null 2>&1; then wget -qO "$2" "$raw/$1"
    else echo "[msp] ERREUR : curl ou wget requis" >&2; exit 1; fi
}

mkdir -p "$bin"
fetch linux/msp "$bin/msp"
chmod 755 "$bin/msp"
mkdir -p "$HOME/.local/share/msp"
fetch linux/msp_mcp.py "$HOME/.local/share/msp/msp_mcp.py"

if [ -d "$HOME/.claude" ]; then
    mkdir -p "$HOME/.claude/skills/msp"
    fetch claude/skills/msp/SKILL.md "$HOME/.claude/skills/msp/SKILL.md"
    echo "[msp] skill Claude Code installe : ~/.claude/skills/msp"
fi

case ":$PATH:" in *":$bin:"*) ;; *) echo "[msp] ajoutez $bin a votre PATH (ex. dans ~/.bashrc : export PATH=\"\$HOME/.local/bin:\$PATH\")";; esac
command -v mullvad >/dev/null 2>&1 || echo "[msp] ATTENTION : Mullvad VPN n'est pas installe (https://mullvad.net/download)."
echo "[msp] installe ($ref). Essayez : msp status    Serveur MCP : msp mcp config    Desinstaller : msp desinstaller"
