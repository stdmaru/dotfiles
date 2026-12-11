#!/usr/bin/env python3
"""Biblioteca local da Steam para o lançador do Quickshell.

    steam-library.py                       jogos instalados/baixando (JSON)
    steam-library.py --achievements APPID  conquistas de um jogo (JSON)
    steam-library.py --lookup APPID...     dos apps dados, os que estão na
                                           biblioteca, com o ícone em cache (JSON)

Lê só arquivos locais da Steam: manifestos das bibliotecas, localconfig.vdf
(tempo de jogo) e o cache de estatísticas (conquistas). Bibliotecas em discos
não montados são ignoradas.
"""

import json
import os
import re
import struct
import subprocess
import sys

STEAMID64_BASE = 76561197960265728
ICON_CDN = "https://cdn.akamai.steamstatic.com/steamcommunity/public/images/apps"
TOOLS = re.compile(r"^(Proton\b|Steam Linux Runtime|Steamworks Common|SteamVR\b)", re.I)
LANGUAGES = ("brazilian", "portuguese", "english")

# EAppState
FULLY_INSTALLED = 4
UPDATE_RUNNING = 256
UPDATE_PAUSED = 512
UPDATE_STARTED = 1024


def steam_root():
    for path in (os.path.expanduser("~/.steam/steam"),
                 os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "Steam")):
        if os.path.isdir(os.path.join(path, "steamapps")):
            return os.path.realpath(path)
    return None


# --- VDF em texto -----------------------------------------------------------

TOKEN = re.compile(r'"((?:[^"\\]|\\.)*)"|([{}])')


def parse_text_vdf(text):
    root, stack, key = {}, [], None
    node = root
    for match in TOKEN.finditer(text):
        string, brace = match.groups()
        if brace == "{":
            child = {}
            node[key] = child
            stack.append(node)
            node, key = child, None
        elif brace == "}":
            node = stack.pop() if stack else root
        elif key is None:
            key = string
        else:
            node[key] = string.replace('\\\\', '\\')
            key = None
    return root


