pragma Singleton

import Quickshell

// Opções do shell. As que o usuário ajusta pela janela de configurações vêm
// de Preferences (userdata/preferences.json); o resto é fixo aqui.
Singleton {
    // Monitores
    // A barra completa, as notificações e o cartão de login ficam no monitor
    // principal; os demais podem exibir a barra reduzida (lançador, workspaces
    // e relógio) quando bar_show_on_all_screens estiver ativo. Se o principal
    // não estiver conectado, o primeiro monitor disponível assume.
    readonly property string primary_screen: Preferences.behavior.primaryScreen
    readonly property bool bar_show_on_all_screens: Preferences.bar.showOnAllScreens
    // Workspaces vazias reservadas para o bloqueio de sessão, por monitor.
    // Precisam existir como regras persistentes no hyprland.lua.
    readonly property var lock_workspaces: ({ "DP-2": 99, "DP-1": 98 })

    // General
    readonly property string terminal: Preferences.user.terminal || "alacritty"
    // Foca automaticamente janelas que pedem atenção (evento "urgent").
    readonly property bool focus_urgent_windows: Preferences.behavior.focusUrgentWindows
    readonly property string dock_mode: Preferences.behavior.dockMode
    readonly property bool launcher_steam: Preferences.behavior.launcherSteam
    readonly property bool secondary_widgets: Preferences.widgets.enabled
    // Ids de WidgetCatalog, de cima para baixo.
    readonly property var secondary_widget_order: Preferences.widgets.order
    readonly property bool lyrics_enabled: Preferences.behavior.lyrics
    readonly property string temperature_metric: "°C"
    // NVIDIA, GENERIC ou NONE; vazio detecta sozinho.
    readonly property string gpu_type: Preferences.bar.gpuType === "auto" ? "" : Preferences.bar.gpuType
    readonly property int topbar_height: Preferences.bar.height
    readonly property int topbar_corner_radius: Preferences.bar.cornerRadius
    // Espessura visível da barra (o fundo escuro). Flutuante, ela fica a
    // `bar_margin` das bordas da tela; no modo moldura, é a faixa superior
    // da moldura.
    readonly property int bar_thickness: topbar_height - 2 * bar_margin
    readonly property int bar_margin: 5
    // Recuo dos botões em relação à borda da barra.
    readonly property int bar_padding: 3
    // Raio dos botões: concêntrico com os cantos da barra flutuante, para os
    // das pontas acompanharem a curva dela.
    readonly property int bar_button_radius: frame_enabled
        ? Theme.radius_s : Math.max(3, topbar_corner_radius - bar_padding)
    // Distância do topo da tela até a borda inferior da barra, de onde os
    // painéis brotam.
    readonly property int bar_bottom: frame_enabled ? bar_thickness : bar_margin + bar_thickness
    // Modo moldura: a barra vira a faixa de cima de uma moldura em volta da
    // tela, e as janelas ficam no recorte arredondado do meio.
    readonly property bool frame_enabled: Preferences.bar.frameEnabled
    readonly property int frame_thickness: Preferences.bar.frameThickness
    readonly property int frame_corner_radius: Preferences.bar.frameCornerRadius
    // Raio das curvas da silhueta dos painéis (DockSilhouette).
    readonly property int panel_curve: Preferences.bar.panelCurve
    // Sombra projetada pelas bordas da interface (ShadowLayer).
    readonly property bool shadow_enabled: Preferences.appearance.shadows
    readonly property real shadow_opacity: Preferences.appearance.shadowOpacity / 100
    readonly property int shadow_size: Preferences.appearance.shadowSize
    readonly property int app_launcher_top_gap: 5
    readonly property int app_launcher_item_transition_ms: ms(180)

    // Notification motion timings (ms)
    // Caelestia-inspired motion tokens: spatial changes ease out with a
    // restrained overshoot; opacity and color use a gentler effects curve.
    // Velocidade das animações (Preferências → Aparência): multiplica todas
    // as durações. Use `Config.ms(base)` em vez de um número fixo, com a
    // duração pensada para a velocidade média.
    readonly property real motion_scale: ({ slow: 1.5, normal: 1, fast: 0.6 })[Preferences.appearance.animationSpeed] ?? 1
    function ms(base: real): int {
        return Math.round(base * motion_scale)
    }

    readonly property int motion_spatial_ms: ms(500)
    readonly property int motion_fast_spatial_ms: ms(350)
    readonly property int motion_effect_ms: ms(200)
    readonly property int motion_fast_effect_ms: ms(150)
    readonly property var motion_spatial_curve: [0.38, 1.21, 0.22, 1, 1, 1]
    readonly property var motion_fast_spatial_curve: [0.42, 1.67, 0.21, 0.9, 1, 1]
    readonly property var motion_effect_curve: [0.34, 0.8, 0.34, 1, 1, 1]
    readonly property var motion_fast_effect_curve: [0.31, 0.94, 0.34, 1, 1, 1]
    // Curvas do restante da interface (use com Easing.BezierSpline):
    // padrão para mover, redimensionar e escalar; saída para o que some de
    // cena (acelera); pop para elementos pequenos que surgem com um ressalto.
    readonly property var motion_standard_curve: [0.2, 0, 0, 1, 1, 1]
    readonly property var motion_exit_curve: [0.3, 0, 0.8, 0.15, 1, 1]
    readonly property var motion_pop_curve: [0.34, 1.4, 0.64, 1, 1, 1]
    readonly property int notification_expand_ms: motion_spatial_ms
    readonly property int notification_fade_ms: motion_effect_ms
    readonly property int notification_slide_ms: motion_fast_spatial_ms
    readonly property int notification_panel_ms: motion_spatial_ms
    readonly property int ui_hover_ms: motion_effect_ms
    readonly property int ui_press_ms: motion_fast_effect_ms
    readonly property int ui_color_ms: motion_effect_ms
    readonly property int notification_panel_max_width: 750
    readonly property int notification_panel_height: 595
    readonly property int notification_panel_emergence: panel_curve
    readonly property int notification_panel_left_weight: 2
    readonly property int notification_panel_right_weight: 1
    readonly property int notification_panel_inset: 15
    // Painel do sistema (botão de CPU/RAM/GPU); a altura vem do conteúdo.
    readonly property int system_panel_width: 420
    readonly property int notification_body_max_chars: 600

    // Workspaces
    readonly property bool workspaces_showAll: Preferences.bar.workspacesShowAll
    readonly property int workspaces_max: Preferences.bar.workspacesMax
    // Estilos de rótulo das workspaces. Cada um tem a própria fonte, tamanho,
    // lado do botão quadrado e ajuste fino de posição (offsetX/offsetY, em px);
    // centerByInk centraliza pelo desenho do glifo em vez da largura de avanço.
    readonly property var workspaces_label_sets: ({
        numbers: {
            labels: {},
            font: Theme.font_display,
            size: 14,
            button: 22,
            centerByInk: false,
            offsetX: 0,
            offsetY: 0
        },
        // Ícones da Nerd Font, que ocupam pouco do quadrado da fonte: 40 px
        // deixa a altura parecida com a dos caracteres japoneses.
        roman: {
            labels: {1: "\udb84\udc88", 2: "\udb84\udc89", 3: "\udb84\udc8a", 4: "\udb84\udc8b", 5: "\udb84\udc8c", 6: "\udb84\udc8d", 7: "\udb84\udc8e", 8: "\udb84\udc8f", 9: "\udb84\udc90"},
            font: Theme.font_nerd,
            size: 40,
            button: 22,
            centerByInk: true,
            offsetX: 0,
            offsetY: 1
        },
        // Glifos de 13×11 px: num lado ímpar sobra o mesmo espaço dos dois lados.
        japanese: {
            labels: {1: "一", 2: "二", 3: "三", 4: "四", 5: "五", 6: "六", 7: "七", 8: "八", 9: "九"},
            font: Theme.font_display,
            size: 14,
            button: 23,
            centerByInk: false,
            offsetX: -1,
            offsetY: 0
        }
    })
    readonly property var workspaces_style: workspaces_label_sets[Preferences.bar.workspaceLabels]
        ?? workspaces_label_sets.numbers
    readonly property var workspaces_labels: workspaces_style.labels
}
