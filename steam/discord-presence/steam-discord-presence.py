#!/usr/bin/env python3
"""Presença do Discord para jogos abertos pela Steam dentro do gamescope.

O Discord liga um jogo da Steam ao processo que tem uma janela no X do desktop
(_NET_CLIENT_LIST/_NET_WM_PID no DISPLAY=:0). Dentro do gamescope as janelas dos
jogos ficam nas Xwaylands dele, então o Discord não reconhece o jogo e no máximo
mostra o nome cru de algum executável (ex.: "ff7remake").

Este script faz a ponte: acha o jogo que a Steam do gamescope abriu (o processo
`reaper SteamLaunch AppId=N`, descendente do PID passado em --parent), procura o
app desse AppID na lista pública de jogos do Discord e publica a atividade pelo
socket local do Discord (discord-ipc-N). Quando o jogo fecha, a atividade some.

Uso: steam-discord-presence.py --parent PID   (o steam.sh passa o próprio PID)
"""

import argparse
import json
import os
import socket
import struct
import sys
import time
import urllib.request
import uuid

DETECTABLE_URL = "https://discord.com/api/v9/applications/detectable"
CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"),
                         "steam-discord-presence")
CACHE_FILE = os.path.join(CACHE_DIR, "detectable-steam.json")
CACHE_MAX_AGE = 7 * 24 * 3600
POLL_SECONDS = 3

OP_HANDSHAKE, OP_FRAME, OP_CLOSE = 0, 1, 2


def log(msg):
    print(f"steam-discord-presence: {msg}", file=sys.stderr, flush=True)


# --- AppID da Steam -> app do Discord ----------------------------------------

def load_steam_map():
    """{appid_steam: (id_discord, nome)}, com cache local de uma semana."""
    try:
        if time.time() - os.path.getmtime(CACHE_FILE) < CACHE_MAX_AGE:
            with open(CACHE_FILE) as f:
                return {k: tuple(v) for k, v in json.load(f).items()}
    except (OSError, ValueError):
        pass
    try:
        req = urllib.request.Request(DETECTABLE_URL, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=60) as r:
            apps = json.load(r)
        mapping = {}
        for app in apps:
            for sku in app.get("third_party_skus") or []:
                if sku.get("distributor") == "steam" and sku.get("id"):
                    mapping[str(sku["id"])] = (str(app["id"]), app.get("name", ""))
        os.makedirs(CACHE_DIR, exist_ok=True)
        tmp = CACHE_FILE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(mapping, f)
        os.replace(tmp, CACHE_FILE)
        log(f"lista do Discord atualizada: {len(mapping)} jogos da Steam")
        return mapping
    except Exception as e:  # sem rede: usa o cache velho, se houver
        log(f"não consegui baixar a lista do Discord ({e})")
        try:
            with open(CACHE_FILE) as f:
                return {k: tuple(v) for k, v in json.load(f).items()}
        except (OSError, ValueError):
            return {}


# --- Jogo rodando -------------------------------------------------------------

def ppid_of(pid):
    try:
        with open(f"/proc/{pid}/stat") as f:
            data = f.read()
        return int(data[data.rindex(")") + 2:].split()[1])
    except (OSError, ValueError, IndexError):
        return 0


def descends_from(pid, ancestor):
    seen = 0
    while pid > 1 and seen < 64:
        if pid == ancestor:
            return True
        pid = ppid_of(pid)
        seen += 1
    return False


def running_game(parent):
    """(appid, pid do reaper) do jogo aberto pela Steam deste gamescope, ou None."""
    found = None
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        try:
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                args = f.read().split(b"\0")
        except OSError:
            continue
        if len(args) < 3 or not args[0].endswith(b"/reaper") or args[1] != b"SteamLaunch":
            continue
        appid = next((a[6:].decode() for a in args[2:] if a.startswith(b"AppId=")), None)
        if not appid or appid == "0" or not descends_from(pid, parent):
            continue
        # O mais recente ganha se houver dois.
        if found is None or pid > found[1]:
            found = (appid, pid)
    return found


