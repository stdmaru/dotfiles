#!/usr/bin/env bash
# Desliga o steam-tfp-shim do script da Steam e apaga a biblioteca instalada.
#
# Uso: ./uninstall.sh [--script CAMINHO]
#   --script CAMINHO  script que lança a Steam no gamescope (padrão: ~/steamos/steam.sh)

set -euo pipefail

script="$HOME/steamos/steam.sh"
libdir="$HOME/.local/lib/steam-tfp-shim"
legacy_lib="$HOME/.local/lib/steam-tfp-shim.so"

while [ $# -gt 0 ]; do
    case "$1" in
        --script) script="${2:?--script precisa de um caminho}"; shift ;;
        -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Opção desconhecida: $1" >&2; exit 1 ;;
    esac
    shift
done

RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[0;33m' NC='\033[0m'
ok() { printf "[  ${GREEN}OK${NC}  ] %s\n" "$1"; }
warn() { printf "[ ${YELLOW}WARN${NC} ] %s\n" "$1"; }
fail() { printf "[${RED}FALHA!${NC}] %s\n" "$1" >&2; exit 1; }

if [ -f "$script" ]; then
    tmp="$(mktemp)"
    trap 'rm -f "$tmp"' EXIT
    awk '
        /^# >>> steam-tfp-shim/ { skip = 1; next }
        /^# <<< steam-tfp-shim/ { skip = 0; drop_blank = 1; next }
        skip { next }
        /^# NVIDIA: o driver não oferece GLX_EXT_texture_from_pixmap/ { legacy = 1; next }
        legacy && /^export STEAM_TFP_SHIM_DEBUG=/ { legacy = 0; drop_blank = 1; next }
        legacy { next }
        drop_blank && /^[[:space:]]*$/ { drop_blank = 0; next }
        { drop_blank = 0; print }
    ' "$script" > "$tmp"
    sed -i -E 's#^([[:space:]]*--[[:space:]]+)env LD_PRELOAD="\$STEAM_PRELOAD" #\1#' "$tmp"
    bash -n "$tmp" || fail "O script resultante tem erro de sintaxe; $script não foi alterado."
    if cmp -s "$tmp" "$script"; then
        ok "Nada a desfazer em $script"
    else
        cat "$tmp" > "$script"
        ok "Shim desligado em $script"
    fi
else
    warn "Script $script não encontrado; pulando."
fi

if [ -d "$libdir" ] || [ -f "$legacy_lib" ]; then
    rm -rf "$libdir" "$legacy_lib"
    ok "Biblioteca removida ($libdir)"
else
    ok "Biblioteca já não estava instalada"
fi
echo "Reabra a Steam no gamescope para valer."
