#!/bin/sh
# Installe msp dans ~/.local/bin (sans root).
set -e
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$HOME/.local/bin"
install -m 755 "$dir/msp" "$HOME/.local/bin/msp"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "[msp] ajoutez ~/.local/bin a votre PATH";; esac
echo "[msp] installe. Essayez : msp status"