def read_text_vdf(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as file:
            return parse_text_vdf(file.read())
    except OSError:
        return {}


def child(node, *keys):
    """Desce por chaves sem diferenciar maiúsculas (a Steam mistura as duas)."""
    for key in keys:
        if not isinstance(node, dict):
            return {}
        lowered = key.lower()
        node = next((value for name, value in node.items() if name.lower() == lowered), {})
    return node


# --- VDF binário (cache de estatísticas) -------------------------------------

def parse_binary_vdf(data, i=0):
    node = {}
    while i < len(data):
        kind = data[i]
        i += 1
        if kind in (8, 11):
            return node, i
        end = data.index(0, i)
        key = data[i:end].decode("utf-8", "replace")
        i = end + 1
        if kind == 0:
            node[key], i = parse_binary_vdf(data, i)
        elif kind == 1:
            end = data.index(0, i)
            node[key] = data[i:end].decode("utf-8", "replace")
            i = end + 1
        elif kind in (2, 4, 6):
            node[key] = struct.unpack_from("<i", data, i)[0]
            i += 4
        elif kind == 3:
            node[key] = struct.unpack_from("<f", data, i)[0]
            i += 4
        elif kind in (7, 10):
            node[key] = struct.unpack_from("<Q" if kind == 7 else "<q", data, i)[0]
            i += 8
        else:
            raise ValueError(f"tipo binário desconhecido: {kind}")
    return node, i


def read_binary_vdf(path):
    try:
        with open(path, "rb") as file:
            return parse_binary_vdf(file.read())[0]
    except (OSError, ValueError, IndexError, struct.error):
        return {}


# --- Conta ------------------------------------------------------------------

def account_id(root):
    """Conta em uso: a marcada como mais recente em loginusers.vdf."""
    users = child(read_text_vdf(os.path.join(root, "config", "loginusers.vdf")), "users")
    best, best_time = None, -1
    for steamid, info in users.items():
        if not steamid.isdigit():
            continue
        recent = child(info, "MostRecent") == "1"
        stamp = int(child(info, "Timestamp") or 0)
        score = stamp + (1 << 40 if recent else 0)
        if score > best_time:
            best, best_time = int(steamid) - STEAMID64_BASE, score
    if best is None:
        folders = [name for name in os.listdir(os.path.join(root, "userdata"))
                   if name.isdigit() and name != "0"] if os.path.isdir(os.path.join(root, "userdata")) else []
        best = int(folders[0]) if folders else None
    return best


def owned_apps(root, account):
    """Apps da biblioteca da conta, pelo que a Steam guarda localmente: o cache
    da página de cada jogo na biblioteca, os tickets de app, o histórico de
    jogo e os instalados."""
    if account is None:
        return set()
    config_dir = os.path.join(root, "userdata", str(account), "config")
    owned = set()
    try:
        owned.update(name[:-5] for name in os.listdir(os.path.join(config_dir, "librarycache"))
                     if name.endswith(".json") and name[:-5].isdigit())
    except OSError:
        pass
    store = child(read_text_vdf(os.path.join(config_dir, "localconfig.vdf")), "UserLocalConfigStore")
    owned.update(appid for appid in child(store, "apptickets") if appid.isdigit())
    owned.update(appid for appid in child(store, "Software", "Valve", "Steam", "apps") if appid.isdigit())
    for library in libraries(root):
        try:
            owned.update(name[len("appmanifest_"):-4] for name in os.listdir(os.path.join(library, "steamapps"))
                         if name.startswith("appmanifest_") and name.endswith(".acf"))
        except OSError:
            pass
    return owned


def playtimes(root, account):
    if account is None:
        return {}
    config = read_text_vdf(os.path.join(root, "userdata", str(account), "config", "localconfig.vdf"))
    apps = child(config, "UserLocalConfigStore", "Software", "Valve", "Steam", "apps")
    return {appid: int(child(info, "Playtime") or 0) for appid, info in apps.items() if isinstance(info, dict)}


# --- Conquistas ---------------------------------------------------------------

def localized(value):
    if isinstance(value, str):
        return value
    if isinstance(value, dict):
        for language in LANGUAGES:
            if value.get(language):
                return value[language]
    return ""


def achievements(root, account, appid):
    """Lista as conquistas do esquema, marcando as obtidas. None = sem dados."""
    stats_dir = os.path.join(root, "appcache", "stats")
    schema = child(read_binary_vdf(os.path.join(stats_dir, f"UserGameStatsSchema_{appid}.bin")), appid, "stats")
    if not schema:
        return None
    user = child(read_binary_vdf(os.path.join(stats_dir, f"UserGameStats_{account}_{appid}.bin")), "cache")

    items = []
    for stat_id, stat in schema.items():
        bits = child(stat, "bits")
        if not bits:
            continue
        progress = child(user, stat_id)
        mask = progress.get("data", 0) if isinstance(progress, dict) else 0
        times = child(progress, "AchievementTimes")
        for bit, info in bits.items():
            if not bit.isdigit():
                continue
            display = child(info, "display")
            unlocked = bool((mask >> int(bit)) & 1)
            icon = child(display, "icon" if unlocked else "icon_gray") or child(display, "icon")
            items.append({
                "id": child(info, "name") or f"{stat_id}.{bit}",
                "name": localized(child(display, "name")),
                "description": localized(child(display, "desc")),
                "hidden": str(child(display, "hidden")) == "1",
                "icon": f"{ICON_CDN}/{appid}/{icon}" if isinstance(icon, str) and icon else "",
                "unlocked": unlocked,
                "time": int(times.get(bit, 0)) * 1000 if unlocked and isinstance(times, dict) else 0,
            })
    if not items:
        return None
    # Obtidas primeiro, das mais recentes; depois as que faltam.
    items.sort(key=lambda item: (not item["unlocked"], -item["time"]))
    return items


def achievement_summary(root, account, appid):
    items = achievements(root, account, appid)
    if not items:
        return None
    return {"unlocked": sum(item["unlocked"] for item in items), "total": len(items)}


# --- Bibliotecas e downloads -------------------------------------------------

def libraries(root):
    folders = read_text_vdf(os.path.join(root, "steamapps", "libraryfolders.vdf"))
    paths = [root] + [child(entry, "path") for entry in child(folders, "libraryfolders").values()
                      if isinstance(entry, dict)]
    seen = []
    for path in paths:
        if path and os.path.isdir(os.path.join(path, "steamapps")):
            real = os.path.realpath(path)
            if real not in seen:
                seen.append(real)
    return seen


def folder_size(path):
    total = 0
    for directory, _, files in os.walk(path):
        for name in files:
            try:
                total += os.path.getsize(os.path.join(directory, name))
            except OSError:
                pass
    return total


def download_state(library, appid, state, manifest):
    """Download ou atualização em andamento, ou None.

    A Steam só regrava o manifesto no início e no fim (e ao pausar): no meio
    do download, BytesDownloaded/BytesStaged ficam parados e StateFlags fica
    em "atualização iniciada" (1026), sem "em execução". O progresso real é o
    quanto a pasta steamapps/downloading/<appid> já tem do tamanho final
    (BytesToStage, descomprimido).
    """
    to_download = int(manifest.get("BytesToDownload") or 0)
    downloaded = int(manifest.get("BytesDownloaded") or 0)
    to_stage = int(manifest.get("BytesToStage") or 0)
    staged = int(manifest.get("BytesStaged") or 0)
    active = state & (UPDATE_RUNNING | UPDATE_PAUSED | UPDATE_STARTED)
    if not active and (state & FULLY_INSTALLED or not (to_download or to_stage)):
        return None

    if to_stage:
        partial = folder_size(os.path.join(library, "steamapps", "downloading", appid))
        total, done = to_stage, min(max(staged, partial), to_stage)
    else:
        total, done = to_download, downloaded
    status = ("paused" if state & UPDATE_PAUSED
              else "running" if state & (UPDATE_RUNNING | UPDATE_STARTED)
              else "queued")
    return {
        "status": status,
        "update": bool(state & FULLY_INSTALLED),
        "done": done,
        "total": total,
    }


def art(cache, appid, *names):
    base = os.path.join(cache, appid)
    for name in names:
        direct = os.path.join(base, name)
        if os.path.isfile(direct):
            return direct
        try:
            for sub in os.scandir(base):
                if sub.is_dir() and os.path.isfile(os.path.join(sub.path, name)):
                    return os.path.join(sub.path, name)
        except OSError:
            return ""
    return ""


def icon(cache, appid):
    try:
        for entry in os.scandir(os.path.join(cache, appid)):
            if re.fullmatch(r"[0-9a-f]{40}\.(jpg|png|ico)", entry.name):
                return entry.path
    except OSError:
        pass
    return ""


def library_games(root):
    account = account_id(root)
    played = playtimes(root, account)
    cache = os.path.join(root, "appcache", "librarycache")
    games = {}
    for library in libraries(root):
        steamapps = os.path.join(library, "steamapps")
        for name in os.listdir(steamapps):
            if not (name.startswith("appmanifest_") and name.endswith(".acf")):
                continue
            manifest = child(read_text_vdf(os.path.join(steamapps, name)), "AppState")
            appid = manifest.get("appid", "")
            title = manifest.get("name", "")
            if not appid or not title or appid in games or TOOLS.match(title):
                continue
            state = int(manifest.get("StateFlags") or 0)
            download = download_state(library, appid, state, manifest)
            installed = bool(state & FULLY_INSTALLED)
            if not installed and not download:
                continue
            games[appid] = {
                "appid": appid,
                "name": title,
                "installed": installed,
                "lastPlayed": int(manifest.get("LastPlayed") or 0) * 1000,
                "playtime": played.get(appid, 0),
                "size": int(manifest.get("SizeOnDisk") or 0),
                "icon": icon(cache, appid),
                "cover": art(cache, appid, "library_600x900.jpg", "library_capsule.jpg"),
                "header": art(cache, appid, "header.jpg", "library_header.jpg"),
                "hero": art(cache, appid, "library_hero.jpg"),
                "logo": art(cache, appid, "logo.png"),
                "download": download,
                "achievements": achievement_summary(root, account, appid) if account is not None else None,
            }
    return sorted(games.values(), key=lambda game: game["name"].lower())


# --- Steam dentro do gamescope ------------------------------------------------

LAUNCH = re.compile(rb"\bSteamLaunch\b.*?\bAppId=(\d+)")


def process_table():
    """pid → (ppid, comm, cmdline) de todos os processos visíveis."""
    table = {}
    for name in os.listdir("/proc"):
        if not name.isdigit():
            continue
        try:
            with open(f"/proc/{name}/stat", "rb") as file:
                stat = file.read()
            with open(f"/proc/{name}/cmdline", "rb") as file:
                cmdline = file.read()
        except OSError:
            continue
        # comm vai entre parênteses e pode conter espaços: o resto vem depois do último ")".
        comm = stat[stat.index(b"(") + 1:stat.rindex(b")")].decode("utf-8", "replace")
        ppid = int(stat[stat.rindex(b")") + 2:].split()[1])
        table[int(name)] = (ppid, comm, cmdline)
    return table


def gamescope_ancestor(table, pid):
    """pid do gamescope que contém o processo, ou None (fora do gamescope)."""
    seen = set()
    while pid > 1 and pid in table and pid not in seen:
        seen.add(pid)
        ppid, comm, _ = table[pid]
        if comm.startswith("gamescope") and comm != "gamescopereaper":
            return pid
        pid = ppid
    return None


def running_in_gamescope():
    """Jogos e Steam rodando dentro do gamescope, com o endereço da janela do
    gamescope no Hyprland (lá dentro as janelas não aparecem como steam_app_*):
    {"host": endereço | null, "games": {appid: endereço}}."""
    try:
        clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True,
                                            timeout=3).stdout or b"[]")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        clients = []
    windows = {client.get("pid"): client.get("address") for client in clients}
    result = {"host": None, "games": {}}
    if not windows:
        return result
    table = process_table()
    try:
        with open(os.path.expanduser("~/.steam/steam.pid")) as file:
            steam_pid = int(file.read().strip())
        host = gamescope_ancestor(table, steam_pid)
        result["host"] = windows.get(host) if host else None
    except (OSError, ValueError):
        pass
    for pid, (_, comm, cmdline) in table.items():
        if comm != "reaper":
            continue
        match = LAUNCH.search(cmdline.replace(b"\0", b" "))
        host = gamescope_ancestor(table, pid) if match else None
        if host and windows.get(host):
            result["games"][match.group(1).decode()] = windows[host]
    return result


def main():
    root = steam_root()
    if len(sys.argv) == 2 and sys.argv[1] == "--running":
        json.dump(running_in_gamescope(), sys.stdout)
        return
    if len(sys.argv) == 3 and sys.argv[1] == "--achievements":
        appid = sys.argv[2]
        account = account_id(root) if root else None
        items = achievements(root, account, appid) if root and appid.isdigit() and account is not None else None
        json.dump({"appid": appid, "items": items or []}, sys.stdout, ensure_ascii=False)
        return
    if len(sys.argv) >= 2 and sys.argv[1] == "--lookup":
        result = {}
        if root:
            owned = owned_apps(root, account_id(root))
            cache = os.path.join(root, "appcache", "librarycache")
            result = {appid: {"icon": icon(cache, appid)}
                      for appid in sys.argv[2:] if appid in owned}
        json.dump(result, sys.stdout)
        return
    json.dump({"games": library_games(root) if root else []}, sys.stdout, ensure_ascii=False)


if __name__ == "__main__":
    main()
