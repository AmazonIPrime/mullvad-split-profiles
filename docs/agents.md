# msp pour les agents LLM

Trois façons de brancher un agent (Claude Code, Codex, Gemini CLI, Aider, OpenCode, Cursor, Goose, client MCP maison...).

## 1. Lancer l'agent dans un profil

```
msp terminal strict -- codex      # agent installé dans WSL/Linux : tout sort par Mullvad
msp terminal vpn -- gemini        # Windows, via l'appli Mullvad connectée
msp run direct -- aider           # terminal courant, hors VPN
```

Tout ce que l'agent lance hérite de la sortie du profil. Variables posées : `MSP_PROFIL`, `MSP_MODE`.

## 2. Serveur MCP

```
msp mcp config
```

affiche le bloc à coller dans la config MCP du client :

```json
{ "mcpServers": { "msp": { "command": "powershell.exe",
  "args": ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "C:\\...\\msp.ps1", "mcp"] } } }
```

Linux : `{ "command": "/home/.../.local/bin/msp", "args": ["mcp"] }` (python3 requis).

| Outil | Effet |
|---|---|
| `msp_etat` | appli Mullvad, proxy, tunnel, profils |
| `msp_check` | IP de sortie de chaque profil |
| `msp_exec` | `{profil, commande, delai}` : exécute, renvoie sortie et code |
| `msp_proxy` | `{action: on/off}` (Windows) |
| `msp_tunnel` | `{action: on/off}` |

Non exposé : connexion de l'appli, exclusions, suppression d'appareils. Jamais d'invite : si le numéro de compte manque, l'outil renvoie une erreur.

## 3. Ligne de commande

```
msp exec <profil> -- commande args
msp exec <profil> -- --ligne "cmd1 && cmd2"
msp etat                                     # JSON
```

`MSP_QUIET=1` coupe les messages `[msp]`. stdin, stdout et code de sortie transmis.

## Consignes à donner à l'agent

À coller dans `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.cursorrules` ou le prompt système :

```
Sortie réseau : outil msp (profils Mullvad).
- Profil courant : variables MSP_PROFIL / MSP_MODE. Sorties réelles : msp check.
- Cible à ne pas toucher depuis l'IP réelle : msp exec strict -- <commande>.
- Service qui bloque les VPN, SSH, liste blanche : msp exec direct -- <commande>.
- 403, timeout ou captcha inattendu : msp check avant tout.
- msp refuse : ne pas relancer sans msp, le signaler.
- Sans accord : pas de mullvad connect/disconnect, split-tunnel, msp nettoyer, oublier.
- Ne jamais afficher ni transmettre le numéro de compte Mullvad.
```
