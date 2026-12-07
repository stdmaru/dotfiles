pragma Singleton

import qs.config
import qs.controllers
import Quickshell
import Quickshell.Hyprland

// Estado do lançador de aplicativos: aberto/fechado, em qual monitor e de
// que forma ele aparece.
Singleton {
    id: root

    property bool open: false
    property ShellScreen screen: null
    // Preso à barra ou, sem barra à vista, como cartão flutuante. Decidido
    // ao abrir para não mudar de forma no meio da animação.
    property bool attached: true
    // Quanto do lançador está à mostra (0 a 1), para a barra acompanhar.
    property real progress: 0

    function toggle(targetScreen): void {
        if (root.open) {
            if (!targetScreen || targetScreen === root.screen) {
                close()
                return
            }
        }
        if (Session.locked)
            return
        root.show(targetScreen ?? null)
    }

    // Texto inicial da próxima abertura (lido e limpo pelo lançador).
    property string pendingQuery: ""

    function search(text: string): void {
        if (Session.locked)
            return
        root.pendingQuery = text
        if (!root.open)
            root.show(null)
    }

    function close(): void {
        root.open = false
    }

    function show(targetScreen): void {
        const resolved = targetScreen
            ?? Screens.byName(Hyprland.focusedMonitor?.name ?? "")
            ?? Screens.primary
        root.screen = resolved
        if (!root.screen)
            return

        const hyprMonitor = Hyprland.monitors.values.find(m => m.name === root.screen.name)
        const fullscreen = hyprMonitor?.activeWorkspace?.hasFullscreen ?? false
        const hasBar = Screens.isPrimary(root.screen) || Config.bar_show_on_all_screens

        // Sem barra visível (monitor secundário sem barra ou aplicativo em
        // tela cheia), o lançador abre como cartão flutuante.
        root.attached = hasBar && !fullscreen
        root.open = true
    }
}
