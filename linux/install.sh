#!/bin/sh
# Installe msp dans ~/.local/bin et le skill Claude Code (sans root).
set -e
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$HOME/.local/bin" "$HOME/.claude/skills/msp"
install -m 755 "$dir/msp" "$HOME/.local/bin/msp"
install -m 644 "$dir/../claude/skills/msp/SKILL.md" "$HOME/.claude/skills/msp/SKILL.md"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "[msp] ajoutez ~/.local/bin a votre PATH";; esac
echo "[msp] installe (skill Claude Code dans ~/.claude/skills/msp). Essayez : msp status"
