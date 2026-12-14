#!/bin/bash
# Compila o gamescope da versão instalada com os patches de patches/ e instala
# em ~/.local/opt/gamescope-patched (o gamescope do sistema não é tocado).
#
# Os patches são todos os *.patch dentro de patches/ (subpastas incluídas),
# aplicados em ordem alfabética do caminho: o prefixo numérico decide a ordem.
# Cada patch explica no topo o que corrige e onde está a correção upstream;
# quando ela entrar numa versão oficial, apague o arquivo e rode de novo.
# Sem nenhum patch, a cópia instalada é removida e o ~/steamos/steam.sh volta
# a usar o gamescope do sistema.
#
# Uso: ./build.sh [versão]   (padrão: a versão do gamescope instalado)
# Quem chama normalmente é o ../atualizar-gamescope.sh.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
ver="${1:-$(pacman -Q gamescope | awk '{print $2}' | cut -d- -f1)}"
prefix="$HOME/.local/opt/gamescope-patched"

mapfile -t patches < <(find "$here/patches" -type f -name '*.patch' | LC_ALL=C sort)

if [ "${#patches[@]}" -eq 0 ]; then
    rm -rf "$prefix"
    echo "nenhum patch em $here/patches: removido $prefix, vale o gamescope do sistema"
    exit 0
fi

src="$(mktemp -d)"
trap 'rm -rf "$src"' EXIT

git clone -q --depth 1 --branch "$ver" --recurse-submodules --shallow-submodules \
    -c advice.detachedHead=false \
    https://github.com/ValveSoftware/gamescope.git "$src/gamescope"
cd "$src/gamescope"
for p in "${patches[@]}"; do
    echo "aplicando ${p#"$here/"}"
    git apply "$p"
done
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
"$here/patches-id.sh" >"$prefix/PATCHES"
echo "instalado: $prefix/bin/gamescope ($ver + ${#patches[@]} patch(es))"
