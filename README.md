# msp : profils Mullvad par session

Deux sessions du même programme sur le même poste, l'une dans le tunnel Mullvad, l'autre en direct.

Exemple typique : deux sessions Claude Code ouvertes en même temps. La première doit passer par Mullvad, la seconde doit sortir avec l'IP normale pour joindre un service de travail (GitLab interne, VPN d'entreprise, API qui bloque les IP de VPN...).

```
msp run vpn       # session dans le tunnel
msp run direct    # session hors tunnel
```

Fonctionne sous **Windows** (PowerShell 5.1+) et **Linux** (bash). Aucun droit administrateur requis.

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

Windows :

```powershell
git clone https://github.com/AmazonIPrime/mullvad-split-profiles
cd mullvad-split-profiles
powershell -ExecutionPolicy Bypass -File windows\install.ps1
```

Linux :

```sh
git clone https://github.com/AmazonIPrime/mullvad-split-profiles
cd mullvad-split-profiles
sh linux/install.sh
```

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
- Linux : `mullvad-exclude` dépend du support cgroup de la distribution. En cas d'erreur, vérifiez que le split tunneling marche avec `mullvad-exclude curl https://am.i.mullvad.net/connected`.
- msp ne remplace pas le mode « verrouillage » (lockdown) de Mullvad : il empêche de lancer une session vpn quand le tunnel est coupé, il ne coupe pas une session déjà lancée si le tunnel tombe ensuite.

## Licence

MIT
