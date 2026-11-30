---
name: msp
description: Profils Mullvad par session (msp). Quand une commande doit passer par Mullvad ou sortir hors VPN, pour connaître le profil de la session, ou quand un échec réseau peut venir de Mullvad. Déclencheurs : mullvad, vpn, hors vpn, split tunnel, msp, IP de sortie.
---

# msp

Profil courant : `$MSP_PROFIL` / `$MSP_MODE` (vides = session hors msp). Détail : `msp status`. IP réelle : `msp check`.

Modes : `vpn` = sortie Mullvad obligatoire. `direct` = hors tunnel.

## Commande ponctuelle dans un profil

```sh
msp exec direct -- git push
msp exec vpn -- curl -s https://cible
```

stdin, stdout et code de sortie transmis. `MSP_QUIET=1` coupe les messages `[msp]`.

- Cible à ne pas toucher depuis l'IP réelle (reverse, OSINT actif, échantillons) : `vpn`.
- Service qui bloque les IP de VPN, VPN d'entreprise, tunnel SSH, liste blanche : `direct`.
- 403, timeout ou captcha inattendu : `msp check` d'abord.

## Règles

- Depuis une session `direct`, `msp exec vpn` refuse. Ne pas contourner : demander à l'utilisateur d'ouvrir `msp run vpn`.
- msp refuse : ne pas relancer la commande sans msp. Le signaler.
- Sans accord de l'utilisateur : pas de `mullvad disconnect`, `mullvad split-tunnel ...`, `msp nettoyer`, `--connecter`. Ces réglages touchent tout le poste.
- Docker, Tailscale et autres services ne suivent pas la session.
