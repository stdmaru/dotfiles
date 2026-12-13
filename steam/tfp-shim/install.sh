#!/usr/bin/env bash
# Compila e instala o steam-tfp-shim e o liga no script que abre a Steam no
# gamescope. Pode rodar de novo à vontade (atualiza a biblioteca e o bloco).
#
# Uso: ./install.sh [--script CAMINHO] [--debug]
#   --script CAMINHO  script que lança a Steam no gamescope (padrão: ~/steamos/steam.sh)
#   --debug           deixa o log de diagnóstico ligado (STEAM_TFP_SHIM_DEBUG=1)

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$HOME/steamos/steam.sh"
debug=0
prefix="$HOME/.local"
libdir="$prefix/lib/steam-tfp-shim"
lib="$libdir/x86_64/steam-tfp-shim.so"
legacy_lib="$prefix/lib/steam-tfp-shim.so"   # versões antigas: um .so só

while [ $# -gt 0 ]; do
    case "$1" in
        --script) script="${2:?--script precisa de um caminho}"; shift ;;
        --debug) debug=1 ;;
        -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Opção desconhecida: $1" >&2; exit 1 ;;
    esac
    shift
done

RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[0;33m' NC='\033[0m'
ok() { printf "[  ${GREEN}OK${NC}  ] %s\n" "$1"; }
warn() { printf "[ ${YELLOW}WARN${NC} ] %s\n" "$1"; }
fail() { printf "[${RED}FALHA!${NC}] %s\n" "$1" >&2; exit 1; }

# --- Biblioteca ---------------------------------------------------------------

command -v cc >/dev/null || fail "Compilador C não encontrado (instale gcc)."
for header in X11/Xlib-xcb.h X11/extensions/Xdamage.h xcb/shm.h xcb/dri3.h GL/glxext.h vulkan/vulkan.h linux/dma-buf.h; do
    printf '#include <%s>\n' "$header" | cc -E -x c - >/dev/null 2>&1 \
        || fail "Cabeçalho $header não encontrado (pacotes libx11, libxdamage, libxcb, mesa, vulkan-headers, linux-api-headers)."
done
make -s -C "$here" PREFIX="$prefix" install || fail "Falha ao compilar o shim."
ok "Biblioteca instalada em $libdir/{x86_64,i686}/"

# --- Script da Steam -----------------------------------------------------------

if [ ! -f "$script" ]; then
    warn "Script $script não encontrado: ligue o shim à mão, pondo"
    warn "  LD_PRELOAD=\"$lib\" no comando da Steam (só nele, não no gamescope)."
    exit 0
fi

# Comando da Steam dentro do gamescope: a linha que começa com "--".
grep -qE '^[[:space:]]*--[[:space:]]+.*steam' "$script" \
    || fail "Não achei a linha '-- .../steam' em $script."

backup="$script.bak-tfp-shim"
[ -f "$backup" ] || cp -p "$script" "$backup"

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

# Tira um bloco anterior (com ou sem marcadores) para reescrever do zero.
awk '
    /^# >>> steam-tfp-shim/ { skip = 1; next }
    /^# <<< steam-tfp-shim/ { skip = 0; drop_blank = 1; next }
    skip { next }
    # Bloco da primeira versão, sem marcadores.
    /^# NVIDIA: o driver não oferece GLX_EXT_texture_from_pixmap/ { legacy = 1; next }
    legacy && /^export STEAM_TFP_SHIM_DEBUG=/ { legacy = 0; drop_blank = 1; next }
    legacy { next }
    drop_blank && /^[[:space:]]*$/ { drop_blank = 0; next }
    { drop_blank = 0; print }
' "$script" > "$tmp"

block="$(cat <<EOF
# >>> steam-tfp-shim (gerado por $here/install.sh)
# NVIDIA: o driver não oferece GLX_EXT_texture_from_pixmap no Xwayland, e sem
# ela os menus/notificações da Steam ficam com fundo preto. O shim implementa a
# extensão no steamwebhelper. Desfazer: $here/uninstall.sh
# \$PLATFORM (literal: quem expande é o ld.so) escolhe x86_64/ ou i686/: os
# processos 32 bits da Steam carregam uma biblioteca vazia em vez de avisar
# "wrong ELF class".
TFP_SHIM_DIR="$libdir"
STEAM_PRELOAD="\${LD_PRELOAD:-}"
[ -f "\$TFP_SHIM_DIR/x86_64/steam-tfp-shim.so" ] && STEAM_PRELOAD="\${STEAM_PRELOAD:+\$STEAM_PRELOAD:}\$TFP_SHIM_DIR/"'\$PLATFORM'"/steam-tfp-shim.so"
$( [ "$debug" = 1 ] && echo 'export STEAM_TFP_SHIM_DEBUG=1' || echo '# export STEAM_TFP_SHIM_DEBUG=1   # log de diagnóstico nos logs da Steam' )
# <<< steam-tfp-shim
EOF
)"

# Bloco antes da chamada do gamescope (ou do setcap que a precede).
awk -v block="$block" '
    !done && (/^[[:space:]]*setcap .*gamescope/ || /^[[:space:]]*(exec[[:space:]]+)?gamescope[[:space:]]/) {
        print block; print ""; done = 1
    }
    { print }
    END { if (!done) exit 1 }
' "$tmp" > "$tmp.new" || fail "Não achei a chamada do gamescope em $script."
mv "$tmp.new" "$tmp"

# LD_PRELOAD só no comando da Steam, não no gamescope.
if ! grep -qE '^[[:space:]]*--[[:space:]]+env LD_PRELOAD="\$STEAM_PRELOAD"' "$tmp"; then
    sed -i -E 's#^([[:space:]]*--[[:space:]]+)(.*steam)#\1env LD_PRELOAD="$STEAM_PRELOAD" \2#' "$tmp"
fi

bash -n "$tmp" || fail "O script resultante tem erro de sintaxe; $script não foi alterado."
cat "$tmp" > "$script"
ok "Shim ligado em $script (cópia original: $backup)"
[ "$debug" = 1 ] && ok "Log de diagnóstico ligado"
# O .so antigo (um só, sem pasta por plataforma) fica enquanto alguma Steam
# aberta ainda o usa.
if [ -f "$legacy_lib" ]; then
    if grep -qsF "$legacy_lib" /proc/[0-9]*/maps 2>/dev/null; then
        warn "$legacy_lib ainda em uso pela Steam aberta; rode de novo depois para apagá-lo."
    else
        rm -f "$legacy_lib"
        ok "Biblioteca antiga $legacy_lib removida"
    fi
fi
echo "Reabra a Steam no gamescope para valer."
