#!/usr/bin/env python3
"""Serveur MCP (stdio) de msp pour Linux. Bibliotheque standard seulement.

Chaque outil appelle la commande `msp` dans un processus enfant, sans heriter
du stdin du client. stdout ne transporte que du JSON-RPC.
"""
import json
import os
import shutil
import subprocess
import sys

VERSION = "2.1.0"
MSP = os.environ.get("MSP_BIN") or shutil.which("msp") or os.path.expanduser("~/.local/bin/msp")
INSTRUCTIONS = (
    "msp choisit la sortie reseau de chaque commande. Profils : direct (IP reelle), "
    "vpn (appli Mullvad), tunnel (strict, tout passe par Mullvad ou rien). Pour une cible "
    "a ne pas toucher depuis l'IP reelle : profil en mode tunnel. Pour un service qui bloque "
    "les VPN : direct. En cas d'echec reseau inattendu : msp_check."
)
PROFIL = {"type": "string", "description": "nom du profil, ex. direct, vpn, strict"}
TOOLS = [
    {"name": "msp_etat", "description": "Etat de msp : appli Mullvad, tunnel, profils.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "msp_check", "description": "IP de sortie reelle de chaque profil (ou d'un seul).",
     "inputSchema": {"type": "object", "properties": {"profil": PROFIL}}},
    {"name": "msp_exec",
     "description": "Execute une ligne de shell (sh -c) dans un profil et renvoie sortie et code de retour.",
     "inputSchema": {"type": "object", "required": ["profil", "commande"], "properties": {
         "profil": PROFIL,
         "commande": {"type": "string", "description": "ligne de commande"},
         "delai": {"type": "integer", "description": "secondes avant arret (defaut 120, max 1800)"}}}},
    {"name": "msp_tunnel", "description": "Active ou coupe le tunnel strict.",
     "inputSchema": {"type": "object", "required": ["action"],
                     "properties": {"action": {"type": "string", "enum": ["on", "off"]}}}},
]


def run(args, delai=120):
    if not MSP or not os.path.exists(MSP):
        return "msp introuvable", True
    env = dict(os.environ, MSP_QUIET="1")
    cmd = [MSP] + args
    # tunnel : root requis ; sudo sans mot de passe seulement (jamais d'invite)
    if os.geteuid() != 0 and args[:1] in (["tunnel"], ["exec"], ["run"], ["check"]) and shutil.which("sudo"):
        cmd = ["sudo", "-n", "-E", "MSP_USER=" + os.environ.get("USER", "")] + cmd
    try:
        p = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                           errors="replace", timeout=max(1, min(int(delai), 1800)), env=env,
                           start_new_session=True)
        code, out, err = p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        code = 124
        out = (e.stdout or b"").decode(errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        err = (e.stderr or b"").decode(errors="replace") if isinstance(e.stderr, bytes) else (e.stderr or "")
        err += "\n[arrete apres %s s]" % delai
    out = out[:100000] + ("\n[... sortie tronquee]" if len(out) > 100000 else "")
    txt = out.rstrip()
    if err.strip():
        txt += "\n[stderr]\n" + err.strip()[:20000]
    return (txt + "\n[code %d]" % code).strip(), code != 0


def call(name, a):
    a = a or {}
    if name == "msp_etat":
        return run(["status"], 60)
    if name == "msp_check":
        return run(["check"] + ([a["profil"]] if a.get("profil") else []), 120)
    if name == "msp_exec":
        if not a.get("profil") or not a.get("commande"):
            return "profil et commande requis", True
        return run(["exec", str(a["profil"]), "--", "sh", "-c", str(a["commande"])], a.get("delai", 120))
    if name == "msp_tunnel":
        if a.get("action") not in ("on", "off"):
            return "action : on ou off", True
        return run(["tunnel", a["action"]], 180)
    return "outil inconnu : %s" % name, True


def main():
    out = sys.stdout
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except ValueError:
            continue
        has_id = "id" in req
        res, err = None, None
        try:
            m = req.get("method")
            if m == "initialize":
                v = (req.get("params") or {}).get("protocolVersion") or "2025-06-18"
                res = {"protocolVersion": v, "capabilities": {"tools": {}},
                       "serverInfo": {"name": "msp", "version": VERSION}, "instructions": INSTRUCTIONS}
            elif m == "tools/list":
                res = {"tools": TOOLS}
            elif m == "tools/call":
                p = req.get("params") or {}
                txt, is_err = call(p.get("name"), p.get("arguments"))
                res = {"content": [{"type": "text", "text": txt}], "isError": is_err}
            elif m == "ping":
                res = {}
            elif has_id:
                err = {"code": -32601, "message": "methode inconnue : %s" % m}
        except Exception as e:  # noqa: BLE001
            err = {"code": -32603, "message": str(e)}
        if not has_id:
            continue
        msg = {"jsonrpc": "2.0", "id": req["id"]}
        msg["error" if err else "result"] = err or res
        out.write(json.dumps(msg, ensure_ascii=False) + "\n")
        out.flush()


if __name__ == "__main__":
    main()
