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

import fcntl
import json
import os
import re
import struct
import subprocess
import sys
import time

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

def parse_binary_vdf(data, i=0, strings=None):
    """strings: tabela de chaves do appinfo.vdf v29, em que cada chave é um
    índice (uint32) nela em vez do texto."""
    node = {}
    while i < len(data):
        kind = data[i]
        i += 1
        if kind in (8, 11):
            return node, i
        if strings is not None:
            key = strings[struct.unpack_from("<I", data, i)[0]]
            i += 4
        else:
            end = data.index(0, i)
            key = data[i:end].decode("utf-8", "replace")
            i = end + 1
        if kind == 0:
            node[key], i = parse_binary_vdf(data, i, strings)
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


# --- Nomes pelo appinfo.vdf --------------------------------------------------

APPINFO_V28 = 0x07564428
APPINFO_V29 = 0x07564429
# Depois de appid e tamanho: infoState, lastUpdated, picsToken, sha1,
# changeNumber e sha1 do binário.
APPINFO_ENTRY_HEADER = 60
PLACEHOLDER_NAME = re.compile(r"^appid_\d+$")


def appinfo_names(root, appids):
    """appid → nome, do cache de metadados da Steam (appcache/appinfo.vdf).

    Quando a Steam instala ou atualiza um jogo sem ter os metadados dele
    carregados, o manifesto sai com "name" "appid_<N>" e fica assim; o
    appinfo.vdf continua com o nome de verdade. Só os apps pedidos são
    decodificados.
    """
    if not appids:
        return {}
    try:
        with open(os.path.join(root, "appcache", "appinfo.vdf"), "rb") as file:
            data = file.read()
        magic = struct.unpack_from("<I", data)[0]
        if magic == APPINFO_V29:
            table = struct.unpack_from("<q", data, 8)[0]
            count = struct.unpack_from("<I", data, table)[0]
            strings = [text.decode("utf-8", "replace")
                       for text in data[table + 4:].split(b"\0", count)[:count]]
            i, end = 16, table
        elif magic == APPINFO_V28:
            strings, i, end = None, 8, len(data)
        else:
            return {}
    except (OSError, struct.error):
        return {}
    wanted = {int(appid) for appid in appids if appid.isdigit()}
    names = {}
    while i + 8 <= end and wanted:
        appid, size = struct.unpack_from("<II", data, i)
        if appid == 0:
            break
        if appid in wanted:
            wanted.discard(appid)
            try:
                info = parse_binary_vdf(data[i + 8 + APPINFO_ENTRY_HEADER:i + 8 + size], 0, strings)[0]
            except (ValueError, IndexError, struct.error):
                info = {}
            name = child(info, "appinfo", "common", "name")
            if isinstance(name, str) and name:
                names[str(appid)] = name
        i += 8 + size
    return names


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


def local_apps(root, account):
    """appid → (tempo de jogo em min, última sessão em s), do localconfig.vdf.

    A última sessão fica aqui mesmo depois de desinstalar: o manifesto de um
    jogo reinstalado nasce com LastPlayed 0.
    """
    if account is None:
        return {}
    config = read_text_vdf(os.path.join(root, "userdata", str(account), "config", "localconfig.vdf"))
    apps = child(config, "UserLocalConfigStore", "Software", "Valve", "Steam", "apps")
    result = {}
    for appid, info in apps.items():
        if isinstance(info, dict):
            try:
                result[appid] = (int(info.get("Playtime") or 0), int(info.get("LastPlayed") or 0))
            except (TypeError, ValueError):
                pass
    return result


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


FS_IOC_FIEMAP = 0xC020660B
FIEMAP_EXTENT_LAST = 0x1
FIEMAP_EXTENT_UNWRITTEN = 0x800
FIEMAP_BATCH = 256
FIEMAP_HEADER = struct.Struct("=QQLLLL")
FIEMAP_EXTENT = struct.Struct("=QQQQQL12x")


