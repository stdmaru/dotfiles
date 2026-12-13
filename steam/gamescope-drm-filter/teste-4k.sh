#!/bin/bash
# Testa, na TV em 4K com o gamescope direto na tela (numa TTY, sem Hyprland),
# quais formatos/modificadores de scanout mostram a imagem sem defeito.
# Cada variante abre o gamescope com o vkcube (1080p ampliado para 4K, como a
# Steam) por PASSO segundos; no início da variante N tocam N bipes.
# Uso (na TTY, com a Steam fechada): ./teste-4k.sh

here="$(cd "$(dirname "$0")" && pwd)"
FILTER="$here/gamescope-drm-filter.so"
PASSO=15
SOM=/usr/share/sounds/freedesktop/stereo/bell.oga
LOG="${XDG_CACHE_HOME:-$HOME/.cache}/gamescope-teste-4k.log"
: >"$LOG"

bipes() {
    for _ in $(seq "$1"); do
        for s in $(pactl list short sinks | cut -f2); do
            paplay --device="$s" "$SOM" 2>/dev/null &
        done
        sleep 0.6
    done
}

# nome | GAMESCOPE_DRM_FORMATS | GAMESCOPE_DRM_MODIFIERS | GAMESCOPE_DRM_CONNECTOR_PROPS
# NVIDIA: NV_CONNECTOR_OUTPUT_BPC 2=8 bits 3=10 bits; NV_CONNECTOR_COLOR_FORMAT 1=RGB 2=YCbCr422
variantes=(
    "sem filtro (referência)|||"
    "sinal 8 bits|||NV_CONNECTOR_OUTPUT_BPC=2"
    "sinal 8 bits RGB|||NV_CONNECTOR_OUTPUT_BPC=2,NV_CONNECTOR_COLOR_FORMAT=1"
    "sinal 8 bits RGB + buffer 8 bits|XR24,AR24||NV_CONNECTOR_OUTPUT_BPC=2,NV_CONNECTOR_COLOR_FORMAT=1"
    "sinal YCbCr422|||NV_CONNECTOR_COLOR_FORMAT=2"
    "sinal 10 bits RGB (deve falhar)|||NV_CONNECTOR_OUTPUT_BPC=3,NV_CONNECTOR_COLOR_FORMAT=1"
)

for i in "${!variantes[@]}"; do
    n=$((i + 1))
    IFS='|' read -r nome fmts mods cprops <<<"${variantes[$i]}"
    echo "$(date +%T) variante $n: $nome" | tee -a "$LOG"
    bipes "$n"
    GAMESCOPE_DRM_FORMATS="$fmts" GAMESCOPE_DRM_MODIFIERS="$mods" \
        GAMESCOPE_DRM_CONNECTOR=HDMI-A-1 GAMESCOPE_DRM_CONNECTOR_PROPS="$cprops" \
        GAMESCOPE_DRM_FILTER_DEBUG=1 LD_PRELOAD="$FILTER" \
        timeout -s INT "$PASSO" gamescope --backend drm -O HDMI-A-1 -W 3840 -H 2160 -r 60 \
        -w 1920 -h 1080 -- vkcube >>"$LOG" 2>&1
    sleep 2
done
echo "$(date +%T) fim" | tee -a "$LOG"
for _ in 1 2 3; do bipes 1; sleep 0.2; done
