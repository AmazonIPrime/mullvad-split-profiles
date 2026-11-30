# msp

Profils Mullvad par session. Une session passe par le VPN, une autre sort en direct, sur le même poste.

```
msp run vpn       # dans le tunnel
msp run direct    # hors tunnel
```

Windows 10/11 et Linux. Sans droits admin.

## Installation

Windows :
```powershell
irm https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.ps1 | iex
```

Linux :
```sh
curl -fsSL https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.sh | sh
```

Prérequis : [Mullvad VPN](https://mullvad.net/download).

## Commandes

```
msp run  <profil> [--connecter] [-- programme args]   session (défaut : claude)
msp exec <profil> [--connecter] -- commande args      commande ponctuelle
msp check [profil]        IP de sortie de chaque profil
msp status                état Mullvad, profil courant, fuites
msp list | config         profils
msp nettoyer [--oui]      Windows : retire les exclusions globales
msp supprimer <profil>    Windows : retire les copies d'un profil
msp maj | desinstaller | version
```

```
msp exec direct -- git push
msp exec vpn -- curl https://cible
```

## Profils

`%APPDATA%\msp\profils.conf` ou `~/.config/msp/profils.conf` :

```
vpn = vpn
direct = direct
travail = direct
```

`vpn` : refuse de lancer si Mullvad est coupé ou si la sortie réelle n'est pas Mullvad.
`direct` : le programme et ses enfants sortent hors tunnel.

Variables posées : `MSP_PROFIL`, `MSP_MODE`. `MSP_QUIET=1` coupe les messages `[msp]` (sur stderr).

## Fonctionnement

Windows : Mullvad exclut par chemin d'exécutable. msp donne à chaque profil sa propre copie de l'exe (lien dur si possible) et n'exclut que celle du profil `direct`. `exec` passe par un `cmd.exe` propre au profil.

Linux : `direct` passe par `mullvad-exclude`.

Les processus enfants héritent du profil. Depuis une session `direct`, impossible de revenir dans le tunnel : msp refuse.

## Claude Code

L'installation ajoute le skill `~/.claude/skills/msp`. Claude sait dans quel profil il tourne et peut lancer une commande dans l'autre (`msp exec`).

## Limites

- Windows, `run` : `.exe` autonome ou lanceur npm. Sinon `exec`.
- Un programme exclu dans l'appli Mullvad fuit depuis tous les profils : `msp status` le signale.
- Les services système (Docker, Tailscale) ne suivent pas la session.
- Pas de coupure si le tunnel tombe après le lancement (utiliser le lockdown de Mullvad).
- macOS non pris en charge.

Testé : Mullvad 2025.14 (Windows 11), 2026.5 (Kali, cgroup v2).

## Licence

MIT
