#!/usr/bin/env python3
"""Acha (e, se pedido, apaga) sobras da Steam de jogos que não estão mais instalados.

Sobras procuradas, em cada biblioteca da Steam:
  steamapps/shadercache/<id>   caches de shader: a Steam não apaga ao desinstalar.
  steamapps/compatdata/<id>    prefixos do Proton: a Steam apaga ao desinstalar,
                               mas sobram se o jogo sumiu por fora da Steam.

Um id conta como instalado se:
  - tem appmanifest numa biblioteca acessível;
  - está listado em libraryfolders.vdf numa biblioteca INACESSÍVEL (disco
    desmontado): na dúvida, fica protegido;
  - é um atalho de jogo não-Steam que ainda existe (shortcuts.vdf).
O prefixo 0 (de uso interno da Steam) nunca é tocado.

Uso:
  steam-limpeza.py                      lista o que sobrou (não apaga nada)
  steam-limpeza.py --apagar-caches      apaga os caches de shader órfãos
  steam-limpeza.py --apagar-prefixo ID  apaga um prefixo órfão; antes mostra e
                                        guarda os possíveis saves num .tar.gz
"""

import argparse
import datetime
import glob
import os
import re
import shutil
import subprocess
import sys
import tarfile

STEAM_ROOT = os.path.realpath(os.path.expanduser("~/.local/share/Steam"))
BACKUP_DIR = os.path.expanduser("~/steam-saves-backup")

# Onde jogos do Windows costumam guardar saves dentro do prefixo.
SAVE_DIRS = [
    "AppData/Roaming", "AppData/Local", "AppData/LocalLow",
    "Documents", "Saved Games",
]
# Coisas do Wine/Proton/DXVK que não são saves.
NOT_SAVES = {"Microsoft", "Temp", "dxvk", "vkd3d", "openvr", "Packages", "D3DSCache",
             "My Music", "My Pictures", "My Videos", "Downloads", "Templates"}


def human(n):
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1024 or unit == "TB":
            return f"{n:.1f} {unit}" if unit != "B" else f"{n} B"
        n /= 1024


def du(path):
    total = 0
    for dirpath, _, files in os.walk(path, onerror=lambda e: None):
        for f in files:
            try:
                total += os.lstat(os.path.join(dirpath, f)).st_size
            except OSError:
                pass
    return total


def read_libraries():
    """[(caminho, acessível, ids listados pela Steam)]."""
    vdf = os.path.join(STEAM_ROOT, "steamapps/libraryfolders.vdf")
    text = open(vdf, errors="replace").read()
    libs = []
    for block in re.split(r'\n\t"\d+"\n', text)[1:]:
        m = re.search(r'"path"\s+"([^"]+)"', block)
        if not m:
            continue
        apps = re.search(r'"apps"\s*\{([^}]*)\}', block)
        ids = set(re.findall(r'"(\d+)"\s+"\d+"', apps.group(1))) if apps else set()
        path = m.group(1)
        libs.append((path, os.path.isdir(os.path.join(path, "steamapps")), ids))
    return libs


def read_shortcuts():
    """{id: nome} dos atalhos não-Steam de todos os usuários."""
    found = {}
    for f in glob.glob(os.path.join(STEAM_ROOT, "userdata/*/config/shortcuts.vdf")):
        data = open(f, "rb").read()
        for m in re.finditer(rb"\x02appid\x00(.{4})", data, re.S | re.I):
            sid = str(int.from_bytes(m.group(1), "little"))
            name = re.search(rb"\x01appname\x00([^\x00]*)", data[m.end():m.end() + 512], re.I)
            found[sid] = name.group(1).decode(errors="replace") if name else "?"
    return found


def collect():
    libs = read_libraries()
    installed = {}       # id -> nome
    protected = {}       # id -> caminho da biblioteca desmontada
    for path, ok, ids in libs:
        if ok:
            for m in glob.glob(os.path.join(path, "steamapps/appmanifest_*.acf")):
                t = open(m, errors="replace").read()
                aid = re.search(r'"appid"\s+"(\d+)"', t)
                name = re.search(r'"name"\s+"([^"]*)"', t)
                if aid:
                    installed[aid.group(1)] = name.group(1) if name else "?"
        else:
            for aid in ids:
                protected.setdefault(aid, path)
    shortcuts = read_shortcuts()

    leftovers = {"shadercache": [], "compatdata": []}
    seen = set()
    for path, ok, _ in libs:
        if not ok:
            continue
        for kind in leftovers:
            base = os.path.join(path, "steamapps", kind)
            real = os.path.realpath(base)
            if not os.path.isdir(base) or real in seen:
                continue
            seen.add(real)
            for aid in os.listdir(base):
                if not aid.isdigit() or aid == "0":
                    continue
                if aid in installed or aid in shortcuts:
                    continue
                full = os.path.join(real, aid)
                leftovers[kind].append({
                    "id": aid, "path": full, "size": du(full),
                    "protected": protected.get(aid),
                    "shortcut": int(aid) > 2**31,
                })
    return libs, leftovers


