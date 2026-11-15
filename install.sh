#!/usr/bin/env bash
# Instala as dependências e liga as configurações deste repositório.
# Uso: ./install.sh [-y]   (-y responde sim a tudo)

#######################################
############ Parâmetros ###############
#######################################
yes_to_all=0
for param in "$@"; do
    case "$param" in
        -y|--yes) yes_to_all=1 ;;
        -h|--help)
            printf 'Uso: %s [-y]\n  -y, --yes   responde sim a todas as perguntas\n' "$0"
            exit 0
            ;;
    esac
done

#######################################
############ Funções auxiliares #######
#######################################
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
NC='\033[0m'
HIDE_CURSOR='\033[?25l'
SHOW_CURSOR='\033[?25h'

install_dir="$HOME/dotfiles"
log_file="/dev/null"

message() {
    case "$1" in
        error)   printf "[${RED}FALHA!${NC}] %s\n" "$2" ;;
        success) printf "[  ${GREEN}OK${NC}  ] %s\n" "$2" ;;
        warning) printf "[ ${YELLOW}WARN${NC} ] %s\n" "$2" ;;
        *)       printf "%s\n" "$2" ;;
    esac
}

prompt() {
    printf "${CYAN}%s${NC}" "$1"
}

# Pergunta sim/não; com -y, assume o padrão "sim".
confirm() {
    [ "$yes_to_all" = 1 ] && return 0
    prompt "$1 [Y/n]: "
    read -r answer
    [ "$answer" != "n" ] && [ "$answer" != "N" ]
}

# Roda um comando mostrando uma animação; a saída vai para o log.
status_message() {
    local text="$1"
    local command="$2"

    printf "$HIDE_CURSOR"
    (
        local frames=("[ ${YELLOW}>${NC}    ]" "[ ${YELLOW}>>${NC}   ]" "[ ${YELLOW}>>>${NC}  ]" "[ ${YELLOW}>>>>${NC} ]")
        local i=0
        while true; do
            printf "\r${frames[i]} %s" "$text"
            i=$(( (i + 1) % 4 ))
            sleep 0.25
        done
    ) &
    local animation_pid=$!

    eval "$command" >> "$log_file" 2>&1
    local status=$?

    kill "$animation_pid" 2>/dev/null
    wait "$animation_pid" 2>/dev/null
    printf "$SHOW_CURSOR"

    if [ $status -eq 0 ]; then
        printf "\r[  ${GREEN}OK${NC}  ] %s\n" "$text"
    else
        printf "\r[${RED}FALHA!${NC}] %s\n" "$text"
        message error "A instalação não pôde ser finalizada. Confira o arquivo [$log_file] para mais detalhes."
        exit 1
    fi
}

trap 'printf "$SHOW_CURSOR"' EXIT

#######################################
############ Verificações #############
#######################################
if [ "$EUID" -eq 0 ]; then
    message error "Não rode este script como root; ele pede o sudo quando precisa."
    exit 1
fi

if ! command -v sudo > /dev/null 2>&1; then
    message error "Um pacote necessário (sudo) não foi encontrado no sistema. Tente novamente após instalá-lo."
    exit 1
fi

printf "
  _____        _    __ _ _
 |  __ \\      | |  / _(_) |
 | |  | | ___ | |_| |_ _| | ___  ___
 | |  | |/ _ \\| __|  _| | |/ _ \\/ __|
 | |__| | (_) | |_| | | | |  __/\\__ \\
 |_____/ \\___/ \\__|_| |_|_|\\___||___/

"

printf 'Acesso root necessário para instalar os pacotes.\n'
sudo -v || exit 1

