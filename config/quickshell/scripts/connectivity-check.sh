#!/bin/sh
# Verifica o acesso real à internet e imprime uma palavra:
#   full     a internet responde como esperado
#   portal   há resposta HTTP, mas adulterada (portal cativo/login pendente)
#   limited  há rede local, mas a internet não responde
#   none     não há rota padrão
#
# Usa dois servidores independentes, para que a queda de um deles não seja
# confundida com falta de internet, e repete uma vez antes de desistir, para
# que uma perda de pacote isolada não pisque o estado.

if [ -z "$(ip route show default 2>/dev/null)" ] &&
    [ -z "$(ip -6 route show default 2>/dev/null)" ]; then
    echo none
    exit 0
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# check NOME URL ESPERADO: grava ok, portal (resposta adulterada) ou fail.
check() {
    if out=$(curl -sS --noproxy '*' --connect-timeout 3 --max-time 4 \
        -H 'Cache-Control: no-cache' -w '\n%{http_code}' "$2" 2>/dev/null); then
        case "$out" in
            $3) echo ok ;;
            *) echo portal ;;
        esac
    else
        echo fail
    fi >"$tmp/$1"
}

# Os dois servidores em paralelo; vale o melhor resultado.
probe() {
    check arch http://ping.archlinux.org/nm-check.txt "NetworkManager is online*200" &
    check google http://connectivitycheck.gstatic.com/generate_204 "*204" &
    wait
    results=$(cat "$tmp/arch" "$tmp/google")
    case "$results" in
        *ok*) echo full ;;
        *portal*) echo portal ;;
        *) echo limited ;;
    esac
}

state=$(probe)
if [ "$state" = limited ]; then
    sleep 1
    state=$(probe)
fi
echo "$state"