def written_bytes(path):
    """Bytes do arquivo que já receberam dados, ou None sem suporte a FIEMAP.

    Fora do gamescope a Steam cria os arquivos esparsos e os blocos ocupados
    crescem com o download. No modo SteamOS (gamescope) ela pré-aloca tudo
    com fallocate ("preallocated N files" no content_log): os blocos já
    existem desde o início, mas ficam marcados como "unwritten" até receberem
    dados. O FIEMAP conta só a parte gravada, nos dois casos.
    """
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    except OSError:
        return 0
    total, start = 0, 0
    try:
        while True:
            request = bytearray(FIEMAP_HEADER.pack(start, 2**64 - 1 - start, 0, 0, FIEMAP_BATCH, 0))
            request += bytes(FIEMAP_EXTENT.size * FIEMAP_BATCH)
            fcntl.ioctl(fd, FS_IOC_FIEMAP, request)
            count = FIEMAP_HEADER.unpack_from(request)[4]
            if not count:
                return total
            for i in range(count):
                logical, _, length, _, _, flags = FIEMAP_EXTENT.unpack_from(
                    request, FIEMAP_HEADER.size + FIEMAP_EXTENT.size * i)
                if not flags & FIEMAP_EXTENT_UNWRITTEN:
                    total += length
                if flags & FIEMAP_EXTENT_LAST:
                    return total
            if logical + length <= start:
                return total
            start = logical + length
    except OSError:
        return None
    finally:
        os.close(fd)


def folder_size(path):
    """Quanto do download já está em disco (veja written_bytes); sem FIEMAP,
    o espaço ocupado (como o du), que só serve para arquivos esparsos."""
    total = 0
    for directory, _, files in os.walk(path):
        for name in files:
            file = os.path.join(directory, name)
            written = written_bytes(file)
            if written is None:
                try:
                    written = os.lstat(file).st_blocks * 512
                except OSError:
                    written = 0
            total += written
    return total


CONTENT_LOG_TAIL = 512 * 1024
LOG_LINE = re.compile(r"^\[([\d-]+ [\d:]+)\] AppID (\d+) (?:"
                      r"App update changed : (.*?)|"
                      r"update started : download (\d+)/(\d+),.*?)\s*$", re.M)


def active_updates(root):
    """appid → { running, start, downloaded }, pelo fim do content_log.txt;
    None se o log não dá para ler.

    O StateFlags do manifesto não serve para saber se está baixando: fica em
    "atualização iniciada" (1026) tanto baixando quanto com o download
    suspenso (fila, jogo aberto, downloads desativados no gamescope). O log
    registra cada mudança, de "Running Update,Downloading,Staging," a
    "None", e cada início de download com o que já tinha sido baixado antes
    ("update started : download 4565072512/9351358400"): start e
    downloaded, o ponto de partida da contagem em network_sample.
    """
    try:
        with open(os.path.join(root, "logs", "content_log.txt"), "rb") as file:
            file.seek(0, os.SEEK_END)
            file.seek(max(0, file.tell() - CONTENT_LOG_TAIL))
            text = file.read().decode("utf-8", "replace")
    except OSError:
        return None
    alive = steam_pid() is not None
    result = {}
    for stamp, appid, change, downloaded, _ in LOG_LINE.findall(text):
        entry = result.setdefault(appid, {"running": False, "start": None, "downloaded": 0})
        if downloaded:
            entry["start"], entry["downloaded"] = stamp, int(downloaded)
        else:
            entry["running"] = alive and change.strip() not in ("None", "")
    return result


def download_state(library, appid, state, manifest, updates):
    """Download ou atualização em andamento, ou None.

    A Steam só regrava o manifesto no início e no fim (e ao pausar): no meio
    do download, BytesDownloaded/BytesStaged ficam parados e StateFlags fica
    em "atualização iniciada" (1026), sem "em execução". O progresso real é o
    quanto a pasta steamapps/downloading/<appid> já tem gravado do tamanho
    final (BytesToStage, descomprimido; veja written_bytes), e se está
    baixando de fato vem do content_log (veja active_updates).
    """
    to_download = int(manifest.get("BytesToDownload") or 0)
    downloaded = int(manifest.get("BytesDownloaded") or 0)
    to_stage = int(manifest.get("BytesToStage") or 0)
    staged = int(manifest.get("BytesStaged") or 0)
    active = state & (UPDATE_RUNNING | UPDATE_PAUSED | UPDATE_STARTED)
    if not active and (state & FULLY_INSTALLED or not (to_download or to_stage)):
        return None

    # Como a Steam, em bytes baixados (comprimidos): BytesToDownload, não o
    # tamanho já descomprimido (BytesToStage), que é maior. No meio do
    # download o manifesto fica parado: network_sample conta os bytes de fato
    # recebidos.
    stage_fraction = None
    if to_stage:
        partial = folder_size(os.path.join(library, "steamapps", "downloading", appid))
        stage_fraction = min(max(staged, partial), to_stage) / to_stage
    running = state & (UPDATE_RUNNING | UPDATE_STARTED)
    if updates is not None and appid in updates:
        running = updates[appid]["running"]
    status = ("paused" if state & UPDATE_PAUSED
              else "running" if running
              else "paused" if state & UPDATE_STARTED
              else "queued")
    if to_download:
        # Parado, o manifesto acabou de ser regravado e é exato. A fração
        # gravada só serve de chute (os arquivos comprimem de forma desigual).
        total = to_download
        estimate = round(to_download * stage_fraction) if stage_fraction is not None else 0
        done = min(estimate if status == "running" and estimate > downloaded else downloaded,
                   to_download)
    else:
        total, done = to_stage, round(to_stage * (stage_fraction or 0))
    return {
        "status": status,
        "update": bool(state & FULLY_INSTALLED),
        "done": done,
        "total": total,
        "rate": None,
    }


