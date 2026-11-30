# msp

Profils Mullvad par fenêtre. Windows et WSL sortent en direct, seules les fenêtres choisies passent par Mullvad (ou l'inverse). Tailscale reste joignable.

```
msp terminal strict      # terminal WSL : tout passe par Mullvad ou rien ne sort
msp navigateur proxy     # navigateur isolé via Mullvad
msp run direct           # Claude hors VPN
```

Windows 10/11 et Linux. Sans droits admin sous Windows.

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

Panneau noir collé à la fenêtre de l'appli Mullvad quand elle est ouverte. Icône `msp` dans la zone de notification sinon. Lancé au démarrage de la session.

Il affiche l'état de l'appli, du proxy et du tunnel, ouvre terminal, Claude ou navigateur dans chaque profil, et gère les exclusions de l'appli.

## Commandes

```
msp run  <profil> [-- programme]        session (défaut : claude ; tunnel : shell)
msp exec <profil> -- commande           commande ponctuelle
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

`%APPDATA%\msp\reglages.conf` : relais, distro WSL, navigateur, ports, `tailscale = on`.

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
