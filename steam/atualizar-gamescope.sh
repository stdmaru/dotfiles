#!/bin/bash
# Deixa as peças compiladas por nós na mesma versão do gamescope instalado.
# Rode depois de um pacman -Syu que atualizou o gamescope (o hook do pacman em
# pacman/gamescope-lembrete.hook avisa quando isso acontece).
#
#   1. ~/.local/opt/gamescope-patched: gamescope com os patches de
#      gamescope-patches/patches/ (ver README.md). Recompila quando a versão do
#      gamescope ou o conjunto de patches muda. Sem patches, remove a cópia.
#   2. lib32-gamescope-wsi: camada Vulkan de 32 bits; troca o pkgver do
#      PKGBUILD e instala com makepkg (pede a senha do sudo).
#
# Uso: atualizar-gamescope.sh [--forcar]   (--forcar recompila mesmo em dia)
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
forcar=0
[ "${1:-}" = "--forcar" ] && forcar=1

ver="$(pacman -Q gamescope 2>/dev/null | awk '{print $2}')"
ver="${ver%-*}"   # 3.17.1-1 -> 3.17.1
if [ -z "$ver" ]; then
    echo "gamescope não está instalado." >&2
    exit 1
fi
echo "gamescope instalado: $ver"

falhas=0

# --- 1. gamescope com os nossos patches --------------------------------------
gp="$here/gamescope-patches"
gp_prefix="$HOME/.local/opt/gamescope-patched"
gp_ver="$(cat "$gp_prefix/VERSION" 2>/dev/null || echo nenhum)"
gp_npatches="$(find "$gp/patches" -type f -name '*.patch' | wc -l)"
if [ "$gp_npatches" = 0 ]; then
    "$gp/build.sh" "$ver"
elif [ "$gp_ver" = "$ver" ] && [ "$forcar" = 0 ] &&
     [ "$("$gp/patches-id.sh")" = "$(cat "$gp_prefix/PATCHES" 2>/dev/null)" ]; then
    echo "gamescope-patched: já está em $ver com os $gp_npatches patch(es) atuais"
else
    echo "gamescope-patched: $gp_ver -> $ver, $gp_npatches patch(es) (compilando, leva alguns minutos)"
    if "$gp/build.sh" "$ver"; then
        echo "gamescope-patched: ok"
    else
        falhas=1
        echo "gamescope-patched: FALHOU. A versão anterior ($gp_ver) continua instalada." >&2
        echo "  Se um patch não aplicou, veja se a correção já entrou na $ver (o topo" >&2
        echo "  de cada patch diz onde está upstream): se entrou, apague o arquivo;" >&2
        echo "  se não, adapte-o (gamescope-patches/patches/)." >&2
    fi
fi

# --- 2. camada WSI de 32 bits ------------------------------------------------
pkg="$here/lib32-gamescope-wsi"
lib32_ver="$(pacman -Q lib32-gamescope-wsi 2>/dev/null | awk '{print $2}')"
lib32_ver="${lib32_ver%-*}"
# Pacotes antigos exigiam gamescope=<versão> e travavam o pacman -Syu.
pinned=0
pacman -Qi lib32-gamescope-wsi 2>/dev/null | grep -q 'gamescope=' && pinned=1
if [ "$lib32_ver" = "$ver" ] && [ "$pinned" = 0 ] && [ "$forcar" = 0 ]; then
    echo "lib32-gamescope-wsi: já está em $ver"
else
    echo "lib32-gamescope-wsi: ${lib32_ver:-nenhum} -> $ver"
    if [ "$lib32_ver" != "$ver" ]; then
        sed -i -e "s/^pkgver=.*/pkgver=$ver/" -e "s/^pkgrel=.*/pkgrel=1/" "$pkg/PKGBUILD"
    fi
    if (cd "$pkg" && makepkg -Csri --noconfirm); then
        rm -f "$pkg"/*.pkg.tar.zst
        echo "lib32-gamescope-wsi: ok"
    else
        falhas=1
        echo "lib32-gamescope-wsi: FALHOU (veja a saída do makepkg acima)." >&2
    fi
fi

if [ "$falhas" = 0 ]; then
    echo "Tudo na versão $ver."
    if ! git -C "$here" diff --quiet -- "$pkg/PKGBUILD" 2>/dev/null; then
        echo "O PKGBUILD mudou: lembre de commitar (steam/lib32-gamescope-wsi/PKGBUILD)."
    fi
fi
exit "$falhas"
