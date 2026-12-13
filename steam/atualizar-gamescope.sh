#!/bin/bash
# Deixa as peças compiladas por nós na mesma versão do gamescope instalado.
# Rode depois de um pacman -Syu que atualizou o gamescope (o hook do pacman em
# pacman/gamescope-lembrete.hook avisa quando isso acontece).
#
#   1. ~/.local/opt/gamescope-gbm: gamescope com o patch de scanout por GBM
#      (TV em 4K no modo DRM, ver README.md). Compila com gamescope-gbm/build.sh.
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

# --- 1. gamescope com patch GBM ----------------------------------------------
gbm_ver="$(cat "$HOME/.local/opt/gamescope-gbm/VERSION" 2>/dev/null || echo nenhum)"
if [ "$gbm_ver" = "$ver" ] && [ "$forcar" = 0 ]; then
    echo "gamescope-gbm: já está em $ver"
else
    echo "gamescope-gbm: $gbm_ver -> $ver (compilando, leva alguns minutos)"
    if "$here/gamescope-gbm/build.sh" "$ver"; then
        echo "gamescope-gbm: ok"
    else
        falhas=1
        echo "gamescope-gbm: FALHOU. A versão anterior ($gbm_ver) continua instalada." >&2
        echo "  Se o patch não aplicou, ele precisa ser adaptado à $ver" >&2
        echo "  (gamescope-gbm/nvidia-gbm-scanout.patch). Enquanto isso, o modo DRM" >&2
        echo "  em 4K usa o gamescope antigo, e o aninhado no Hyprland não muda." >&2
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