# Define distro_family: "arch" (Arch e derivados) ou "ubuntu" (Ubuntu e
# derivados, como Kubuntu, Pop!_OS e Mint).
detect_distro() {
    [ -f /etc/os-release ] || return 1
    # shellcheck disable=SC1091
    . /etc/os-release
    distro_name="${PRETTY_NAME:-${NAME:-desconhecida}}"
    case " ${ID:-} ${ID_LIKE:-} " in
        *" arch "*) distro_family=arch; return 0 ;;
        *" ubuntu "*) distro_family=ubuntu; return 0 ;;
    esac
    return 1
}

check_internet_connection() {
    curl -sfI --max-time 5 https://github.com > /dev/null \
        || ping -c 1 -W 3 github.com > /dev/null
}

install_packages() {
    case "$distro_family" in
        arch) install_packages_arch ;;
        ubuntu) install_packages_ubuntu ;;
    esac
}

# Versão mínima do Hyprland: a configuração é em Lua (hyprland.lua).
hyprland_min_version="0.55"
# Versão do Quickshell compilada quando o Ubuntu não tiver um pacote.
quickshell_tag="v0.3.2"
quickshell_min_version="0.3.0"

#######################################
############ Pacotes (Arch) ###########
#######################################
# Só o que o Hyprland, o quickshell e as demais configurações usam.
packages=(
    # Sessão
    hyprland
    hyprshutdown                # SUPER+M encerra a sessão
    xdg-desktop-portal-hyprland
    xdg-desktop-portal-gtk
    xdg-utils                   # xdg-open (clima, links)
    polkit-gnome                # agente de autenticação
    gnome-keyring
    git

    # Quickshell e o que ele usa
    quickshell
    qt6-5compat                 # Qt5Compat.GraphicalEffects
    qt6-svg
    qt6-imageformats
    networkmanager              # nmcli (página de rede)
    pipewire                    # Quickshell.Services.Pipewire
    pipewire-pulse
    wireplumber                 # wpctl (teclas de volume)
    lm_sensors                  # sensors (temperaturas da barra)
    accountsservice             # foto do usuário na tela de bloqueio
    libnotify                   # notify-send
    playerctl                   # teclas de mídia
    pavucontrol                 # botão do mixer

    # Aplicativos e utilitários
    alacritty                   # terminal
    dolphin                     # gerenciador de arquivos
    brightnessctl               # teclas de brilho
    grim                        # captura de tela
    slurp
    wl-clipboard                # wl-copy
    zsh

    # Aparência
    breeze                      # cursor Breeze_Light
    breeze-gtk                  # tema GTK Breeze-Dark
    breeze-icons
    kde-gtk-config              # colorreload-gtk-module e cores do GTK
    plasma-integration          # QT_QPA_PLATFORMTHEME=kde
    adwaita-icon-theme-legacy   # ícones do quickshell (AdwaitaLegacy)

    # Fontes
    cantarell-fonts             # fonte do quickshell
    ttf-jetbrains-mono-nerd     # ícones Nerd Font
    woff2-font-awesome          # Font Awesome 7
    noto-fonts                  # fonte do GTK
    noto-fonts-cjk              # japonês (workspaces)
)

# Pacotes do AUR; instalados só se houver um auxiliar (yay ou paru).
aur_packages=(
    waywallen                   # papel de parede
)

install_packages_arch() {
    status_message "Atualizando a base de pacotes..." "sudo pacman -Sy --noconfirm"
    status_message "Instalando ${#packages[@]} pacotes..." \
        "sudo pacman -S --needed --noconfirm ${packages[*]}"

    local helper=""
    command -v paru > /dev/null 2>&1 && helper=paru
    command -v yay > /dev/null 2>&1 && helper=yay
    if [ -n "$helper" ]; then
        status_message "Instalando pacotes do AUR (${aur_packages[*]})..." \
            "$helper -S --needed --noconfirm ${aur_packages[*]}"
    else
        message warning "Nenhum auxiliar do AUR (yay/paru) encontrado. Instale manualmente: ${aur_packages[*]}"
    fi
}

