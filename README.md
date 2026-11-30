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
msp run <profil> [--connecter] [-- commande args...]   lance (défaut : claude)
msp check [profil]      IP de sortie vue depuis le profil
msp status              état Mullvad, profils, exclusions qui fuient
msp list                profils définis
msp config              édite le fichier des profils
msp nettoyer            (Windows) retire, avec confirmation, les exclusions hors msp
msp supprimer <profil>  (Windows) retire les copies et exclusions d'un profil
```

Exemples :

```
msp run vpn --connecter              # connecte Mullvad si besoin, puis lance claude
msp run direct -- claude --resume    # arguments passés à claude
msp run direct -- git push           # n'importe quelle commande
msp check                            # vérifie tous les profils
```

La session lancée reçoit les variables `MSP_PROFIL` et `MSP_MODE`, et le titre de la fenêtre indique le profil.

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

- Windows : la cible doit être un `.exe` autonome ou un lanceur npm (`claude`, etc.). Un programme qui a besoin de DLL à côté de son exécutable ne fonctionnera pas copié ailleurs.
- Windows : un programme exclu pour tout le poste dans l'appli Mullvad reste exclu même lancé depuis la session vpn. `msp status` les liste, `msp nettoyer` propose de les retirer.
- Linux : `mullvad-exclude` dépend du support cgroup de la distribution. En cas d'erreur, vérifiez que le split tunneling marche avec `mullvad-exclude curl https://am.i.mullvad.net/connected`.
- msp ne remplace pas le mode « verrouillage » (lockdown) de Mullvad : il empêche de lancer une session vpn quand le tunnel est coupé, il ne coupe pas une session déjà lancée si le tunnel tombe ensuite.

## Licence

MIT
