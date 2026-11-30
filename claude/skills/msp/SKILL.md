---
name: msp
description: Profils Mullvad par session (msp). À utiliser dès qu'une commande doit sortir par le VPN Mullvad ou au contraire hors VPN (IP réelle), pour savoir dans quel profil tourne la session courante, ou quand une connexion échoue à cause de Mullvad (service qui bloque les IP de VPN, VPN d'entreprise, tunnel SSH, cible à ne pas toucher depuis l'IP réelle). Déclencheurs : « mullvad », « vpn », « hors vpn », « sans vpn », « split tunnel », « msp », « IP de sortie », « via le VPN ».
---

# msp : profils Mullvad par session

`msp` fait tourner plusieurs sessions sur le même poste, chacune avec sa sortie réseau :

- profil **vpn** : tout passe par Mullvad. msp refuse de lancer si Mullvad est coupé ou si la sortie réelle n'est pas Mullvad.
- profil **direct** : le programme et ses enfants sortent hors du tunnel, avec l'IP réelle.

Les profils sont listés par `msp list` (d'autres noms que vpn/direct peuvent exister, chacun en mode vpn ou direct).

## 1. Savoir où tu es

```sh
echo "$MSP_PROFIL $MSP_MODE"   # posées par msp ; vides = session lancée hors msp
msp status                     # état Mullvad, profil de la session, exclusions qui fuient
msp check                      # IP de sortie réelle de chaque profil
```

Session lancée hors msp : sa sortie dépend seulement de l'état de Mullvad. Ne suppose rien, vérifie avec `msp check`.

## 2. Lancer une commande dans un autre profil

```sh
msp exec direct -- git push                 # cette commande seule sort hors VPN
msp exec vpn -- curl -s https://cible.tld   # cette commande seule passe par Mullvad
msp exec vpn --connecter -- nmap ...        # connecte Mullvad d'abord si besoin
```

`exec` transmet stdin, stdout, stderr et le code de sortie. Les messages `[msp]` vont sur stderr (`MSP_QUIET=1` pour les couper).

Quand choisir :

- La tâche touche une cible externe à ne pas approcher depuis l'IP réelle (reverse, OSINT actif, infra suspecte, téléchargement d'échantillons) : `msp exec vpn -- ...`, ou travaille dans une session `vpn`.
- La tâche a besoin de l'IP réelle (forge ou service interne qui bloque les IP de VPN, VPN d'entreprise, tunnel SSH, liste blanche d'IP) : `msp exec direct -- ...`.
- Un échec réseau inattendu (403, timeout, captcha, « access denied ») peut venir de la sortie. Vérifie avec `msp check` avant de chercher ailleurs.

## 3. Limites à respecter

- **Depuis une session `direct`, impossible de repasser dans le VPN** : les enfants héritent de l'exclusion. `msp exec vpn` le détecte et refuse. Ne contourne pas, demande à l'utilisateur d'ouvrir une session `msp run vpn`.
- Si msp refuse de lancer (Mullvad coupé, sortie non Mullvad), **ne relance pas la commande sans msp** : c'est justement la fuite qu'il empêche. Dis-le à l'utilisateur.
- Ne modifie pas l'état global de Mullvad sans accord explicite de l'utilisateur : pas de `mullvad disconnect`, pas de `mullvad split-tunnel app add/remove`, pas de `msp nettoyer`. Ces réglages valent pour tout le poste et pour les autres sessions.
- `--connecter` connecte Mullvad pour tout le poste : ne l'utilise que si l'utilisateur l'a demandé ou si la tâche l'exige clairement.
- Les services système (Docker, Tailscale, etc.) ne dépendent pas de la session : msp ne les route pas.

## 4. Démarrer une session (pour l'utilisateur)

```sh
msp run vpn       # Claude dans le tunnel
msp run direct    # Claude hors tunnel
```