#######################################
############ Pacotes (Ubuntu) #########
#######################################
# Mesmo conjunto com os nomes do Ubuntu. "a|b" instala o primeiro que existir
# nos repositórios; "?" marca pacotes opcionais (só um aviso se faltarem).
# O Hyprland vem do PPA ppa:cppiber/hyprland quando o do Ubuntu for antigo;
# o Quickshell é compilado se não houver pacote.
ubuntu_packages=(
    # Sessão
    hyprland
    ?hyprshutdown
    xdg-desktop-portal-hyprland
    xdg-desktop-portal-gtk
    xdg-utils
    "policykit-1-gnome|polkit-kde-agent-1|mate-polkit"
    gnome-keyring
    git
    curl

    # O que o quickshell usa em tempo de execução
    qt6-wayland
    qml6-module-qt5compat-graphicaleffects
    qt6-svg-plugins
    ?qt6-image-formats-plugins
    qml6-module-qtquick
    qml6-module-qtquick-controls
    qml6-module-qtquick-layouts
    qml6-module-qtquick-shapes
    ?qml6-module-qtquick-effects
    ?qml6-module-qtquick-window
    ?qml6-module-qtquick-templates
    ?qml6-module-qtqml-workerscript
    ?qml6-module-qt-labs-folderlistmodel
    network-manager
    pipewire
    pipewire-pulse
    wireplumber
    lm-sensors
    accountsservice
    libnotify-bin
    playerctl
    pavucontrol

    # Aplicativos e utilitários
    alacritty
    dolphin
    brightnessctl
    grim
    slurp
    wl-clipboard
    zsh

    # Aparência e modo claro/escuro (scripts/system-theme.sh do quickshell)
    breeze-cursor-theme
    breeze-gtk-theme
    breeze-icon-theme
    kde-config-gtk-style
    plasma-integration
    ?kded6
    "?libkf6config-bin|libkf5config-bin"
    "adwaita-icon-theme-legacy|adwaita-icon-theme"
    libglib2.0-bin

    # Fontes (Nerd Font e Font Awesome 7 são baixadas à parte)
    fonts-cantarell
    fonts-noto-core
    fonts-noto-cjk
    fontconfig
    unzip
    xz-utils
)

# Para compilar o Quickshell (BUILD.md do projeto). Sem cpptrace e polkit:
# o build desliga o CRASH_HANDLER e o SERVICE_POLKIT.
quickshell_build_packages=(
    build-essential
    cmake
    ninja-build
    pkg-config
    spirv-tools
    qt6-base-dev
    "?qt6-base-private-dev"
    qt6-declarative-dev
    "?qt6-declarative-private-dev"
    qt6-shadertools-dev
    qt6-wayland-dev
    "?qt6-wayland-private-dev"
    "?qt6-wayland-dev-tools"
    qt6-svg-dev
    libcli11-dev
    libdrm-dev
    libgbm-dev
    libvulkan-dev
    libwayland-dev
    wayland-protocols
    libpipewire-0.3-dev
    libpam0g-dev
    libjemalloc-dev
    libxcb1-dev
)

# Versão candidata de um pacote no apt (vazio se não existir).
apt_candidate() {
    apt-cache policy "$1" 2> /dev/null | awk '/Candidate:/ { if ($2 != "(none)") print $2 }'
}

# Resolve uma lista no formato acima: nomes em `resolved`, faltas em
# `missing_required` e `missing_optional`.
resolve_apt_packages() {
    resolved=()
    missing_required=()
    missing_optional=()
    local entry optional choice found
    for entry in "$@"; do
        optional=0
        case "$entry" in \?*) optional=1; entry="${entry#\?}" ;; esac
        found=""
        local IFS='|'
        for choice in $entry; do
            if [ -n "$(apt_candidate "$choice")" ]; then
                found="$choice"
                break
            fi
        done
        unset IFS
        if [ -n "$found" ]; then
            resolved+=("$found")
        elif [ "$optional" = 1 ]; then
            missing_optional+=("$entry")
        else
            missing_required+=("$entry")
        fi
    done
}

