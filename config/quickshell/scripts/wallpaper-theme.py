#!/usr/bin/env python3
"""Gera os temas "wallpaper" do shell a partir das cores do papel de parede.

Uso: wallpaper-theme.py SAÍDA.json [IMAGEM_OU_VÍDEO]

Sem caminho, usa o papel de parede atual do waywallen (last_wallpaper em
~/.config/waywallen/config.toml). Imagens, gifs e vídeos passam pelo ffmpeg,
que entrega um quadro pequeno em RGB; o resto é Python puro.

A paleta é montada em OKLCH: o matiz dominante do papel de parede (pesado
pela saturação) colore levemente as superfícies e vira o acento principal; o
segundo matiz mais forte vira o acento secundário. Vermelho, amarelo e verde
mantêm o matiz para continuarem dizendo erro, aviso e sucesso. A saída tem os
mesmos papéis de cor de config/Themes.qml, nas versões escura e clara.

Se a fonte e a data de modificação não mudaram desde a última execução, não
refaz nada.
"""

import json
import math
import os
import sqlite3
import subprocess
import sys
import tomllib

SAMPLE_W, SAMPLE_H = 96, 54


# ---- Fonte do papel de parede ----

def waywallen_source():
    config = os.path.expanduser("~/.config/waywallen/config.toml")
    database = os.path.expanduser("~/.local/share/waywallen/waywallen-v2.db")
    try:
        with open(config, "rb") as f:
            item_id = int(tomllib.load(f)["global"]["last_wallpaper"])
        db = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
        try:
            row = db.execute(
                "select library.path, item.path, item.preview_path, item.type "
                "from item join library on library.id = item.library_id where item.id = ?",
                (item_id,)).fetchone()
        finally:
            db.close()
    except (OSError, KeyError, ValueError, sqlite3.Error, tomllib.TOMLDecodeError):
        return None
    if not row:
        return None
    root, path, preview, kind = row
    candidates = [path, preview] if kind in ("video", "image", "gif") else [preview, path]
    for relative in candidates:
        if not relative:
            continue
        full = relative if os.path.isabs(relative) else os.path.join(root, relative)
        if os.path.isfile(full):
            return full
    return None


def sample_pixels(path):
    # Um quadro (a 1 s nos vídeos, para fugir de abertura em preto).
    is_video = path.lower().endswith((".mp4", ".webm", ".mkv", ".mov", ".avi"))
    command = ["ffmpeg", "-v", "error", "-nostdin"]
    if is_video:
        command += ["-ss", "1"]
    command += ["-i", path, "-frames:v", "1",
                "-vf", f"scale={SAMPLE_W}:{SAMPLE_H}:flags=area",
                "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
    data = subprocess.run(command, capture_output=True, timeout=30, check=True).stdout
    if len(data) < 3:
        raise RuntimeError("ffmpeg não devolveu pixels")
    return [tuple(data[i:i + 3]) for i in range(0, len(data) - 2, 3)]


# ---- Cor: sRGB <-> OKLab/OKLCH ----

def to_linear(c):
    c /= 255
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def from_linear(c):
    c = 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055
    return c


def rgb_to_oklch(rgb):
    r, g, b = (to_linear(c) for c in rgb)
    l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1 / 3)
    m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1 / 3)
    s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1 / 3)
    L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return L, math.hypot(a, bb), math.degrees(math.atan2(bb, a)) % 360


def oklch_to_linear(L, C, h):
    a = C * math.cos(math.radians(h))
    b = C * math.sin(math.radians(h))
    l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)


def oklch_hex(L, C, h, alpha=None):
    # Reduz a saturação até a cor caber no sRGB.
    for _ in range(40):
        rgb = oklch_to_linear(L, C, h)
        if all(-1e-4 <= c <= 1 + 1e-4 for c in rgb):
            break
        C *= 0.9
    rgb = [round(max(0.0, min(1.0, from_linear(max(0.0, c)))) * 255) for c in rgb]
    digits = "".join(f"{c:02x}" for c in rgb)
    return f"#{alpha:02x}{digits}" if alpha is not None else f"#{digits}"


# ---- Análise do papel de parede ----

def hue_distance(a, b):
    d = abs(a - b) % 360
    return min(d, 360 - d)


