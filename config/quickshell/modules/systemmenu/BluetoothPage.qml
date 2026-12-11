pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import QtQuick

// Página "Bluetooth" do menu do sistema: o adaptador, os aparelhos pareados e
// os encontrados na busca, que roda enquanto a página está aberta.
Column {
    id: page

    spacing: 11

    readonly property bool ready: BluetoothManager.available && BluetoothManager.enabled
    readonly property var mine: BluetoothManager.connected.concat(BluetoothManager.paired)
    readonly property var nearby: BluetoothManager.nearby

    // Endereços já exibidos: só os aparelhos novos entram animados, mesmo
    // que a lista seja refeita (a ordem muda ao conectar).
    property var seen: ({})
    property bool settled: false

    function firstTime(address: string): bool {
        if (page.seen[address])
            return false
        page.seen[address] = true
        return page.settled
    }

    Component.onCompleted: Qt.callLater(() => page.settled = true)

    Binding {
        target: BluetoothManager
        property: "scanWanted"
        value: page.ready
    }
    Component.onDestruction: BluetoothManager.scanWanted = false

    Text {
        text: "Bluetooth"
        color: Theme.text
        font.family: Theme.font_ui
        font.pixelSize: 17
        font.weight: Font.DemiBold
    }

    // ---- Adaptador ----

    Rectangle {
        id: statusCard

        readonly property string subtitle: !BluetoothManager.available ? "Nenhum adaptador encontrado"
            : BluetoothManager.blocked ? "Bloqueado pelo sistema"
            : BluetoothManager.busy ? (BluetoothManager.enabled ? "Desligando…" : "Ligando…")
            : !BluetoothManager.enabled ? "Desligado"
            : BluetoothManager.connected.length === 1 ? BluetoothManager.nameOf(BluetoothManager.connected[0])
            : BluetoothManager.connected.length > 1 ? `${BluetoothManager.connected.length} dispositivos conectados`
            : "Ligado · nenhum conectado"

        width: parent.width
        height: 62
        radius: Theme.radius_m
        color: Theme.base

        Rectangle {
            id: statusIcon
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 38
            height: 38
            radius: Theme.radius_s
            color: page.ready ? Theme.alpha(Theme.blue, 0.15) : Theme.surface0
            Behavior on color { ColorAnimation { duration: Config.ms(200) } }

            Text {
                anchors.centerIn: parent
                text: !page.ready ? "󰂲"
                    : BluetoothManager.connected.length > 0 ? "󰂱" : "󰂯"
                color: page.ready ? Theme.blue : Theme.overlay0
                font.family: Theme.font_nerd
                font.pixelSize: 24
                Behavior on color { ColorAnimation { duration: Config.ms(200) } }
            }
        }

        Column {
            anchors.left: statusIcon.right
            anchors.leftMargin: 11
            anchors.right: toggle.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: BluetoothManager.adapter?.name || "Bluetooth"
                color: Theme.text
                font.family: Theme.font_ui
                font.pixelSize: 14
            }

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: statusCard.subtitle
                color: Theme.subtext0
                font.family: Theme.font_ui
                font.pixelSize: 11
            }
        }

        ToggleSwitch {
            id: toggle
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            enabled: BluetoothManager.available && !BluetoothManager.blocked
            checked: BluetoothManager.enabled
            busy: BluetoothManager.busy
            onToggled: value => BluetoothManager.setEnabled(value)
        }
    }

    // ---- Desligado / sem adaptador ----

    Rectangle {
        width: parent.width
        height: page.ready ? 0 : 128
        visible: height > 0
        opacity: page.ready ? 0 : 1
        radius: Theme.radius_m
        color: Theme.base
        clip: true

        Behavior on height { NumberAnimation { duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
        Behavior on opacity { NumberAnimation { duration: Config.ms(200); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

        Column {
            anchors.centerIn: parent
            spacing: 6

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰂲"
                color: Theme.surface2
                font.family: Theme.font_nerd
                font.pixelSize: 40
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: !BluetoothManager.available ? "Bluetooth indisponível"
                    : BluetoothManager.blocked ? "Bluetooth bloqueado" : "O Bluetooth está desligado"
                color: Theme.subtext0
                font.family: Theme.font_ui
                font.pixelSize: 12
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 260
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: !BluetoothManager.available
                    ? "Conecte um adaptador ou verifique se o serviço bluetooth está ativo"
                    : BluetoothManager.blocked ? "Desbloqueie com rfkill unblock bluetooth"
                    : "Ligue para ver e conectar seus dispositivos"
                color: Theme.overlay0
                font.family: Theme.font_ui
                font.pixelSize: 10
            }
        }
    }

    // ---- Dispositivos ----

    Rectangle {
        width: parent.width
        height: page.ready ? Math.min(lists.implicitHeight + 8, 300) : 0
        visible: height > 0
        opacity: page.ready ? 1 : 0
        radius: Theme.radius_m
        color: Theme.base
        clip: true

        Behavior on height { NumberAnimation { duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
        Behavior on opacity { NumberAnimation { duration: Config.ms(200); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

        Flickable {
            anchors.fill: parent
            anchors.margins: 4
            contentHeight: lists.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Column {
                id: lists
                width: parent.width

                // Meus dispositivos.
                Item {
                    visible: page.mine.length > 0
                    width: parent.width
                    height: 26

                    Text {
                        x: 10
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        text: "Meus dispositivos"
                        color: Theme.overlay1
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 0.6
                    }
                }

                Repeater {
                    model: page.mine

                    delegate: BluetoothDeviceRow {
                        required property var modelData
                        required property int index
                        width: lists.width
                        device: modelData
                        divider: index > 0
                        animateIn: page.firstTime(modelData.address)
                    }
                }

                // Por perto, com a busca em andamento.
                Item {
                    width: parent.width
                    height: 30

                    Text {
                        id: nearbyTitle
                        x: 10
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        text: "Por perto"
                        color: Theme.overlay1
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 0.6
                    }

                    // Três pontos que pulsam enquanto procura.
                    Row {
                        anchors.left: nearbyTitle.right
                        anchors.leftMargin: 6
                        anchors.verticalCenter: nearbyTitle.verticalCenter
                        spacing: 3
                        visible: BluetoothManager.discovering

                        Repeater {
                            model: 3

                            delegate: Rectangle {
                                id: dot
                                required property int index
                                width: 4
                                height: 4
                                radius: 2
                                color: Theme.blue
                                opacity: 0.25

                                SequentialAnimation on opacity {
                                    running: BluetoothManager.discovering
                                    loops: Animation.Infinite
                                    PauseAnimation { duration: dot.index * 160 }
                                    NumberAnimation { to: 1; duration: 300 }
                                    NumberAnimation { to: 0.25; duration: 300 }
                                    PauseAnimation { duration: (2 - dot.index) * 160 + 200 }
                                }
                            }
                        }
                    }
                }

                Repeater {
                    model: page.nearby

                    delegate: BluetoothDeviceRow {
                        required property var modelData
                        required property int index
                        width: lists.width
                        device: modelData
                        divider: index > 0
                        animateIn: page.firstTime(modelData.address)
                    }
                }

                Text {
                    visible: page.nearby.length === 0
                    width: parent.width
                    height: 40
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: BluetoothManager.discovering ? "Procurando dispositivos…"
                        : "Nenhum dispositivo encontrado"
                    color: Theme.overlay0
                    font.family: Theme.font_ui
                    font.pixelSize: 11
                }
            }
        }
    }
}