apt_install() {
    status_message "$1" "sudo DEBIAN_FRONTEND=noninteractive apt-get install -y ${*:2}"
}

# Versão sem epoch e sem sufixo do Debian ("1:0.57.2-1~ppa1" → "0.57.2").
upstream_version() {
    local v="${1#*:}"
    v="${v%%-*}"
    printf '%s' "${v%%[+~]*}"
}

ensure_recent_hyprland() {
    local candidate
    candidate=$(apt_candidate hyprland)
    if [ -n "$candidate" ] && dpkg --compare-versions "$(upstream_version "$candidate")" ge "$hyprland_min_version"; then
        return 0
    fi

    message warning "O Hyprland dos repositórios (${candidate:-ausente}) é anterior à $hyprland_min_version, a primeira com configuração em Lua."
    if ! confirm "Adicionar o PPA ppa:cppiber/hyprland (Hyprland atualizado para Ubuntu)?"; then
        message error "Sem um Hyprland $hyprland_min_version ou mais novo, a configuração deste repositório não carrega."
        exit 1
    fi
    apt_install "Instalando o add-apt-repository..." software-properties-common
    status_message "Adicionando o PPA do Hyprland..." \
        "sudo add-apt-repository -y ppa:cppiber/hyprland && sudo apt-get update"

    candidate=$(apt_candidate hyprland)
    if [ -z "$candidate" ] || ! dpkg --compare-versions "$(upstream_version "$candidate")" ge "$hyprland_min_version"; then
        message error "O PPA não oferece Hyprland $hyprland_min_version ou mais novo para ${distro_name} (encontrado: ${candidate:-nenhum})."
        exit 1
    fi
    message success "Hyprland $(upstream_version "$candidate") disponível."
}

installed_quickshell_version() {
    command -v quickshell > /dev/null 2>&1 || return 1
    quickshell --version 2> /dev/null | awk '{ print $2; exit }'
}