# --- Velocidade de rede -------------------------------------------------------

NET_STATE = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "quickshell-steam-net.json")
NET_RATE_GAP = 15       # s: leitura anterior mais velha não serve para a velocidade
NET_COUNT_GAP = 300     # s: nem para somar os bytes (conexões fechadas se perdem)
NET_SMOOTHING = 0.5     # peso da leitura nova na média
LOOPBACK = re.compile(r"^(\[?::1\]?|\[?(::ffff:)?127\.[\d.]+\]?):\d+$")
RECEIVED = re.compile(r"\bbytes_received:(\d+)")


def steam_pid():
    try:
        with open(os.path.expanduser("~/.steam/steam.pid")) as file:
            pid = int(file.read().strip())
    except (OSError, ValueError):
        return None
    return pid if os.path.exists(f"/proc/{pid}") else None


def steam_sockets(pid):
    """Conexões TCP da Steam com a internet → bytes recebidos em cada uma.

    É o processo da Steam (não o steamwebhelper) que baixa dos servidores de
    conteúdo; as conexões locais (127.0.0.1) são a conversa com a interface.
    """
    try:
        out = subprocess.run(["ss", "-tinpH", "state", "established"], capture_output=True,
                             text=True, timeout=3).stdout
    except (OSError, subprocess.TimeoutExpired):
        return None
    sockets, key = {}, None
    marker = f",pid={pid},"
    for line in out.splitlines():
        if not line[:1].isspace():
            fields = line.split()
            key = None
            if marker in line and len(fields) >= 4 and not LOOPBACK.match(fields[3]):
                key = f"{fields[2]}>{fields[3]}"
        elif key:
            match = RECEIVED.search(line)
            sockets[key] = int(match.group(1)) if match else 0
            key = None
    return sockets


def network_sample(downloads):
    """Velocidade e bytes já baixados dos downloads em andamento, pela rede.

    downloads: appid → (start, downloaded, guess): início do download e o
    que já havia nele, pelo log (veja active_updates), e a estimativa atual.
    Devolve (bytes/s suavizado ou None, appid → bytes baixados).

    Compara os bytes recebidos de cada conexão da Steam com os da leitura
    anterior, guardada em NET_STATE: conexão nova conta inteira, conexão
    fechada sai da conta. Somando a cada leitura ao que o download já tinha
    no início, chega ao número que a Steam mostra. Visto só depois de
    começar (shell fechado por um tempo), a soma parte da estimativa.
    """
    pid = steam_pid()
    sockets = steam_sockets(pid) if pid else None
    if sockets is None:
        return None, {}
    now, wall = time.monotonic(), time.time()
    try:
        with open(NET_STATE) as file:
            previous = json.load(file)
    except (OSError, ValueError):
        previous = {}
    gap = now - previous.get("time", 0)
    continuous = previous.get("pid") == pid and 0 < gap < NET_COUNT_GAP
    rate, received = None, 0
    if continuous:
        old = previous.get("sockets", {})
        received = sum(max(0, value - old.get(key, 0)) for key, value in sockets.items())
    if continuous and gap < NET_RATE_GAP:
        last = previous.get("rate")
        if gap > 0.5:
            current = received / gap
            rate = current if last is None else last + (current - last) * NET_SMOOTHING
        else:
            rate = last

    tracked, counted = {}, {}
    for appid, (start, downloaded, guess) in downloads.items():
        last = previous.get("apps", {}).get(appid)
        if continuous and last and last.get("start") == start:
            value = last["bytes"] + received
        else:
            # Download que acabou de (re)começar: parte do que o log diz que já
            # havia. Visto só bem depois do início, parte da estimativa.
            try:
                age = wall - time.mktime(time.strptime(start, "%Y-%m-%d %H:%M:%S"))
            except (TypeError, ValueError):
                age = None
            value = downloaded if age is not None and age < NET_RATE_GAP else guess
        tracked[appid] = {"start": start, "bytes": value}
        counted[appid] = value
        received = 0    # a Steam baixa um jogo por vez: a conta vai para um só
    try:
        with open(NET_STATE + ".tmp", "w") as file:
            json.dump({"pid": pid, "time": now, "sockets": sockets, "rate": rate,
                       "apps": tracked}, file)
        os.replace(NET_STATE + ".tmp", NET_STATE)
    except OSError:
        pass
    return rate, counted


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


