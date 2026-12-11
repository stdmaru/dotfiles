pragma ComponentBehavior: Bound

import qs.config
import QtQuick

// Controle do tipo "order": os itens ativos em lista, na ordem (arrastar pela
// alça ou usar as setas; o x remove), e os que faltam embaixo, para
// adicionar. Opções: { value, label, glyph?, description? }.
Item {
    id: root

    property var value: []
    property var options: []
    signal selected(var value)

    readonly property var active: (root.value ?? [])
        .map(item => root.options.find(option => option.value === item))
        .filter(option => option !== undefined)
    readonly property var inactive: root.options
        .filter(option => !(root.value ?? []).includes(option.value))

    readonly property int rowHeight: 56
    readonly property int pitch: rowHeight + 6

    // Arrasto em andamento: índice de origem, destino provisório e a posição
    // da linha arrastada (as outras abrem espaço para ela).
    property int dragFrom: -1
    property int dragTo: -1
    property real dragY: 0
    property real grabOffset: 0

    function commit(list: var): void {
        root.selected(list.map(option => option.value))
    }

    function move(from: int, to: int): void {
        if (from === to || to < 0 || to >= root.active.length)
            return
        const list = root.active.slice()
        const [item] = list.splice(from, 1)
        list.splice(to, 0, item)
        root.commit(list)
    }

    function remove(index: int): void {
        const list = root.active.slice()
        list.splice(index, 1)
        root.commit(list)
    }

    function add(option: var): void {
        root.commit(root.active.concat([option]))
    }

    implicitHeight: column.implicitHeight
    opacity: enabled ? 1 : 0.5

    Column {
        id: column
        width: parent.width
        spacing: 16

        Item {
            id: activeList
            width: parent.width
            height: root.active.length > 0 ? root.active.length * root.pitch - 6 : root.rowHeight

            // Sem nenhum ativo.
            Rectangle {
                anchors.fill: parent
                visible: root.active.length === 0
                radius: Theme.radius_s
                color: "transparent"
                border.width: 1
                border.color: Theme.outline

                Text {
                    anchors.centerIn: parent
                    text: "Nenhum widget no painel. Adicione um abaixo."
                    color: Theme.overlay1
                    font.family: Theme.font_ui
                    font.pixelSize: 12
                }
            }

            Repeater {
                model: root.active

                delegate: Rectangle {
                    id: item

                    required property var modelData
                    required property int index

                    readonly property bool dragging: root.dragFrom === index
                    // Posição enquanto outra linha é arrastada.
                    readonly property int visualIndex: {
                        const from = root.dragFrom
                        const to = root.dragTo
                        if (from < 0 || index === from)
                            return index
                        if (from < to && index > from && index <= to)
                            return index - 1
                        if (from > to && index >= to && index < from)
                            return index + 1
                        return index
                    }

                    width: activeList.width
                    height: root.rowHeight
                    y: dragging ? root.dragY : visualIndex * root.pitch
                    z: dragging ? 2 : 1
                    radius: Theme.radius_s
                    color: dragging ? Theme.surface1 : Theme.surface0
                    border.width: 1
                    border.color: dragging ? Theme.blue : Theme.outline
                    scale: dragging ? 1.02 : 1

                    Behavior on y {
                        enabled: !item.dragging
                        NumberAnimation { duration: Config.ms(220); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }
                    Behavior on scale { NumberAnimation { duration: Config.ms(150); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
                    Behavior on color { ColorAnimation { duration: Config.ui_color_ms } }

                    // Alça de arrasto.
                    Item {
                        id: handle
                        width: 34
                        height: parent.height

                        Text {
                            anchors.centerIn: parent
                            text: ""
                            color: handleMouse.containsMouse || item.dragging ? Theme.text : Theme.overlay0
                            font.family: Theme.font_awesome
                            font.weight: Font.Black
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: handleMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            preventStealing: true
                            cursorShape: item.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                            onPressed: mouse => {
                                root.grabOffset = mapToItem(item, mouse.x, mouse.y).y
                                root.dragY = item.y
                                root.dragTo = item.index
                                root.dragFrom = item.index
                            }
                            onPositionChanged: mouse => {
                                if (!pressed || root.dragFrom < 0)
                                    return
                                const last = root.active.length - 1
                                const point = mapToItem(activeList, mouse.x, mouse.y)
                                root.dragY = Math.max(0, Math.min(last * root.pitch, point.y - root.grabOffset))
                                root.dragTo = Math.max(0, Math.min(last, Math.round(root.dragY / root.pitch)))
                            }
                            onReleased: {
                                const from = root.dragFrom
                                const to = root.dragTo
                                root.dragFrom = -1
                                root.dragTo = -1
                                root.move(from, to)
                            }
                            onCanceled: {
                                root.dragFrom = -1
                                root.dragTo = -1
                            }
                        }
                    }

                    // Ícone do widget.
                    Rectangle {
                        id: glyphBox
                        anchors.left: handle.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34
                        height: 34
                        radius: Theme.radius_s
                        color: Theme.alpha(Theme.blue, 0.14)

                        Text {
                            anchors.centerIn: parent
                            text: item.modelData.glyph ?? ""
                            color: Theme.blue
                            font.family: Theme.font_awesome
                            font.weight: Font.Black
                            font.pixelSize: 14
                        }
                    }

                    Column {
                        anchors.left: glyphBox.right
                        anchors.leftMargin: 12
                        anchors.right: buttons.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        Text {
                            width: parent.width
                            text: item.modelData.label
                            color: Theme.text
                            font.family: Theme.font_ui
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            visible: text !== ""
                            text: item.modelData.description ?? ""
                            color: Theme.subtext0
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }

                    Row {
                        id: buttons
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        IconButton {
                            glyph: ""
                            enabled: item.index > 0
                            onClicked: root.move(item.index, item.index - 1)
                        }

                        IconButton {
                            glyph: ""
                            enabled: item.index < root.active.length - 1
                            onClicked: root.move(item.index, item.index + 1)
                        }

                        IconButton {
                            glyph: ""
                            hoverTint: Theme.red
                            onClicked: root.remove(item.index)
                        }
                    }
                }
            }
        }

        // Os que não estão no painel.
        Column {
            width: parent.width
            visible: root.inactive.length > 0
            spacing: 8

            Text {
                text: "Adicionar"
                color: Theme.overlay1
                font.family: Theme.font_ui
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Flow {
                width: parent.width
                spacing: 8

                Repeater {
                    model: root.inactive

                    delegate: Rectangle {
                        id: chip

                        required property var modelData

                        width: chipRow.implicitWidth + 24
                        height: 32
                        radius: height / 2
                        color: chipMouse.containsMouse ? Theme.surface1 : Theme.surface0
                        border.width: 1
                        border.color: chipMouse.containsMouse ? Theme.blue : Theme.outline

                        Behavior on color { ColorAnimation { duration: Config.ui_color_ms } }

                        Row {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 8

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: ""
                                color: Theme.blue
                                font.family: Theme.font_awesome
                                font.weight: Font.Black
                                font.pixelSize: 10
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: chip.modelData.glyph ?? ""
                                color: Theme.subtext0
                                font.family: Theme.font_awesome
                                font.weight: Font.Black
                                font.pixelSize: 12
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: chip.modelData.label
                                color: Theme.text
                                font.family: Theme.font_ui
                                font.pixelSize: 12
                            }
                        }

                        MouseArea {
                            id: chipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.add(chip.modelData)
                        }
                    }
                }
            }
        }
    }
}
