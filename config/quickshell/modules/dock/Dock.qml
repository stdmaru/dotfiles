pragma ComponentBehavior: Bound

import qs.config
import qs.components.common
import qs.controllers
import QtQuick
import Quickshell
import Quickshell.Hyprland

// Doca de janelas da área de trabalho ativa deste monitor, abertas e
// minimizadas. Brota da borda de baixo da moldura (como o indicador de
// volume) quando o cursor encosta nessa borda e, no modo inteligente, fica
// visível enquanto nenhuma janela a cobre; sem moldura, aparece como um
// cartão flutuante.
//
// Clique: restaura a minimizada, foca a que está atrás ou minimiza a que já
// está em foco. Clique direito: minimizar/restaurar e fechar.
Item {
    id: root

    required property ShellScreen targetScreen
    // Região que recebe o cursor: a faixa de baixo, fechada, ou a doca, aberta.
    readonly property alias hoverZone: hoverZone
    // Quanto a doca ocupa acima da borda de baixo (para o volume subir junto).
    readonly property real occupied: panel.height * (docked ? 1 : root.progress)
        + (docked ? 0 : margin * root.progress)

    readonly property bool docked: Config.frame_enabled
    readonly property real margin: 12
    readonly property real bottomEdge: height - (docked ? Config.frame_thickness : margin)
    readonly property real itemSize: 42
    readonly property real panelHeight: 58
    readonly property real panelWidth: Math.max(120, windows.length * (itemSize + row.spacing) - row.spacing + 28)

    readonly property var hyprMonitor: Hyprland.monitors.values.find(m => m.name === root.targetScreen?.name) ?? null
    readonly property int workspaceId: hyprMonitor?.activeWorkspace?.id ?? -1

    // Janelas desta área: as que estão nela e as minimizadas que vieram dela.
    readonly property var windows: {
        const id = root.workspaceId
        const minimized = Hypr.minimizedWindows
        return Hyprland.toplevels.values.filter(toplevel => {
            const entry = minimized.find(item => item.address === Hypr.normalizeAddress(toplevel.address))
            return entry ? entry.workspace === id : toplevel.workspace?.id === id
        })
    }

    // ---- Modo inteligente: visível enquanto nenhuma janela cobre a doca ----

    readonly property bool smart: Config.dock_mode === "smart"
    // Área da doca aberta (com as rampas e a folga), em coordenadas globais.
    readonly property rect dockRect: Qt.rect(
        (root.targetScreen?.x ?? 0) + Math.round((root.width - root.panelWidth) / 2) - Config.panel_curve,
        (root.targetScreen?.y ?? 0) + root.bottomEdge - root.panelHeight - 6,
        root.panelWidth + 2 * Config.panel_curve,
        root.panelHeight + 6)
    // Janelas visíveis desta área, com a geometria da última consulta.
    readonly property var visibleGeometry: root.windows
        .filter(toplevel => !Hypr.isMinimized(toplevel.address))
        .map(toplevel => toplevel.lastIpcObject)
        .filter(info => info && info.at && info.size && !info.hidden)
    readonly property bool covered: {
        const r = root.dockRect
        return root.visibleGeometry.some(info =>
            info.at[0] < r.x + r.width && info.at[0] + info.size[0] > r.x
            && info.at[1] < r.y + r.height && info.at[1] + info.size[1] > r.y)
    }
    readonly property bool hasFloating: root.visibleGeometry.some(info => info.floating)
    readonly property bool smartVisible: root.smart && !root.covered

    // A posição de uma janela arrastada não gera evento no Hyprland: com
    // janelas flutuantes na área, a geometria é consultada algumas vezes
    // por segundo. Sem elas, basta reagir aos eventos.
    Timer {
        interval: 300
        repeat: true
        running: root.smart && root.hasFloating && root.available
        onTriggered: Hyprland.refreshToplevels()
    }

    Timer {
        id: geometryRefresh
        interval: 60
        onTriggered: Hyprland.refreshToplevels()
    }

    Connections {
        target: Hyprland
        enabled: root.smart

        function onRawEvent(event: HyprlandEvent): void {
            switch (event.name) {
            case "openwindow": case "closewindow": case "movewindow": case "movewindowv2":
            case "changefloatingmode": case "fullscreen": case "workspace": case "workspacev2":
            case "activewindowv2": case "resizewindow": case "focusedmon": case "focusedmonv2":
                geometryRefresh.restart()
            }
        }
    }

    onSmartChanged: if (smart) geometryRefresh.restart()
    onSmartVisibleChanged: updateOpen()

    property bool menuOpen: false
    readonly property bool hovered: zoneHover.hovered || panelHover.hovered
    readonly property bool available: root.windows.length > 0 && !Session.locked
    property bool open: false
    property real progress: open ? 1 : 0

    anchors.fill: parent
    visible: progress > 0 || hoverZone.visible

    // Abre ao encostar; fecha só depois de um tempo fora (a região de entrada
    // muda de tamanho ao abrir e pode gerar uma saída e entrada falsas).
    function updateOpen(): void {
        if (!root.available) {
            hideTimer.stop()
            root.open = false
        } else if (root.hovered || root.menuOpen || root.smartVisible) {
            hideTimer.stop()
            root.open = true
        } else if (root.smart && root.covered) {
            // Uma janela chegou em cima da doca: some na hora.
            hideTimer.stop()
            root.open = false
        } else if (root.open) {
            hideTimer.restart()
        }
    }

    onAvailableChanged: updateOpen()
    Component.onCompleted: updateOpen()
    onMenuOpenChanged: updateOpen()

    Behavior on progress {
        NumberAnimation {
            duration: root.open ? Config.notification_panel_ms : Config.motion_effect_ms + 80
            easing.type: Easing.BezierSpline; easing.bezierCurve: root.open ? Config.motion_standard_curve : Config.motion_exit_curve
        }
    }

    Timer {
        id: hideTimer
        interval: 300
        onTriggered: {
            if (!root.hovered && !root.menuOpen && !root.smartVisible)
                root.open = false
        }
    }

    onHoveredChanged: updateOpen()

    Connections {
        target: ContextMenu
        function onOpenChanged(): void {
            if (!ContextMenu.open)
                root.menuOpen = false
        }
    }

    function activate(toplevel: var): void {
        if (Hypr.isMinimized(toplevel.address))
            Hypr.restoreWindow(toplevel.address)
        else if (toplevel.activated)
            Hypr.minimizeWindow(toplevel.address)
        else
            Hypr.focusWindow(toplevel.address)
    }

    function closeWindow(toplevel: var): void {
        if (toplevel.wayland)
            toplevel.wayland.close()
        else
            Hyprland.dispatch(Hyprland.usingLua
                ? `hl.dsp.window.close({ window = "address:0x${Hypr.normalizeAddress(toplevel.address)}" })`
                : `closewindow address:0x${Hypr.normalizeAddress(toplevel.address)}`)
    }

    // Faixa sensível (fechada) ou a doca inteira (aberta): é a região de
    // entrada da janela do shell.
    Item {
        id: hoverZone

        readonly property real closedHeight: root.docked ? Config.frame_thickness : 3
        readonly property real openTop: Math.min(root.height - closedHeight,
            panel.y - (root.open ? 6 : 0))

        visible: !Session.locked
        // Em pixels inteiros: a região de entrada é truncada, e durante a
        // animação uma altura fracionária perdia a última linha da tela
        // (com o cursor nela, a doca recebia uma saída e fechava).
        x: Math.floor(panel.x - Config.panel_curve)
        width: Math.ceil(panel.width + 2 * Config.panel_curve)
        y: Math.floor(root.open || root.progress > 0 ? openTop : root.height - closedHeight)
        height: root.height - y

        HoverHandler {
            id: zoneHover
        }
    }

    // Fundo encaixado: a silhueta dos painéis, de cabeça para baixo.
    DockSilhouette {
        visible: root.docked
        x: panel.x
        y: panel.y
        width: panel.width
        height: panel.height
        transform: Scale {
            origin.y: panel.height / 2
            yScale: -1
        }
    }

    Rectangle {
        id: panel

        width: root.panelWidth
        height: root.docked ? root.panelHeight * root.progress : root.panelHeight
        x: Math.round((root.width - width) / 2)
        y: root.bottomEdge - height
        color: root.docked ? "transparent" : Theme.crust
        radius: Theme.radius_l
        border.width: root.docked ? 0 : 1
        border.color: Theme.outline
        opacity: root.docked ? 1 : root.progress
        scale: root.docked ? 1 : 0.94 + 0.06 * root.progress
        transformOrigin: Item.Bottom
        visible: root.progress > 0
        clip: true

        // Conta o cursor também sobre os ícones (que têm hover próprio).
        HoverHandler {
            id: panelHover
        }

        Behavior on width {
            NumberAnimation { duration: Config.motion_effect_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
        }

        Item {
            // Ancorado embaixo: quando o painel cresce, o conteúdo sobe junto.
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: root.panelHeight
            opacity: Math.max(0, root.progress * 1.6 - 0.6)

            Row {
                id: row
                anchors.centerIn: parent
                spacing: 6

                Repeater {
                    model: root.windows

                    delegate: Item {
                        id: entry

                        required property var modelData
                        readonly property bool minimized: Hypr.isMinimized(modelData.address)
                        readonly property bool focused: modelData.activated && !minimized

                        width: root.itemSize
                        height: root.itemSize

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radius_m
                            color: entry.focused ? Theme.surface0
                                : mouse.containsMouse ? Theme.surface0Hover : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: Config.ui_hover_ms }
                            }
                        }

                        Image {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -2
                            width: 26
                            height: 26
                            sourceSize: Qt.size(52, 52)
                            source: {
                                // Jogo dentro do gamescope: ícone do jogo, não o do gamescope.
                                const game = Steam.enabled ? Steam.gameForToplevel(entry.modelData) : null
                                return game?.icon || game?.header
                                    || Utils.getAppIcon(entry.modelData.wayland?.appId ?? "", "application-x-executable")
                            }
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            mipmap: true
                            asynchronous: true
                            opacity: entry.minimized ? 0.4 : 1
                            scale: mouse.pressed ? 0.9 : 1

                            Behavior on opacity {
                                NumberAnimation { duration: Config.motion_effect_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
                            }
                            Behavior on scale {
                                NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                            }
                        }

                        // Ponto: aberta; traço: em foco; nada: minimizada.
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 3
                            width: entry.focused ? 12 : 4
                            height: 4
                            radius: 2
                            color: entry.focused ? Theme.mauve : Theme.overlay1
                            opacity: entry.minimized ? 0 : 1

                            Behavior on width {
                                NumberAnimation { duration: Config.motion_effect_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                            }
                            Behavior on opacity {
                                NumberAnimation { duration: Config.motion_effect_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
                            }
                        }

                        MouseArea {
                            id: mouse
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor

                            onClicked: event => {
                                const toplevel = entry.modelData
                                if (event.button === Qt.LeftButton) {
                                    root.activate(toplevel)
                                    return
                                }
                                const point = entry.mapToItem(null, event.x, event.y)
                                root.menuOpen = true
                                ContextMenu.show(root.targetScreen, point.x, point.y, [
                                    entry.minimized
                                        ? { text: "Restaurar", icon: "", action: () => Hypr.restoreWindow(toplevel.address) }
                                        : { text: "Minimizar", icon: "", action: () => Hypr.minimizeWindow(toplevel.address) },
                                    { separator: true },
                                    { text: "Fechar", icon: "", danger: true, action: () => root.closeWindow(toplevel) }
                                ])
                            }
                        }
                    }
                }
            }
        }
    }
}