def birth_times(paths):
    """Caminho → criação (s), ou 0 se o sistema de arquivos não informa.

    O Python não expõe o statx (btime); o stat do coreutils sim, numa
    chamada só para todos os caminhos.
    """
    if not paths:
        return {}
    try:
        out = subprocess.run(["stat", "-c", "%W", "--", *paths], capture_output=True,
                             text=True, timeout=3).stdout.split()
    except (OSError, subprocess.TimeoutExpired):
        return {}
    # Um caminho que sumiu no meio não imprime nada: aí não dá para casar.
    if len(out) != len(paths):
        return {}
    return {path: int(birth) if birth.isdigit() else 0 for path, birth in zip(paths, out)}


def library_games(root):
    account = account_id(root)
    played = local_apps(root, account)
    cache = os.path.join(root, "appcache", "librarycache")
    games = {}
    folders = {}
    updates = active_updates(root)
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
            download = download_state(library, appid, state, manifest, updates)
            installed = bool(state & FULLY_INSTALLED)
            if not installed and not download:
                continue
            installdir = manifest.get("installdir", "")
            if installed and installdir:
                folders[appid] = os.path.join(steamapps, "common", installdir)
            games[appid] = {
                "appid": appid,
                "name": title,
                "installed": installed,
                "lastPlayed": max(int(manifest.get("LastPlayed") or 0),
                                  played.get(appid, (0, 0))[1]) * 1000,
                "playtime": played.get(appid, (0, 0))[0],
                "size": int(manifest.get("SizeOnDisk") or 0),
                "icon": icon(cache, appid),
                "cover": art(cache, appid, "library_600x900.jpg", "library_capsule.jpg"),
                "header": art(cache, appid, "header.jpg", "library_header.jpg"),
                "hero": art(cache, appid, "library_hero.jpg"),
                "logo": art(cache, appid, "logo.png"),
                "installedAt": 0,
                "download": download,
                "achievements": achievement_summary(root, account, appid) if account is not None else None,
            }
    unnamed = [appid for appid, game in games.items() if PLACEHOLDER_NAME.match(game["name"])]
    for appid, name in appinfo_names(root, unnamed).items():
        if TOOLS.match(name):
            del games[appid]
            folders.pop(appid, None)
        else:
            games[appid]["name"] = name
    # Quando foi instalado: a pasta do jogo nasce na instalação e não muda nas
    # atualizações (o LastUpdated do manifesto muda). A Steam põe o jogo
    # recém-instalado à frente dos recentes, mesmo nunca jogado.
    births = birth_times([folder for folder in folders.values() if os.path.isdir(folder)])
    for appid, folder in folders.items():
        games[appid]["installedAt"] = births.get(folder, 0) * 1000
    running = {appid: game["download"] for appid, game in games.items()
               if game["download"] and game["download"]["status"] == "running"}
    if running:
        starts = {appid: (updates[appid]["start"], updates[appid]["downloaded"], download["done"])
                  for appid, download in running.items()
                  if updates and (updates.get(appid) or {}).get("start")}
        rate, counted = network_sample(starts)
        for appid, download in running.items():
            # Com mais de um "baixando", a velocidade é do conjunto.
            download["rate"] = round(rate) if rate is not None else None
            if appid in counted:
                download["done"] = min(counted[appid], download["total"])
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
