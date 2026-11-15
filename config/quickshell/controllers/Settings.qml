pragma Singleton

import Quickshell
import Quickshell.Hyprland
import QtQuick

// Estado da janela de configurações do shell: aberta/fechada e a categoria
// exibida. As preferências em si vivem em Preferences.
Singleton {
    id: root

    property bool open: false
    // Id de uma categoria de Preferences.categories.
    property string category: "user"
    // Título da janela (também usado pela regra do Hyprland).
    readonly property string windowTitle: "Configurações do shell"

    function show(category: string): void {
        if (category)
            root.category = category
        if (!root.open) {
            root.open = true
            return
        }

        // Já aberta: se está no workspace atual, só foca; se está em outro
        // lugar, fecha e reabre para ela aparecer aqui.
        const window = Hyprland.toplevels.values.find(t => t.title === root.windowTitle)
        if (window && window.workspace && !window.workspace.focused) {
            root.open = false
            Qt.callLater(() => root.open = true)
        } else if (window) {
            Hypr.focusWindow(window.address)
        }
    }

    function toggle(): void {
        root.open = !root.open
    }

    function close(): void {
        root.open = false
    }
}
