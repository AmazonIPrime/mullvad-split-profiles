---
name: msp
description: Profils Mullvad par session (msp). Quand une commande doit passer par Mullvad ou sortir hors VPN, pour connaître le profil de la session, ou quand un échec réseau peut venir de Mullvad. Déclencheurs : mullvad, vpn, hors vpn, split tunnel, msp, IP de sortie, proxy, tunnel strict.
---

# msp

Profil courant : `$MSP_PROFIL` / `$MSP_MODE` (vides = hors msp). Détail : `msp status`. Sorties réelles : `msp check`.

Modes :
- `direct` : hors Mullvad.
- `vpn` : via l'appli Mullvad connectée.
- `proxy` : tunnel msp (SOCKS5/HTTP local). Seuls les outils qui respectent `HTTPS_PROXY`/`ALL_PROXY` passent par Mullvad. Tailscale (`100.64.0.0/10`, `*.ts.net`) reste en direct.
- `tunnel` : WSL ou Linux, namespace isolé. Tout passe par Mullvad ou rien ne sort (nmap, sockets bruts compris). Tailscale inaccessible.

## Commande ponctuelle

```sh
msp exec direct -- git push
msp exec proxy -- curl -s https://cible
msp exec strict -- nmap -sT cible      # Linux, dans WSL sous Windows
```

stdin, stdout et code de sortie transmis. `MSP_QUIET=1` coupe les messages `[msp]`. Ligne de shell brute : `msp exec <profil> -- --ligne "a && b"`.

- Cible à ne pas toucher depuis l'IP réelle (reverse, OSINT actif, scans, échantillons) : profil `tunnel`. `proxy` seulement pour du HTTP(S) avec un outil qui respecte le proxy.
- Service qui bloque les IP de VPN, VPN d'entreprise, SSH, liste blanche : `direct`.
- 403, timeout ou captcha inattendu : `msp check` d'abord.

## Règles

- Depuis une session `direct`, `msp exec vpn` refuse. Ne pas contourner : demander à l'utilisateur d'ouvrir la bonne session.
- msp refuse : ne pas relancer la commande sans msp. Le signaler.
- Sans accord de l'utilisateur : pas de `mullvad connect/disconnect`, `mullvad split-tunnel ...`, `msp nettoyer`, `msp proxy/tunnel oublier`, `--connecter`. Ces réglages touchent tout le poste ou le compte Mullvad.
- Ne jamais afficher, écrire ni transmettre le numéro de compte Mullvad.