def game_has_own_rpc(reaper_pid):
    """True se algum processo do jogo está conectado ao socket do Discord.

    Jogos com Rich Presence próprio falam com o Discord sozinhos: os nativos
    direto no socket e os do Windows pela ponte do GE-Proton (bridge.exe). Nesse
    caso esta ponte sai do caminho para não duplicar a atividade.
    """
    import subprocess
    try:
        out = subprocess.run(["ss", "-xpH"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    rows = []
    for line in out.splitlines():
        f = line.split()
        if len(f) < 8 or f[0] != "u_str":
            continue
        rows.append((f[4], f[5], f[7], line))  # local, inode, inode do par, linha
    # Conexões aceitas pelo Discord: o lado dele mostra o caminho do socket.
    peers = {peer for local, _, peer, _ in rows if "/discord-ipc-" in local}
    me = os.getpid()
    for local, inode, _, line in rows:
        if inode not in peers:
            continue
        for part in line.split("pid=")[1:]:
            pid = int(part.split(",", 1)[0])
            if pid != me and descends_from(pid, reaper_pid):
                return True
    return False


# --- IPC do Discord -------------------------------------------------------------

class DiscordIPC:
    def __init__(self, client_id):
        self.client_id = client_id
        self.sock = None

    def _paths(self):
        base = [os.environ.get(v) for v in ("XDG_RUNTIME_DIR", "TMPDIR", "TMP", "TEMP")]
        base = [b for b in base if b] + ["/tmp"]
        for b in base:
            for sub in ("", "app/com.discordapp.Discord/", "snap.discord/"):
                for i in range(10):
                    yield os.path.join(b, f"{sub}discord-ipc-{i}")

    def connect(self):
        for path in self._paths():
            if not os.path.exists(path):
                continue
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(5)
            try:
                s.connect(path)
                self.sock = s
                self._send(OP_HANDSHAKE, {"v": 1, "client_id": self.client_id})
                op, data = self._recv()
                if op == OP_FRAME and data.get("evt") == "READY":
                    return True
                log(f"handshake recusado: {data}")
            except OSError:
                pass
            s.close()
            self.sock = None
        return False

    def _send(self, op, payload):
        body = json.dumps(payload).encode()
        self.sock.sendall(struct.pack("<II", op, len(body)) + body)

    def _recv(self):
        header = self._recv_exact(8)
        op, length = struct.unpack("<II", header)
        return op, json.loads(self._recv_exact(length) or b"{}")

    def _recv_exact(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise ConnectionError("Discord fechou a conexão")
            buf += chunk
        return buf

    def set_activity(self, pid, activity):
        self._send(OP_FRAME, {"cmd": "SET_ACTIVITY", "nonce": str(uuid.uuid4()),
                              "args": {"pid": pid, "activity": activity}})
        op, data = self._recv()
        if data.get("evt") == "ERROR":
            raise ConnectionError(f"SET_ACTIVITY recusado: {data.get('data')}")

    def close(self):
        if self.sock:
            try:
                self._send(OP_CLOSE, {})
            except OSError:
                pass
            self.sock.close()
            self.sock = None


# --- Laço principal -------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--parent", type=int, required=True,
                    help="PID do steam.sh: só jogos abertos por baixo dele contam")
    opts = ap.parse_args()

    steam_map = None
    current = None      # (appid, pid) publicado agora
    ipc = None
    started = 0
    stepped_aside = False

    while os.path.exists(f"/proc/{opts.parent}"):
        game = running_game(opts.parent)
        if game != current:
            if ipc:
                ipc.close()
                ipc = None
                log(f"jogo {current[0]} fechou, presença limpa")
            current = game
            stepped_aside = False
            if game:
                if steam_map is None:
                    steam_map = load_steam_map()
                app = steam_map.get(game[0])
                if app:
                    started = int(time.time())
                    ipc = DiscordIPC(app[0])
                    log(f"jogo {game[0]} → {app[1]} (app {app[0]})")
                else:
                    log(f"jogo {game[0]} não está na lista do Discord; nada a publicar")
        # Publica ao conectar; se o Discord fechar ou reiniciar, reconecta e
        # publica de novo. Com a conexão aberta a atividade continua valendo.
        own_rpc = bool(ipc and current and game_has_own_rpc(current[1]))
        if own_rpc != stepped_aside:
            stepped_aside = own_rpc
            log("o jogo tem Rich Presence próprio; saindo do caminho" if own_rpc
                else "o jogo largou o Rich Presence próprio; voltando a publicar")
        if own_rpc:
            ipc.close()
        elif ipc and current:
            try:
                if ipc.sock is None:
                    if not ipc.connect():
                        raise ConnectionError("Discord não está aberto")
                    ipc.set_activity(current[1], {"timestamps": {"start": started}})
                    log("presença publicada")
                else:
                    ipc.sock.setblocking(False)
                    try:
                        if ipc.sock.recv(1, socket.MSG_PEEK) == b"":
                            raise ConnectionError("Discord fechou a conexão")
                    except BlockingIOError:
                        pass
                    finally:
                        ipc.sock.settimeout(5)
            except (OSError, ConnectionError, ValueError) as e:
                if ipc.sock is not None:
                    log(f"conexão com o Discord perdida ({e}); tentando de novo")
                ipc.close()
        time.sleep(POLL_SECONDS)
    if ipc:
        ipc.close()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