install_quickshell_ubuntu() {
    local version
    version=$(installed_quickshell_version)
    if [ -n "$version" ] && dpkg --compare-versions "$version" ge "$quickshell_min_version"; then
        message success "Quickshell $version já instalado."
        return
    fi

    local candidate
    candidate=$(apt_candidate quickshell)
    if [ -n "$candidate" ] && dpkg --compare-versions "$(upstream_version "$candidate")" ge "$quickshell_min_version"; then
        apt_install "Instalando o Quickshell..." quickshell
        return
    fi

    # Compilação a partir do código-fonte (Qt 6.6 ou mais novo).
    local qt
    qt=$(apt_candidate qt6-base-dev)
    if [ -z "$qt" ] || ! dpkg --compare-versions "$(upstream_version "$qt")" ge 6.6; then
        message error "O Quickshell precisa do Qt 6.6 ou mais novo; ${distro_name} oferece ${qt:-nenhum}. Use o Ubuntu 25.04 ou mais novo."
        exit 1
    fi

    resolve_apt_packages "${quickshell_build_packages[@]}"
    if [ ${#missing_required[@]} -gt 0 ]; then
        message error "Dependências de compilação do Quickshell não encontradas: ${missing_required[*]}"
        exit 1
    fi
    apt_install "Instalando as dependências de compilação do Quickshell..." "${resolved[@]}"

    local src="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/quickshell"
    local qmldir
    qmldir=$(qtpaths6 --query QT_INSTALL_QML 2> /dev/null \
        || /usr/lib/qt6/bin/qtpaths --query QT_INSTALL_QML 2> /dev/null \
        || echo "/usr/lib/$(dpkg-architecture -qDEB_HOST_MULTIARCH)/qt6/qml")

    status_message "Baixando o Quickshell $quickshell_tag..." \
        "rm -rf '$src' && mkdir -p '$(dirname "$src")' && { git clone -q --depth 1 --branch '$quickshell_tag' https://git.outfoxxed.me/quickshell/quickshell.git '$src' || git clone -q --depth 1 --branch '$quickshell_tag' https://github.com/quickshell-mirror/quickshell.git '$src'; }"
    status_message "Compilando o Quickshell (alguns minutos)..." \
        "cmake -S '$src' -B '$src/build' -GNinja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr/local -DINSTALL_QMLDIR='$qmldir' -DDISTRIBUTOR='dotfiles install.sh' -DCRASH_HANDLER=OFF -DSERVICE_POLKIT=OFF && cmake --build '$src/build'"
    status_message "Instalando o Quickshell em /usr/local..." "sudo cmake --install '$src/build'"
}

# Fontes que o Ubuntu não empacota: JetBrainsMono Nerd Font e Font Awesome 7.
install_extra_fonts_ubuntu() {
    local font_dir="$HOME/.local/share/fonts"
    local tmp
    if ! fc-list | grep -q "JetBrainsMono Nerd Font"; then
        tmp=$(mktemp -d)
        status_message "Baixando a JetBrainsMono Nerd Font..." \
            "curl -fsSL -o '$tmp/jbm.tar.xz' https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz && mkdir -p '$font_dir/JetBrainsMonoNerd' && tar -xJf '$tmp/jbm.tar.xz' -C '$font_dir/JetBrainsMonoNerd' && rm -rf '$tmp'"
    fi
    if ! fc-list | grep -q "Font Awesome 7 Free"; then
        tmp=$(mktemp -d)
        local fa="fontawesome-free-7.1.0-desktop"
        status_message "Baixando o Font Awesome 7..." \
            "curl -fsSL -o '$tmp/fa.zip' https://github.com/FortAwesome/Font-Awesome/releases/download/7.1.0/$fa.zip && unzip -q '$tmp/fa.zip' -d '$tmp' && mkdir -p '$font_dir/FontAwesome7' && cp '$tmp/$fa/otfs/'*.otf '$font_dir/FontAwesome7/' && rm -rf '$tmp'"
    fi
}

install_packages_ubuntu() {
    status_message "Atualizando a base de pacotes..." "sudo apt-get update"
    ensure_recent_hyprland

    resolve_apt_packages "${ubuntu_packages[@]}"
    if [ ${#missing_required[@]} -gt 0 ]; then
        message error "Pacotes não encontrados nos repositórios: ${missing_required[*]}"
        exit 1
    fi
    [ ${#missing_optional[@]} -gt 0 ] \
        && message warning "Pacotes opcionais indisponíveis (ignorados): ${missing_optional[*]}"
    apt_install "Instalando ${#resolved[@]} pacotes..." "${resolved[@]}"

    install_quickshell_ubuntu
    install_extra_fonts_ubuntu

    message warning "O papel de parede (waywallen) não tem pacote no Ubuntu; instale-o à parte ou troque a linha dele no autostart do hyprland.lua."
}

#######################################
############ Configurações ############
#######################################
# Substitui $2 por um link para $1 (pergunta antes, se já existir).
link() {
    local name="$1" source="$2" target="$3"

    if [ ! -e "$source" ]; then
        message error "Configurações de $name não foram encontradas! [$source]"
        exit 1
    fi

    if [ -L "$target" ] && [ "$(readlink -f "$target")" = "$(readlink -f "$source")" ]; then
        message success "$name já configurado."
        return
    fi

    if [ -e "$target" ] || [ -L "$target" ]; then
        confirm "Já existe uma configuração de $name em [$target]. Deseja substituir?" || return
    fi

    status_message "Configurando $name..." \
        "rm -rf '$target' && mkdir -p '$(dirname "$target")' && ln -s '$source' '$target'"
}

install_fonts() {
    local font_dir="$HOME/.local/share/fonts"
    status_message "Instalando fontes do repositório..." \
        "mkdir -p '$font_dir' && cp -r '$install_dir/fonts/.' '$font_dir/' && fc-cache -f"
}

install_configs() {
    install_fonts
    link "GTK 3"      "$install_dir/config/gtk-3.0"         "$HOME/.config/gtk-3.0"
    link "user-dirs"  "$install_dir/config/user-dirs.dirs"  "$HOME/.config/user-dirs.dirs"
    link "Alacritty"  "$install_dir/config/alacritty"       "$HOME/.config/alacritty"
    link "Hyprland"   "$install_dir/config/hypr"            "$HOME/.config/hypr"
    link "Quickshell" "$install_dir/config/quickshell"      "$HOME/.config/quickshell"
    link "zsh"        "$install_dir/config/zsh"             "$HOME/.local/share/zsh"
    link ".zshrc"     "$install_dir/config/.zshrc"          "$HOME/.zshrc"

    # Cores do Alacritty (fora do git); o quickshell troca conforme o tema.
    local alacritty_theme="$install_dir/config/alacritty/theme.toml"
    [ -e "$alacritty_theme" ] || cp "$install_dir/config/alacritty/themes/dark.toml" "$alacritty_theme"

    # Preferências do quickshell (fora do git); o shell cria o arquivo.
    mkdir -p "$install_dir/config/quickshell/userdata"

    local zsh_path
    zsh_path=$(command -v zsh)
    if [ -n "$zsh_path" ] && [ "$(basename "$(getent passwd "$USER" | cut -d: -f7)")" != "zsh" ]; then
        status_message "Configurando zsh como shell padrão..." "sudo usermod -s '$zsh_path' '$USER'"
    fi
}

#######################################
############ Etapas ###################
#######################################
choose_install_dir() {
    if [ "$yes_to_all" != 1 ]; then
        prompt "Diretório de instalação [$install_dir]: "
        read -r directory
        [ -n "$directory" ] && install_dir="$directory"
    fi

    if ! mkdir -p "$install_dir" 2> /dev/null || [ ! -w "$install_dir" ]; then
        message error "Você não possui permissões para escrever em [$install_dir]."
        exit 1
    fi
    install_dir=$(readlink -f "$install_dir")
    log_file="$install_dir/install.log"
    : > "$log_file"
    message success "Diretório de instalação definido em [$install_dir]."
}

pre_install() {
    choose_install_dir
    cd "$install_dir" || exit 1

    message warning "As configurações serão ligadas a partir de [$install_dir]. Depois de instalar, não mova este diretório."
    confirm "Deseja continuar?" || exit 0

    if ! detect_distro; then
        message error "Distribuição incompatível com este script: ${distro_name:-desconhecida}. Suportadas: Arch Linux, Ubuntu e derivados."
        exit 1
    fi
    message success "Distribuição compatível: $distro_name"

    status_message "Checando conexão com a internet..." "check_internet_connection"

    install_packages

    if [ ! -d "$install_dir/.git" ]; then
        status_message "Baixando o repositório..." \
            "git init -q && git remote add origin https://github.com/debelzak/dotfiles.git && git fetch -q origin && git reset -q --hard origin/main"
    fi

    # Só os submódulos em uso (plugins e tema do zsh).
    status_message "Baixando plugins do zsh..." "git submodule update --init config/zsh"
}

post_install() {
    if ! systemctl is-active --quiet NetworkManager; then
        message warning "O NetworkManager não está ativo; a página de rede do shell depende dele (sudo systemctl enable --now NetworkManager)."
    fi

    printf "${GREEN}Instalação realizada com sucesso!${NC}\n"
    printf "${GREEN}Inicie a sessão com o comando: Hyprland${NC}\n"
    printf "${GREEN}Clima: configure o serviço e o local pela bandeja do clima na barra.${NC}\n"
}

pre_install
install_configs
post_install
exit 0
