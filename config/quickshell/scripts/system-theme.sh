#!/bin/sh
# Leva o modo claro/escuro do tema do shell para o resto do sistema.
# Uso: system-theme.sh dark|light [esquema-de-cores-kde]
#
#   • gsettings (org.gnome.desktop.interface): color-scheme, que o
#     xdg-desktop-portal repassa ao Firefox, Chromium/Electron e apps
#     GTK4/libadwaita; gtk-theme e icon-theme para os apps GTK3.
#   • Alacritty: troca ~/.config/alacritty/theme.toml (veja themes/ lá).
#   • kdeglobals: esquema de cores e ícones dos apps Qt/KDE (Dolphin etc.,
#     via QT_QPA_PLATFORMTHEME=kde). O kded (kde-gtk-config) também regenera
#     as cores do GTK a partir dele.
#
# Sem esquema explícito, usa o último esquema usado naquele modo; na falta
# dele, o atual se já for do modo pedido; senão BreezeDark/BreezeLight.
# Cada passo é opcional: o que não estiver instalado é ignorado.

mode="$1"
requested="$2"
case "$mode" in
    dark|light) ;;
    *) echo "uso: $0 dark|light [esquema]" >&2; exit 2 ;;
esac

has() { command -v "$1" > /dev/null 2>&1; }

config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/quickshell"
state_file="$state_dir/system-theme"
kdeglobals="$config_home/kdeglobals"

# Valor de uma chave num arquivo .ini: ini_get arquivo grupo chave
ini_get() {
    [ -f "$1" ] || return 0
    awk -v group="[$2]" -v key="$3" '
        /^\[/ { in_group = ($0 == group); next }
        in_group {
            i = index($0, "=")
            if (i && substr($0, 1, i - 1) == key) { print substr($0, i + 1); exit }
        }' "$1"
}

# Escuro se o fundo das janelas ("r,g,b") tem luminância baixa.
is_dark_color() {
    echo "$1" | awk -F, '{ exit !(NF >= 3 && ($1 * 299 + $2 * 587 + $3 * 114) / 1000 < 128) }'
}

# Arquivo .colors de um esquema (do usuário ou do sistema).
scheme_file() {
    for dir in "${XDG_DATA_HOME:-$HOME/.local/share}" $(echo "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" | tr ':' ' '); do
        [ -f "$dir/color-schemes/$1.colors" ] && { echo "$dir/color-schemes/$1.colors"; return 0; }
    done
    return 1
}

theme_exists() {
    for dir in "$HOME/.themes" "${XDG_DATA_HOME:-$HOME/.local/share}/themes" /usr/local/share/themes /usr/share/themes; do
        [ -d "$dir/$1" ] && return 0
    done
    return 1
}

icons_exist() {
    for dir in "$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons" /usr/local/share/icons /usr/share/icons; do
        [ -d "$dir/$1" ] && return 0
    done
    return 1
}

remember() { # remember chave valor
    mkdir -p "$state_dir"
    { grep -v "^$1=" "$state_file" 2>/dev/null; echo "$1=$2"; } > "$state_file.tmp" \
        && mv "$state_file.tmp" "$state_file"
}

recall() {
    [ -f "$state_file" ] && sed -n "s/^$1=//p" "$state_file" | tail -n 1
}

# A ordem importa. Navegadores e apps Electron (Discord) recalculam o modo a
# cada mudança do tema GTK, lendo as cores do GTK; o color-scheme é que
# decide. Por isso o tema GTK e os ícones mudam primeiro e o esquema do KDE
# (que, pelo kded, também publica o color-scheme) por último: o modo dos
# aplicativos muda uma vez só.

#######################################
# Decisões: esquema do KDE e ícones
#######################################
current_scheme=$(ini_get "$kdeglobals" General ColorScheme)
current_bg=$(ini_get "$kdeglobals" "Colors:Window" BackgroundNormal)
current_mode=light
is_dark_color "$current_bg" && current_mode=dark

# Guarda o esquema atual como o preferido do modo dele, para voltar a ele.
[ -n "$current_scheme" ] && remember "$current_mode" "$current_scheme"

scheme="$requested"
[ -n "$scheme" ] || scheme=$(recall "$mode")
if [ -z "$scheme" ] && [ "$current_mode" = "$mode" ]; then
    scheme="$current_scheme"
fi
if [ -z "$scheme" ] || ! scheme_file "$scheme" > /dev/null; then
    [ "$mode" = dark ] && scheme=BreezeDark || scheme=BreezeLight
fi

# Ícones: só alterna entre as variantes do Breeze.
current_icons=$(ini_get "$kdeglobals" Icons Theme)
icons=""
case "${current_icons:-breeze}" in
    breeze|breeze-dark)
        [ "$mode" = dark ] && icons=breeze-dark || icons=breeze
        icons_exist "$icons" || icons=""
        ;;
