import qs.config
import qs.controllers
import Quickshell.Bluetooth
import QtQuick

// Linha de um dispositivo na página de Bluetooth. Um clique conecta,
// desconecta ou pareia; no hover, os pareados mostram o botão de esquecer.
Item {
    id: row

    required property var device
    // Primeira vez na lista: entra deslizando.
    property bool animateIn: false
    property bool divider: false

    readonly property bool busy: BluetoothManager.isBusy(device) === true
    readonly property bool connected: device?.connected ?? false
    readonly property bool paired: device?.paired ?? false
    readonly property string status: device?.pairing ? "Pareando…"
        : device?.state === BluetoothDeviceState.Connecting ? "Conectando…"
        : device?.state === BluetoothDeviceState.Disconnecting ? "Desconectando…"
        : connected ? "Conectado"
        : paired ? "Pareado" : "Clique para parear"

    height: 44

    Component.onCompleted: {
        if (!animateIn)
            return
        content.opacity = 0
        content.x = -14
        entry.start()
    }

    ParallelAnimation {
        id: entry
        NumberAnimation { target: content; property: "opacity"; to: 1; duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
        NumberAnimation { target: content; property: "x"; to: 0; duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
    }

    Rectangle {
        visible: row.divider
        x: 12
        width: parent.width - 24
        height: 1
        color: Theme.alpha(Theme.text, 0.06)
    }

    Item {
        id: content
        width: parent.width
        height: parent.height

        Rectangle {
            anchors.fill: parent
            anchors.margins: 2
            radius: Theme.radius_s
            color: mouse.pressed ? Theme.surface1
                : mouse.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
            Behavior on color { ColorAnimation { duration: Config.ms(120) } }
        }

        Rectangle {
            id: badge
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 30
            height: 30
            radius: 15
            color: row.connected ? Theme.alpha(Theme.blue, 0.18) : Theme.surface0
            Behavior on color { ColorAnimation { duration: Config.ms(200) } }

            Text {
                anchors.centerIn: parent
                text: BluetoothManager.glyphFor(row.device)
                color: row.connected ? Theme.blue : Theme.subtext0
                font.family: Theme.font_nerd
                font.pixelSize: 20
                Behavior on color { ColorAnimation { duration: Config.ms(200) } }
            }
        }

        Column {
            anchors.left: badge.right
            anchors.leftMargin: 10
            anchors.right: trailing.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: BluetoothManager.nameOf(row.device)
                color: row.connected ? Theme.text : Theme.subtext0
                font.family: Theme.font_ui
                font.pixelSize: 12
                font.weight: row.connected ? Font.DemiBold : Font.Normal
            }

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: row.status
                color: row.busy ? Theme.blue : Theme.overlay1
                font.family: Theme.font_ui
                font.pixelSize: 10
                Behavior on color { ColorAnimation { duration: Config.ms(160) } }
            }
        }

        // À direita: o progresso, o botão de esquecer ou a bateria.
        Item {
            id: trailing
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(26, battery.visible ? battery.implicitWidth : 0)
            height: 26

            Text {
                anchors.centerIn: parent
                visible: row.busy
                text: "󰝲"
                color: Theme.blue
                font.family: Theme.font_nerd
                font.pixelSize: 18
                RotationAnimation on rotation {
                    running: row.busy
                    loops: Animation.Infinite
                    from: 0
                    to: 360
                    duration: 900
                }
            }

            Row {
                id: battery
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                visible: !row.busy && row.device?.batteryAvailable === true && !forget.shown
                opacity: visible ? 1 : 0

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰁹"
                    color: (row.device?.battery ?? 1) < 0.2 ? Theme.red : Theme.overlay1
                    font.family: Theme.font_nerd
                    font.pixelSize: 15
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: `${Math.round((row.device?.battery ?? 0) * 100)}%`
                    color: Theme.subtext0
                    font.family: Theme.font_ui
                    font.pixelSize: 10
                }
            }

            Rectangle {
                id: forget
                readonly property bool shown: row.paired && !row.busy
                    && (mouse.containsMouse || forgetMouse.containsMouse)
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 26
                height: 26
                radius: 13
                opacity: shown ? 1 : 0
                scale: shown ? 1 : 0.7
                visible: opacity > 0
                color: forgetMouse.containsMouse ? Theme.alpha(Theme.red, 0.2) : Theme.alpha(Theme.surface1, 0.8)
                Behavior on opacity { NumberAnimation { duration: Config.ms(140); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
                Behavior on scale { NumberAnimation { duration: Config.ms(160); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
                Behavior on color { ColorAnimation { duration: Config.ms(120) } }

                Text {
                    anchors.centerIn: parent
                    text: "󰩺"
                    color: forgetMouse.containsMouse ? Theme.red : Theme.subtext0
                    font.family: Theme.font_nerd
                    font.pixelSize: 15
                }
            }
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: row.busy ? Qt.BusyCursor : Qt.PointingHandCursor
            onClicked: BluetoothManager.activate(row.device)
        }

        // Acima da linha, para o clique não conectar o aparelho.
        MouseArea {
            id: forgetMouse
            x: trailing.x + trailing.width - 26
            y: trailing.y
            width: 26
            height: 26
            enabled: forget.shown || containsMouse
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: BluetoothManager.forget(row.device)
        }
    }
}
