import qs.config
import qs.controllers
import qs.components.common
import QtQuick
import Quickshell
import Quickshell.Hyprland

pragma ComponentBehavior: Bound

Row {
    id: root
    spacing: 3
    anchors.verticalCenter: parent.verticalCenter

    required property ShellScreen targetScreen

    // CONFIG
    property bool showAll: Config.workspaces_showAll
    property int maxWorkspaces: Config.workspaces_max
    property var labels: Config.workspaces_labels

    // Faixa dedicada deste monitor (1..N no principal, N+1..2N no segundo…).
    readonly property var range: Screens.workspaceRange(root.targetScreen)
    readonly property int startId: range.start
    readonly property int endId: range.end

    // Monitor correspondente no Hyprland e sua workspace ativa.
    readonly property var hyprMonitor: root.targetScreen
        ? (Hyprland.monitors.values.find(m => m.name === root.targetScreen.name) ?? null)
        : Hyprland.focusedMonitor
    readonly property int activeWorkspaceId: hyprMonitor?.activeWorkspace?.id ?? -1
    readonly property bool numericLabels: !root.labels || Object.keys(root.labels).length === 0

    // Mapa id -> workspace dentro da faixa dedicada deste monitor.
    readonly property var workspaceMap: {
        const map = ({})
        for (const ws of Hyprland.workspaces.values) {
            if (ws.id >= root.startId && ws.id <= root.endId)
                map[ws.id] = ws
        }
        return map
    }

    // IDs visíveis no modo dinâmico (não vazias + ativa neste monitor).
    readonly property var dynamicIds: {
        if (root.showAll)
            return []
        const activeId = root.activeWorkspaceId
        const ids = []
        for (let id = root.startId; id <= root.endId; id++) {
            const ws = root.workspaceMap[id]
            // Minimizadas também contam: a área continua acessível pela barra.
            if (!root.isWorkspaceEmpty(ws, id) || id === activeId || Hypr.hasMinimizedOn(id))
                ids.push(id)
        }
        return ids
    }

    function dispatchWorkspace(id) {
        if (root.targetScreen?.name && Hyprland.focusedMonitor?.name !== root.targetScreen.name)
            Hypr.focusMonitor(root.targetScreen.name)
        Hypr.focusWorkspace(id)
    }

    // IDs com janelas segundo a lista global de toplevels. Cobre o caso em
    // que o Quickshell recebe "openwindow" antes de conhecer a workspace
    // (aviso "not previously tracked"): a janela entra em Hyprland.toplevels,
    // mas nunca em ws.toplevels, e a área pareceria vazia.
    readonly property var occupiedIds: {
        const ids = ({})
        for (const toplevel of Hyprland.toplevels.values) {
            const id = toplevel.workspace?.id ?? toplevel.lastIpcObject?.workspace?.id
            if (id !== undefined && id !== null)
                ids[id] = true
        }
        return ids
    }

    function isWorkspaceEmpty(ws, id) {
        const wsId = id ?? ws?.id
        if (wsId !== undefined && root.occupiedIds[wsId])
            return false
        return !ws
            || !ws.toplevels
            || ws.toplevels.values.length === 0
    }

    function firstFreeWorkspace() {
        for (let id = root.startId; id <= root.endId; id++) {
            if (!root.workspaceMap[id])
                return id
        }
        return null
    }

    function existsEmptyWorkspace() {
        for (let id = root.startId; id <= root.endId; id++) {
            const ws = root.workspaceMap[id]
            if (ws && root.isWorkspaceEmpty(ws, id))
                return true
        }
        return false
    }

    // Reconsulta as janelas quando a associação janela/workspace pode ter
    // ficado para trás, preenchendo lastIpcObject.workspace.
    Timer {
        id: toplevelRefresh
        interval: 80
        onTriggered: Hyprland.refreshToplevels()
    }

    Connections {
        target: Hyprland
        function onRawEvent(event: HyprlandEvent): void {
            const name = event.name
            if (name === "openwindow" || name === "movewindowv2"
                    || name === "createworkspacev2" || name === "closewindow")
                toplevelRefresh.restart()
        }
    }

    Component.onCompleted: toplevelRefresh.restart()

    // WORKSPACES
    // No modo "mostrar todas", o modelo é o inteiro maxWorkspaces: os botões
    // são criados uma única vez e nunca recriados a cada troca de workspace.
    Repeater {
        model: root.showAll ? root.maxWorkspaces : root.dynamicIds.length

        delegate: Button {
            required property int index
            readonly property int wsId: root.showAll
                ? (root.startId + index)
                : (root.dynamicIds[index] ?? 0)
            readonly property var ws: root.workspaceMap[wsId] ?? null

            // Quadrado, com o rótulo centralizado; medidas do estilo escolhido.
            // Números de dois dígitos ganham folga horizontal.
            height: Config.workspaces_style.button
            width: root.numericLabels && wsId >= 10 ? height + 6 : height
            leftPadding: 0
            rightPadding: 0
            fontSize: Config.workspaces_style.size
            fontFamily: Config.workspaces_style.font
            centerByInk: Config.workspaces_style.centerByInk
            labelOffsetX: Config.workspaces_style.offsetX
            labelOffsetY: Config.workspaces_style.offsetY

            text: Screens.workspaceLabel(wsId)
            // Workspaces sem janelas ficam esmaecidas.
            opacity: active || !root.isWorkspaceEmpty(ws, wsId) || Hypr.hasMinimizedOn(wsId) ? 1 : 0.45
            active: root.activeWorkspaceId === wsId
            onClicked: {
                if (Hyprland.focusedWorkspace?.id !== wsId)
                    root.dispatchWorkspace(wsId)
            }

            readonly property bool floatingMode: Hypr.isFloatingWorkspace(wsId)

            // Marca do modo flutuante: um traço sob o número.
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 2
                width: parent.floatingMode ? 10 : 0
                height: 2.5
                radius: height / 2
                color: Theme.mauve
                opacity: parent.floatingMode ? 1 : 0

                Behavior on width {
                    NumberAnimation { duration: Config.motion_effect_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                }
                Behavior on opacity {
                    NumberAnimation { duration: Config.motion_effect_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
                }
            }

            // Clique direito: modo flutuante desta área de trabalho.
            TapHandler {
                acceptedButtons: Qt.RightButton
                onTapped: (eventPoint, button) => {
                    const button_ = parent
                    const point = button_.mapToItem(null, eventPoint.position.x, eventPoint.position.y)
                    TooltipManager.hide(button_)
                    ContextMenu.show(root.targetScreen, point.x, point.y, [
                        { text: button_.floatingMode ? "Voltar ao lado a lado" : "Modo flutuante",
                          icon: button_.floatingMode ? "\uf009" : "\uf2d2",
                          action: () => Hypr.toggleFloatingWorkspace(button_.wsId) }
                    ])
                }
            }
        }
    }

    // BOTÃO "+"
    Button {
        visible: !root.showAll
              && root.firstFreeWorkspace() !== null
              && !root.existsEmptyWorkspace()
        height: 22
        leftPadding: 8
        rightPadding: 8
        text: "+"

        onClicked: {
            const ws = root.firstFreeWorkspace()
            if (ws !== null)
                root.dispatchWorkspace(ws)
        }
    }
}