esac

has_gsettings=0
has gsettings && gsettings list-keys org.gnome.desktop.interface > /dev/null 2>&1 && has_gsettings=1

#######################################
# Alacritty: theme.toml (importado pelo alacritty.toml) vira uma cópia de
# themes/dark.toml ou themes/light.toml; o Alacritty recarrega sozinho.
#######################################
alacritty_dir="$config_home/alacritty"
if [ -f "$alacritty_dir/themes/$mode.toml" ] \
        && ! cmp -s "$alacritty_dir/themes/$mode.toml" "$alacritty_dir/theme.toml"; then
    cp "$alacritty_dir/themes/$mode.toml" "$alacritty_dir/theme.toml.tmp" \
        && mv "$alacritty_dir/theme.toml.tmp" "$alacritty_dir/theme.toml"
fi

#######################################
# 1. Tema GTK e ícones (gsettings)
#######################################
if [ "$has_gsettings" = 1 ]; then
    gtk_theme=$(gsettings get org.gnome.desktop.interface gtk-theme | tr -d "'")
    case "$gtk_theme" in
        Breeze|Breeze-Dark) [ "$mode" = dark ] && new_gtk=Breeze-Dark || new_gtk=Breeze ;;
        Adwaita|Adwaita-dark) [ "$mode" = dark ] && new_gtk=Adwaita-dark || new_gtk=Adwaita ;;
        *) new_gtk="" ;;
    esac
    if [ -n "$new_gtk" ] && [ "$new_gtk" != "$gtk_theme" ] \
            && { theme_exists "$new_gtk" || [ "${new_gtk%%-*}" = Adwaita ]; }; then
        gsettings set org.gnome.desktop.interface gtk-theme "$new_gtk"
    fi

    if [ -n "$icons" ] \
            && [ "$(gsettings get org.gnome.desktop.interface icon-theme | tr -d "'")" != "$icons" ]; then
        gsettings set org.gnome.desktop.interface icon-theme "$icons"
    fi
fi

#######################################
# 2. Ícones do KDE
#######################################
if [ -n "$icons" ] && [ "$icons" != "$current_icons" ]; then
    changeicons=""
    for candidate in /usr/lib/plasma-changeicons /usr/libexec/plasma-changeicons \
            /usr/lib/*/libexec/plasma-changeicons; do
        [ -x "$candidate" ] && { changeicons="$candidate"; break; }
    done
    if [ -n "$changeicons" ]; then
        "$changeicons" "$icons" > /dev/null 2>&1
    elif has kwriteconfig6; then
        kwriteconfig6 --file kdeglobals --group Icons --key Theme "$icons"
        has dbus-send && dbus-send --session --type=signal /KIconLoader \
            org.kde.KIconLoader.iconChanged int32:0
    fi
fi

#######################################
# 3. Esquema de cores do KDE
#######################################
if [ "$scheme" != "$current_scheme" ] && scheme_file "$scheme" > /dev/null; then
    if has plasma-apply-colorscheme; then
        # Grava o kdeglobals e avisa os apps abertos e o kded.
        plasma-apply-colorscheme "$scheme" > /dev/null 2>&1
    elif has kwriteconfig6 || has kwriteconfig5; then
        # Sem o plasma-workspace: copia os grupos [Colors:*] do esquema.
        kwrite=kwriteconfig6
        has "$kwrite" || kwrite=kwriteconfig5
        file=$(scheme_file "$scheme")
        awk '
            /^\[/ { group = substr($0, 2, length($0) - 2); next }
            group ~ /^(Colors:|WM$)/ && index($0, "=") {
                i = index($0, "="); print group "\t" substr($0, 1, i - 1) "\t" substr($0, i + 1)
            }' "$file" | while IFS="	" read -r group key value; do
            "$kwrite" --file kdeglobals --group "$group" --key "$key" "$value"
        done
        "$kwrite" --file kdeglobals --group General --key ColorScheme "$scheme"
        has dbus-send && dbus-send --session --type=signal /KGlobalSettings \
            org.kde.KGlobalSettings.notifyChange int32:0 int32:0
    fi
fi

#######################################
# 4. color-scheme (portal: Firefox, Chromium, Electron, GTK4)
#######################################
# O kded costuma já ter publicado no passo 3; só grava se ainda faltar.
if [ "$has_gsettings" = 1 ]; then
    if [ "$mode" = dark ]; then
        target_cs=prefer-dark
    else
        target_cs=prefer-light
        # "prefer-light" só existe a partir do GNOME 47.
        gsettings range org.gnome.desktop.interface color-scheme | grep -q prefer-light \
            || target_cs=default
    fi
    [ "$(gsettings get org.gnome.desktop.interface color-scheme | tr -d "'")" = "$target_cs" ] \
        || gsettings set org.gnome.desktop.interface color-scheme "$target_cs"
fi

exit 0
