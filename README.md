# msp

Profils Mullvad par fenêtre. Windows et WSL sortent en direct, seules les fenêtres choisies passent par Mullvad (ou l'inverse). Tailscale reste joignable.

```
msp terminal strict -- codex   # agent LLM dans WSL : tout passe par Mullvad ou rien ne sort
msp navigateur proxy           # navigateur isolé via Mullvad
msp run direct                 # shell hors VPN
```

Windows 10/11 et Linux. Sans droits admin sous Windows. Utilisable par n'importe quel agent LLM : ligne de commande, serveur MCP, consignes prêtes ([docs/agents.md](docs/agents.md)).

## Installation

Windows :
```powershell
irm https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.ps1 | iex
```

Linux :
```sh
curl -fsSL https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.sh | sh
```

Prérequis : un compte Mullvad. L'appli Mullvad est facultative pour les modes `proxy` et `tunnel` (sans elle, le numéro de compte est demandé une fois, jamais enregistré).

## Modes

| Mode | Sortie | Garantie |
|---|---|---|
| `direct` | IP réelle | |
| `vpn` | appli Mullvad connectée | refus si l'appli est coupée |
| `proxy` | tunnel msp, SOCKS5 `127.0.0.1:25344`, HTTP `:25345` | navigateur : complet. Terminal : outils qui respectent le proxy |
| `tunnel` | tunnel msp dans un namespace réseau (WSL ou Linux) | tout ou rien, nmap compris |

`proxy` et `tunnel` créent chacun un appareil sur le compte Mullvad (5 au maximum). `msp proxy oublier` / `msp tunnel oublier` le suppriment.

## Panneau (Windows)

Onglet `msp` accroché au bord de la fenêtre Mullvad. Un clic ouvre le panneau collé à côté. Il suit la fenêtre, se réduit et se cache avec elle, ne lui prend pas le focus. Icône `msp` dans la zone de notification pour l'ouvrir seul. Lancé au démarrage de la session.

Le panneau affiche l'appli, le proxy et le tunnel, ouvre dans le profil choisi un terminal, le navigateur ou un agent LLM détecté (Claude Code, Codex, Gemini, Aider, OpenCode, Goose, Copilot, Cursor ; liste réglable par `lanceurs` dans `reglages.conf`), et gère les exclusions de l'appli.

## Commandes

```
msp run  <profil> [-- programme]        session (défaut : shell)
msp exec <profil> -- commande           commande ponctuelle
msp exec <profil> -- --ligne "a && b"   ligne de shell brute
msp mcp [config]                        serveur MCP (stdio)
msp terminal <profil> [-- commande]     nouvelle fenêtre
msp navigateur <profil> [firefox|chrome|edge] [url]
msp proxy  on [relais] | off | status | oublier
msp tunnel on [relais] | off | status | oublier
msp check [profil]                      IP de sortie
msp status | etat
msp ui [seul] | ui demarrage [off]
msp tailscale                           Tailscale hors du tunnel de l'appli
msp list | config | reglages | nettoyer | maj | desinstaller | version
```

Relais : vide = pays de l'IP actuelle, sinon `fr`, `fr-par`, `se-got-wg-001`...

## Profils et réglages

`%APPDATA%\msp\profils.conf` (Linux : `~/.config/msp/profils.conf`) :

```
direct = direct
vpn = vpn
proxy = proxy
strict = tunnel
```

`%APPDATA%\msp\reglages.conf` : relais, distro WSL, navigateur, ports, `tailscale = on`, `lanceurs = Nom=commande ; ...`.

## Tailscale

- Appli Mullvad connectée : `tailscaled.exe`, `tailscale-ipn.exe` et `tailscale.exe` sont exclus de son tunnel.
- `proxy` : `100.64.0.0/10` et `*.ts.net` restent en direct (terminal et navigateur).
- `tunnel` : pas de Tailscale (isolement complet).

## Fonctionnement

- `direct` / `vpn` (Windows) : Mullvad exclut par chemin d'exécutable. Chaque profil reçoit sa copie de l'exe (lien dur), seule celle de `direct` est exclue.
- `proxy` : [wireproxy](https://github.com/windtf/wireproxy) v1.1.3 (empreinte SHA256 vérifiée), clé WireGuard générée localement. Navigateur avec profil séparé, WebRTC et QUIC coupés, DNS par le proxy.
- `tunnel` : interface WireGuard déplacée dans le namespace `msp`, seule route, DNS `10.64.0.1`. Le reste de WSL (Docker compris) n'est pas touché.

## Limites

- `proxy` en terminal : nmap, ping, sockets bruts ne passent pas par le proxy. Utiliser `tunnel`.
- `tunnel` sous Windows : programmes Linux de la distro WSL.
- macOS non pris en charge.

Testé : Windows 11, Mullvad 2025.14, Kali (WSL2 et VM), Mullvad 2026.5.

## Licence

MIT