def analyze(pixels):
    bins = [0.0] * 36
    sums = [[0.0, 0.0] for _ in range(36)]
    lightness = 0.0
    for rgb in pixels:
        L, C, h = rgb_to_oklch(rgb)
        lightness += L
        # Pixels muito escuros ou estourados quase não dizem a cor.
        weight = C * max(0.0, 1 - abs(L - 0.55) / 0.55) ** 0.5
        if C < 0.015 or weight <= 0:
            continue
        index = int(h // 10) % 36
        bins[index] += weight
        sums[index][0] += weight * math.cos(math.radians(h))
        sums[index][1] += weight * math.sin(math.radians(h))

    total = sum(bins)
    average_lightness = lightness / max(1, len(pixels))
    if total < 0.5:
        # Papel de parede quase cinza: acentos azulados discretos.
        return {"primary": 265.0, "secondary": 320.0, "tertiary": 220.0, "chroma": 0.4,
                "lightness": average_lightness}

    # Janelas de três faixas (30°) dão picos mais estáveis que faixas soltas.
    smooth = [bins[i - 1] + bins[i] + bins[(i + 1) % 36] for i in range(36)]

    def peak_hue(center):
        x = sum(sums[(center + k) % 36][0] for k in (-1, 0, 1))
        y = sum(sums[(center + k) % 36][1] for k in (-1, 0, 1))
        return math.degrees(math.atan2(y, x)) % 360

    order = sorted(range(36), key=lambda i: smooth[i], reverse=True)
    primary = peak_hue(order[0])
    secondary = None
    for i in order[1:]:
        hue = peak_hue(i)
        if hue_distance(hue, primary) >= 45 and smooth[i] >= 0.12 * smooth[order[0]]:
            secondary = hue
            break
    if secondary is None:
        secondary = (primary + 55) % 360
    tertiary = None
    for i in order[1:]:
        hue = peak_hue(i)
        if (hue_distance(hue, primary) >= 35 and hue_distance(hue, secondary) >= 35
                and smooth[i] >= 0.08 * smooth[order[0]]):
            tertiary = hue
            break
    if tertiary is None:
        tertiary = (primary - 35) % 360

    # Quão colorido é o papel de parede (0..1): acentos mais ou menos vivos.
    colorfulness = min(1.0, total / (0.025 * len(pixels)))
    return {"primary": primary, "secondary": secondary, "tertiary": tertiary,
            "chroma": 0.55 + 0.45 * colorfulness, "lightness": average_lightness}


# ---- Paletas ----

RED, PEACH, YELLOW, GREEN = 22.0, 55.0, 88.0, 145.0


def build(info, dark):
    p, s, t, k = info["primary"], info["secondary"], info["tertiary"], info["chroma"]
    # Quanto o papel de parede tinge as superfícies e o texto (as cifras de
    # croma abaixo foram pensadas para 1).
    tint = 1.35 * k

    def surface(L, C=0.02):
        return oklch_hex(L, C * tint, p)

    def accent(L, C, h):
        return oklch_hex(L, C * (0.75 + 0.3 * k), h)

    if dark:
        crust_L = 0.17
        colors = {
            "crust": surface(crust_L, 0.016), "mantle": surface(0.20, 0.018), "base": surface(0.235),
            "surface0": surface(0.31, 0.025), "surface1": surface(0.37, 0.026), "surface2": surface(0.44, 0.026),
            "outline": surface(0.30, 0.022), "baseHover": surface(0.265), "basePressed": surface(0.28),
            "surface0Hover": surface(0.345, 0.026),
            "overlay0": surface(0.58, 0.03), "overlay1": surface(0.65, 0.03), "subtext0": surface(0.79, 0.03),
            "text": surface(0.91, 0.025), "textStrong": surface(0.985, 0.008), "barText": surface(0.80, 0.012),
            "blue": accent(0.80, 0.12, p), "lavender": accent(0.86, 0.08, p),
            "sapphire": accent(0.80, 0.11, t), "sky": accent(0.85, 0.09, s),
            "mauve": accent(0.79, 0.12, s),
            "red": accent(0.76, 0.14, RED), "yellow": accent(0.88, 0.11, YELLOW),
            "peach": accent(0.82, 0.13, PEACH),
            "green": accent(0.84, 0.13, GREEN),
        }
        colors["scrim"] = oklch_hex(0.10, 0.02, p, 0x72)
        colors["scrimStrong"] = oklch_hex(0.08, 0.02, p, 0xaa)
    else:
        colors = {
            "crust": surface(0.925, 0.014), "mantle": surface(0.948, 0.012), "base": surface(0.968, 0.010),
            "surface0": surface(0.89, 0.02), "surface1": surface(0.85, 0.022), "surface2": surface(0.80, 0.024),
            "outline": surface(0.90, 0.016), "baseHover": surface(0.945, 0.012), "basePressed": surface(0.925, 0.014),
            "surface0Hover": surface(0.87, 0.02),
            "overlay0": surface(0.69, 0.03), "overlay1": surface(0.62, 0.03), "subtext0": surface(0.50, 0.04),
            "text": surface(0.37, 0.045), "textStrong": surface(0.24, 0.03), "barText": surface(0.45, 0.03),
            "blue": accent(0.53, 0.16, p), "lavender": accent(0.60, 0.14, p),
            "sapphire": accent(0.56, 0.12, t), "sky": accent(0.58, 0.12, s),
            "mauve": accent(0.50, 0.16, s),
            "red": accent(0.54, 0.19, RED), "yellow": accent(0.64, 0.14, YELLOW - 15),
            "peach": accent(0.60, 0.17, PEACH - 5),
            "green": accent(0.56, 0.15, GREEN),
        }
        colors["scrim"] = oklch_hex(0.37, 0.045, p, 0x40)
        colors["scrimStrong"] = oklch_hex(0.37, 0.045, p, 0x70)
    return colors


def main():
    if len(sys.argv) < 2:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    output = sys.argv[1]
    source = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else waywallen_source()
    if not source or not os.path.isfile(source):
        print("papel de parede não encontrado", file=sys.stderr)
        return 1

    mtime = os.path.getmtime(source)
    try:
        with open(output) as f:
            previous = json.load(f)
        if previous.get("source") == source and previous.get("mtime") == mtime and previous.get("version") == 3:
            return 0
    except (OSError, ValueError):
        pass

    info = analyze(sample_pixels(source))
    result = {
        "version": 3,
        "source": source,
        "mtime": mtime,
        "hues": {key: round(info[key], 1) for key in ("primary", "secondary", "tertiary")},
        "wallpaperDark": info["lightness"] < 0.55,
        "dark": build(info, True),
        "light": build(info, False),
    }
    os.makedirs(os.path.dirname(output) or ".", exist_ok=True)
    temporary = output + ".tmp"
    with open(temporary, "w") as f:
        json.dump(result, f, indent=2)
    os.replace(temporary, output)
    return 0


if __name__ == "__main__":
    sys.exit(main())
