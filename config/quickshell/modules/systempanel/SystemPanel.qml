pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.components.common as Common
import Quickshell
import QtQuick

// Painel do sistema: desce da barra sob o botão de CPU/RAM/GPU, com um anel
// e o histórico de cada recurso, os processos que mais pesam e o uso dos
// discos. Por ficar longe do centro, é uma bandeja própria, separada da de
// notificações.
Item {
    id: root

    // Barra da qual o painel brota e o botão sob o qual ele fica.
    required property Item attachedBar
    property Item anchorButton: null

    readonly property bool hasGpu: System.gpuType !== "NONE"
    readonly property real inset: Config.notification_panel_inset
    readonly property real gap: 12
    readonly property real edgeMargin: (Config.frame_enabled ? Config.frame_thickness : Config.bar_margin)
        + Config.panel_curve
    property real anchorX: width / 2
    property real expansionProgress: System.panelOpen ? 1 : 0

    anchors.fill: parent
    visible: System.panelOpen || expansionProgress > 0

    Behavior on expansionProgress {
        NumberAnimation { duration: Config.notification_panel_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
    }

    // O botão só se move quando a barra muda; basta medir ao abrir.
    function measureAnchor(): void {
        if (anchorButton)
            anchorX = anchorButton.mapToItem(root, anchorButton.width / 2, 0).x
    }

    Connections {
        target: System
        function onPanelOpenChanged(): void {
            if (System.panelOpen)
                root.measureAnchor()
        }
    }

    Connections {
        target: Session
        function onLockedChanged(): void {
            if (Session.locked)
                System.panelOpen = false
        }
    }

    function percent(value: real): string {
        return `${Math.round(value * 100)}%`
    }

    function degrees(value: real): string {
        return `${Math.round(value)}${Config.temperature_metric}`
    }

    function temperatureColor(value: real): color {
        return value >= 90 ? Theme.red : value >= 75 ? Theme.yellow : Theme.subtext0
    }

    function usageColor(value: real, base: color): color {
        return value >= 0.92 ? Theme.red : value >= 0.8 ? Theme.yellow : base
    }

    // Clique fora do painel (inclusive na barra e no próprio botão) fecha.
    // Também segura o hover, para os botões da barra não reagirem por baixo.
    MouseArea {
        anchors.fill: parent
        visible: System.panelOpen
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: System.panelOpen = false
    }

    Common.DockSilhouette {
        x: background.x
        y: background.y
        width: background.width
        height: background.height
    }

    Rectangle {
        id: background

        readonly property real targetHeight: Math.min(content.implicitHeight + root.inset * 2,
            root.height - y - 24)

        width: Config.system_panel_width
        height: targetHeight * Math.max(0, root.expansionProgress)
        x: Math.round(Math.max(root.edgeMargin,
            Math.min(root.width - width - root.edgeMargin, root.anchorX - width / 2)))
        y: root.attachedBar.barBottom
        color: "transparent"
        clip: true
        z: 1

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
        }

        Column {
            id: content

            x: root.inset
            y: root.inset
            width: background.width - root.inset * 2
            spacing: root.gap
            opacity: root.expansionProgress

            // Máquina, kernel e tempo ligado; atalho para o btop.
            Item {
                width: parent.width
                height: 50

                Column {
                    anchors.left: parent.left
                    anchors.right: btopButton.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1

                    Text {
                        font.family: Theme.font_display
                        font.pixelSize: 18
                        color: Theme.text
                        text: System.hostname || "Sistema"
                    }

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                        color: Theme.overlay1
                        text: [`Linux ${System.kernel}`, `ligado há ${System.formatUptime(System.uptimeSec)}`]
                            .join("  ·  ")
                    }

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                        color: Theme.overlay1
                        text: [System.cpuModel, root.hasGpu ? System.gpuModel : ""]
                            .filter(part => part).join("  ·  ")
                    }
                }

                Rectangle {
                    id: btopButton
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 30
                    height: 30
                    radius: Theme.radius_s
                    color: btopArea.pressed ? Theme.surface1
                        : btopArea.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)

                    Behavior on color {
                        ColorAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }

                    Text {
                        anchors.centerIn: parent
                        font.family: Theme.font_awesome
                        font.weight: Font.Black
                        font.pixelSize: 12
                        color: btopArea.containsMouse ? Theme.text : Theme.overlay1
                        text: ""
                    }

                    MouseArea {
                        id: btopArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            System.panelOpen = false
                            Quickshell.execDetached([Config.terminal, "-e", "btop"])
                        }
                    }
                }
            }

            // Um cartão por recurso: anel, detalhes e histórico.
            Row {
                id: gauges
                width: parent.width
                spacing: 8

                readonly property int count: root.hasGpu ? 3 : 2
                readonly property real tileWidth: (width - spacing * (count - 1)) / count

                ResourceTile {
                    label: "CPU"
                    value: System.cpuPerc
                    accent: Theme.blue
                    history: System.cpuHistory
                    primary: root.degrees(System.cpuTemp)
                    primaryColor: root.temperatureColor(System.cpuTemp)
                    secondary: `carga ${System.loadAvg[0].toFixed(2)}`
                }

                ResourceTile {
                    readonly property var used: System.formatKib(System.memUsed)
                    readonly property var total: System.formatKib(System.memTotal)
                    label: "RAM"
                    value: System.memPerc
                    accent: Theme.mauve
                    history: System.memHistory
                    primary: `${used.value.toFixed(1)} ${used.unit}`
                    secondary: `de ${total.value.toFixed(1)} ${total.unit}`
                }

                ResourceTile {
                    visible: root.hasGpu
                    label: "GPU"
                    value: System.gpuPerc
                    accent: Theme.green
                    history: System.gpuHistory
                    primary: isNaN(System.gpuPower) ? root.degrees(System.gpuTemp)
                        : `${root.degrees(System.gpuTemp)} · ${Math.round(System.gpuPower)} W`
                    primaryColor: root.temperatureColor(System.gpuTemp)
                    secondary: System.vramTotal > 0
                        ? `VRAM ${(System.vramUsed / 1024).toFixed(1)}/${Math.round(System.vramTotal / 1024)} GiB`
                        : ""
                }
            }

            // Processos que mais usam CPU agora, somados pelo nome.
            Card {
                title: "Processos"
                columns: [{ key: "cpu", label: "CPU" }, { key: "mem", label: "Memória" }]
                sortKey: System.processSort
                onSortRequested: key => System.processSort = key

                Repeater {
                    model: System.topProcesses

                    delegate: Item {
                        id: processRow
                        required property var modelData
                        readonly property bool byMem: System.processSort === "mem"
                        // Parte do total da métrica em uso na ordenação.
                        readonly property real share: byMem
                            ? modelData.mem * 1024 / Math.max(1, System.memTotal)
                            : modelData.cpu

                        width: parent.width
                        height: 26

                        Text {
                            id: processName
                            anchors.left: parent.left
                            anchors.right: processBar.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            textFormat: Text.StyledText
                            font.family: Theme.font_ui
                            font.pixelSize: 12
                            color: Theme.text
                            text: processRow.modelData.count > 1
                                ? `${processRow.modelData.name} <font color="${Theme.overlay1}">×${processRow.modelData.count}</font>`
                                : processRow.modelData.name
                        }

                        Rectangle {
                            id: processBar
                            anchors.right: processCpu.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: 52
                            height: 4
                            radius: 2
                            color: Theme.surface1

                            Rectangle {
                                width: Math.max(height, parent.width * Math.min(1, processRow.share))
                                height: parent.height
                                radius: parent.radius
                                color: processRow.byMem ? Theme.mauve : Theme.blue

                                Behavior on color {
                                    ColorAnimation { duration: Config.ui_color_ms }
                                }

                                Behavior on width {
                                    NumberAnimation { duration: Config.ms(400); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                                }
                            }
                        }

                        Text {
                            id: processCpu
                            anchors.right: processMem.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: 44
                            horizontalAlignment: Text.AlignRight
                            font.family: processRow.byMem ? Theme.font_ui : Theme.font_display
                            font.pixelSize: processRow.byMem ? 11 : 12
                            color: processRow.byMem ? Theme.subtext0 : Theme.text
                            text: `${(processRow.modelData.cpu * 100).toFixed(processRow.modelData.cpu < 0.1 ? 1 : 0)}%`
                        }

                        Text {
                            id: processMem
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 70
                            horizontalAlignment: Text.AlignRight
                            font.family: processRow.byMem ? Theme.font_display : Theme.font_ui
                            font.pixelSize: processRow.byMem ? 12 : 11
                            color: processRow.byMem ? Theme.text : Theme.subtext0
                            text: System.formatBytes(processRow.modelData.mem * 1048576)
                        }
                    }
                }

                Text {
                    visible: System.topProcesses.length === 0
                    height: 26
                    verticalAlignment: Text.AlignVCenter
                    font.family: Theme.font_ui
                    font.pixelSize: 11
                    color: Theme.overlay1
                    text: "Medindo…"
                }
            }

            // Uso de cada sistema de arquivos montado.
            Card {
                title: "Armazenamento"

                Repeater {
                    model: System.disks

                    delegate: Item {
                        id: diskRow
                        required property var modelData
                        readonly property real usage: modelData.used / modelData.size

                        width: parent.width
                        height: 26

                        Text {
                            id: diskMount
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: 92
                            elide: Text.ElideMiddle
                            font.family: Theme.font_ui
                            font.pixelSize: 12
                            color: Theme.text
                            text: diskRow.modelData.mount
                        }

                        Rectangle {
                            anchors.left: diskMount.right
                            anchors.leftMargin: 8
                            anchors.right: diskSize.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            height: 6
                            radius: 3
                            color: Theme.surface1

                            Rectangle {
                                width: Math.max(height, parent.width * diskRow.usage)
                                height: parent.height
                                radius: parent.radius
                                color: root.usageColor(diskRow.usage, Theme.sapphire)
                            }
                        }

                        Text {
                            id: diskSize
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 118
                            horizontalAlignment: Text.AlignRight
                            textFormat: Text.StyledText
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                            color: Theme.text
                            text: `${System.formatBytes(diskRow.modelData.used)} <font color="${Theme.overlay1}">/ ${System.formatBytes(diskRow.modelData.size)}</font>`
                        }
                    }
                }
            }
        }
    }

    // Cartão de um recurso.
    component ResourceTile: Rectangle {
        id: tile

        property string label
        property real value
        property color accent
        property var history: []
        property string primary
        property color primaryColor: Theme.text
        property string secondary

        width: gauges.tileWidth
        height: 162
        radius: Theme.radius_m
        color: Theme.base
        clip: true

        UsageGauge {
            id: gauge
            anchors.horizontalCenter: parent.horizontalCenter
            y: 10
            width: 78
            height: 78
            value: tile.value
            color: root.usageColor(tile.value, tile.accent)
            label: tile.label
            reveal: root.expansionProgress
        }

        Column {
            anchors.top: gauge.bottom
            anchors.topMargin: -4
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width - 12
            spacing: 0

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                font.family: Theme.font_display
                font.pixelSize: 12
                color: tile.primaryColor
                text: tile.primary

                Behavior on color { ColorAnimation { duration: Config.ui_color_ms } }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                font.family: Theme.font_ui
                font.pixelSize: 10
                color: Theme.overlay1
                text: tile.secondary
            }
        }

        Sparkline {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 30
            values: tile.history
            capacity: System.historyLength
            color: tile.accent
        }
    }

    // Cartão com título e, opcionalmente, rótulos das colunas à direita.
    component Card: Rectangle {
        id: card

        property string title
        // Colunas ordenáveis: [{ key, label }].
        property var columns: []
        property string sortKey: ""
        signal sortRequested(string key)
        default property alias rows: rowsColumn.data

        width: content.width
        height: cardHeader.height + rowsColumn.implicitHeight + 22
        radius: Theme.radius_m
        color: Theme.base

        Item {
            id: cardHeader
            x: 12
            y: 9
            width: parent.width - 24
            height: 18

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.font_display
                font.pixelSize: 13
                color: Theme.subtext0
                text: card.title
            }

            // Rótulos das colunas; clicar em um ordena por ele.
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: card.columns.length > 0

                Repeater {
                    model: card.columns

                    delegate: Item {
                        id: column
                        required property var modelData
                        required property int index
                        readonly property bool sorted: card.sortKey === modelData.key

                        width: index === 0 ? 44 : 70
                        height: 18

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: Theme.font_awesome
                                font.weight: Font.Black
                                font.pixelSize: 7
                                color: Theme.blue
                                opacity: column.sorted ? 1 : 0
                                text: "\uf0d7"

                                Behavior on opacity {
                                    NumberAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: column.sorted ? Theme.font_display : Theme.font_ui
                                font.pixelSize: 10
                                color: column.sorted ? Theme.text
                                    : columnArea.containsMouse ? Theme.subtext0 : Theme.overlay1
                                text: column.modelData.label

                                Behavior on color {
                                    ColorAnimation { duration: Config.ui_color_ms }
                                }
                            }
                        }

                        MouseArea {
                            id: columnArea
                            anchors.fill: parent
                            anchors.margins: -4
                            hoverEnabled: true
                            cursorShape: column.sorted ? Qt.ArrowCursor : Qt.PointingHandCursor
                            onClicked: card.sortRequested(column.modelData.key)
                        }
                    }
                }
            }
        }

        Column {
            id: rowsColumn
            x: 12
            anchors.top: cardHeader.bottom
            anchors.topMargin: 4
            width: parent.width - 24
        }
    }
}
