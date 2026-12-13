#!/bin/bash
# Compila o gamescope com nvidia-gbm-scanout.patch e instala em
# ~/.local/opt/gamescope-gbm (o gamescope do sistema não é tocado).
#
# Por quê: na NVIDIA, os buffers que o gamescope aloca pelo Vulkan para ir à
# tela não ficam contíguos na memória da GPU, e no backend DRM (numa TTY) acima
# de ~1440p a tela mostra lixo, pedaços de outros buffers e pisca. O patch
# (antheas, github.com/antheas/gamescope commit fa6f7f25, adaptado à 3.17.1)
# aloca esses buffers por GBM, como o Hyprland/KWin. Bug da NVIDIA:
# forums.developer.nvidia.com/t/295314 (sem correção no driver até 620.85).
#
# Uso: ./build.sh [versão]   (padrão: a versão do gamescope instalado)
# O ~/steamos/steam.sh usa o binário daqui só no modo DRM, se existir.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
ver="${1:-$(pacman -Q gamescope | awk '{print $2}' | cut -d- -f1)}"
prefix="$HOME/.local/opt/gamescope-gbm"
src="$(mktemp -d)"
trap 'rm -rf "$src"' EXIT

git clone -q --depth 1 --branch "$ver" --recurse-submodules --shallow-submodules \
    https://github.com/ValveSoftware/gamescope.git "$src/gamescope"
cd "$src/gamescope"
git apply "$here/nvidia-gbm-scanout.patch"
meson setup build --buildtype=release --prefix="$prefix" \
    -Dforce_fallback_for=stb,libliftoff,wlroots,vkroots,libdisplay-info \
    -Dpipewire=enabled -Denable_openvr_support=false -Denable_tests=false
ninja -C build
# Instala ao lado e troca no fim: se algo falhar, a versão anterior fica.
rm -rf "$prefix.new"
meson install -C build --destdir "$src/root"
mv "$src/root$prefix" "$prefix.new"
rm -rf "$prefix"
mv "$prefix.new" "$prefix"
echo "$ver" >"$prefix/VERSION"
echo "instalado: $prefix/bin/gamescope ($ver + patch GBM)"
