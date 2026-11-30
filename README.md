# msp : profils Mullvad par session

Deux sessions du même programme sur le même poste, l'une dans le tunnel Mullvad, l'autre en direct.

Exemple typique : deux sessions Claude Code ouvertes en même temps. La première doit passer par Mullvad, la seconde doit sortir avec l'IP normale pour joindre un service de travail (GitLab interne, VPN d'entreprise, API qui bloque les IP de VPN...).

```
msp run vpn       # session dans le tunnel
msp run direct    # session hors tunnel
```

Fonctionne sous **Windows 10/11** (PowerShell 5.1+) et **Linux** (bash, cgroup v2). Aucun droit administrateur requis. Testé avec Mullvad 2025.14 (Windows) et 2026.5 (Linux).

## Le problème

Le split tunneling de Mullvad ne fonctionne pas pareil selon le système :

| | Ce que Mullvad exclut | Conséquence |
|---|---|---|
| Windows | un **chemin d'exécutable** (`C:\...\claude.exe`) | toutes les sessions du même programme sont exclues, ou aucune |
| Linux | un **processus** lancé via `mullvad-exclude` | possible par session, mais rien n'empêche une session « vpn » de partir en direct si Mullvad est coupé |

## Ce que fait msp

**Windows.** Chaque profil reçoit sa propre copie de l'exécutable dans `%LOCALAPPDATA%\msp\profils\<profil>\` (lien dur quand c'est possible, sinon copie). Seule la copie du profil `direct` est ajoutée aux exclusions Mullvad. Les processus enfants (git, bash, curl...) suivent le profil de leur parent. Quand le programme est mis à jour, msp refait la copie au lancement suivant sans toucher aux sessions déjà ouvertes.

**Linux.** Le profil `direct` lance la commande via `mullvad-exclude`. Le profil `vpn` la lance normalement.

**Les deux.** Le profil `vpn` **refuse de lancer** si Mullvad n'est pas connecté (ou se connecte d'abord avec `--connecter`). Sous Windows il signale aussi les programmes exclus du tunnel pour tout le poste (par exemple `node.exe` ou `python.exe`), qui fuiraient même depuis la session vpn. Sous Linux il refuse si le terminal courant est lui-même exclu.

## Installation

Prérequis : [Mullvad VPN](https://mullvad.net/download) installé et connecté à un compte.

**Windows** (PowerShell) :

```powershell
irm https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.ps1 | iex
```

**Linux** :

```sh
curl -fsSL https://raw.githubusercontent.com/AmazonIPrime/mullvad-split-profiles/main/install.sh | sh
```

Rien n'est installé en dehors du compte utilisateur : le script va dans `%LOCALAPPDATA%\mspin` (Windows, ajouté au PATH) ou `~/.local/bin` (Linux). Si Claude Code est présent, le skill `msp` est ajouté dans `~/.claude/skills/msp`.

Depuis un clone du dépôt : `powershell -ExecutionPolicy Bypass -File install.ps1` ou `sh install.sh`.

Pour installer une version précise : `MSP_REF=v1.0.0` avant la commande (par exemple `$env:MSP_REF='v1.0.0'` sous PowerShell).

Mettre à jour : `msp maj`. Désinstaller : `msp desinstaller` (retire les exclusions posées par msp, les copies, le PATH, le skill et les profils ; Mullvad lui-même n'est pas touché).

## Utilisation

```
msp run  <profil> [--connecter] [-- programme args...]   session longue (défaut : claude)
msp exec <profil> [--connecter] -- commande args...      commande ponctuelle (git, curl, python...)
msp check [profil]      IP de sortie vue depuis le profil
msp status              état Mullvad, profils, exclusions qui fuient
msp list                profils définis
msp config              édite le fichier des profils
msp nettoyer [--oui]    (Windows) retire les exclusions hors msp (confirmation sauf --oui)
msp supprimer <profil>  (Windows) retire les copies et exclusions d'un profil
msp maj                 met à jour depuis GitHub
msp desinstaller        retire msp et tout ce qu'il a posé
msp version
```

Exemples :

```
msp run vpn --connecter              # connecte Mullvad si besoin, puis lance claude
msp run direct -- claude --resume    # arguments passés à claude
msp exec direct -- git push          # une seule commande hors VPN, depuis n'importe quelle session
msp exec vpn -- curl https://cible   # une seule commande dans le VPN
msp check                            # vérifie tous les profils
```

La session lancée reçoit les variables `MSP_PROFIL` et `MSP_MODE`, et le titre de la fenêtre indique le profil. Les messages `[msp]` vont sur stderr (`MSP_QUIET=1` pour les couper) ; stdin, stdout et le code de sortie de la commande sont transmis tels quels.

Le profil `vpn` vérifie la sortie réelle avant de lancer quoi que ce soit (requête à am.i.mullvad.net depuis le même arbre de processus). Lancé depuis une session `direct`, il refuse : les enfants d'un programme exclu restent exclus, il n'y a pas de retour possible dans le tunnel.

## Avec Claude Code

L'installation ajoute un skill `msp` dans `~/.claude/skills/msp`. Claude sait alors :

- dans quel profil il tourne (`MSP_PROFIL`, `msp status`) ;
- lancer une commande ponctuelle dans l'autre profil (`msp exec direct -- git push`, `msp exec vpn -- curl ...`) ;
- diagnostiquer un échec réseau lié à la sortie (`msp check`) ;
- ne jamais contourner un refus de msp, ni toucher aux réglages globaux de Mullvad sans accord.

Exemple : une session sur un projet de travail dont la forge bloque les IP de VPN (`msp run direct`), une autre en reverse sur une cible à ne pas approcher depuis l'IP réelle (`msp run vpn`). Sous Windows, `msp` marche aussi depuis le shell Bash de Claude Code (Git Bash).

## Profils

Fichier `%APPDATA%\msp\profils.conf` (Windows) ou `~/.config/msp/profils.conf` (Linux), créé au premier lancement :

```
vpn = vpn
direct = direct
travail = direct
osint = vpn
```

Un nom par ligne, deux modes possibles : `vpn` ou `direct`.

## Alias pratiques

PowerShell (`$PROFILE`) :

```powershell
function claude-vpn    { msp run vpn -- claude @args }
function claude-direct { msp run direct -- claude @args }
```

bash/zsh :

```sh
alias claude-vpn='msp run vpn --'
alias claude-direct='msp run direct --'
```

## Limites

- Windows, `msp run` : la cible doit être un `.exe` autonome ou un lanceur npm (`claude`, etc.). Pour tout le reste, utilisez `msp exec`, qui passe par un `cmd.exe` propre au profil.
- Les services système (Docker, Tailscale...) ne sont pas des enfants de la session : msp ne les route pas.
- Windows : un programme exclu pour tout le poste dans l'appli Mullvad reste exclu même lancé depuis la session vpn. `msp status` les liste, `msp nettoyer` propose de les retirer.
- macOS n'est pas pris en charge.
- Linux : `mullvad-exclude` dépend du support cgroup de la distribution. En cas d'erreur, vérifiez que le split tunneling marche avec `mullvad-exclude curl https://am.i.mullvad.net/connected`.
- msp ne remplace pas le mode « verrouillage » (lockdown) de Mullvad : il empêche de lancer une session vpn quand le tunnel est coupé, il ne coupe pas une session déjà lancée si le tunnel tombe ensuite.

## Licence

MIT