def save_candidates(prefix):
    """[(caminho relativo ao prefixo, tamanho)] de pastas que parecem saves."""
    user = os.path.join(prefix, "pfx/drive_c/users/steamuser")
    found = []
    for rel in SAVE_DIRS:
        base = os.path.join(user, rel)
        if not os.path.isdir(base):
            continue
        for name in sorted(os.listdir(base)):
            full = os.path.join(base, name)
            if name in NOT_SAVES or os.path.islink(full) or not os.path.isdir(full):
                continue
            size = du(full)
            if size > 0:
                found.append((os.path.relpath(full, prefix), size))
    return found


def steam_running():
    return subprocess.run(["pgrep", "-x", "steam"], capture_output=True).returncode == 0


def show(libs, leftovers):
    down = [p for p, ok, _ in libs if not ok]
    if down:
        print("Bibliotecas inacessíveis (jogos registrados nelas ficam protegidos):")
        for p in down:
            print(f"  {p}")
        print()
    total = 0
    for kind, label in (("shadercache", "Caches de shader"), ("compatdata", "Prefixos do Proton")):
        items = sorted(leftovers[kind], key=lambda x: -x["size"])
        print(f"{label} sem jogo instalado:")
        if not items:
            print("  nenhum")
        for it in items:
            note = ""
            if it["protected"]:
                note = f"  (protegido: registrado em {it['protected']})"
            elif it["shortcut"]:
                note = "  (atalho não-Steam que não existe mais)"
            if not it["protected"]:
                total += it["size"]
            print(f"  {human(it['size']):>9}  {it['id']:>11}  {it['path']}{note}")
        print()
    print(f"Pode ser liberado: {human(total)} (fora os protegidos)")


def delete_caches(leftovers):
    freed = 0
    for it in leftovers["shadercache"]:
        if it["protected"]:
            continue
        shutil.rmtree(it["path"])
        freed += it["size"]
        print(f"apagado: {it['path']} ({human(it['size'])})")
    print(f"Liberado: {human(freed)}")


def delete_prefix(leftovers, aid):
    it = next((x for x in leftovers["compatdata"] if x["id"] == aid), None)
    if it is None:
        sys.exit(f"{aid} não é um prefixo órfão (jogo instalado, atalho ativo ou inexistente).")
    if it["protected"]:
        sys.exit(f"{aid} está registrado em {it['protected']}, que está desmontada. "
                 "Monte o disco ou desinstale o jogo pela Steam antes.")
    if steam_running():
        print("Aviso: a Steam está aberta. Se esse jogo estiver rodando, feche-o antes.")
    saves = save_candidates(it["path"])
    print(f"Prefixo {aid}: {it['path']} ({human(it['size'])})")
    if saves:
        print("Possíveis saves dentro dele:")
        for rel, size in saves:
            print(f"  {human(size):>9}  {rel}")
    else:
        print("Nenhuma pasta com cara de save encontrada.")
    if input("Apagar este prefixo? [s/N] ").strip().lower() not in ("s", "sim"):
        print("Nada foi apagado.")
        return
    if saves:
        os.makedirs(BACKUP_DIR, exist_ok=True)
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        out = os.path.join(BACKUP_DIR, f"{aid}-{stamp}.tar.gz")
        with tarfile.open(out, "w:gz") as tar:
            for rel, _ in saves:
                tar.add(os.path.join(it["path"], rel), arcname=rel)
        print(f"saves guardados em {out}")
    shutil.rmtree(it["path"])
    print(f"apagado: {it['path']}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--apagar-caches", action="store_true",
                    help="apaga os caches de shader órfãos (não protegidos)")
    ap.add_argument("--apagar-prefixo", metavar="ID",
                    help="apaga um prefixo órfão, guardando antes os possíveis saves")
    opts = ap.parse_args()

    libs, leftovers = collect()
    if opts.apagar_caches:
        delete_caches(leftovers)
    elif opts.apagar_prefixo:
        delete_prefix(leftovers, opts.apagar_prefixo)
    else:
        show(libs, leftovers)


if __name__ == "__main__":
    main()
