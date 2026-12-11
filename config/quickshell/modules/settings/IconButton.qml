import qs.config
import QtQuick

// Botão redondo só com ícone (Font Awesome) das configurações.
Rectangle {
    id: root

    property string glyph
    property color tint: Theme.overlay1
    property color hoverTint: Theme.text
    signal clicked()

    implicitWidth: 28
    implicitHeight: 28
    radius: width / 2
    color: mouse.containsMouse ? Theme.surface1 : Theme.alpha(Theme.surface1, 0)
    opacity: enabled ? 1 : 0.35

    Behavior on color { ColorAnimation { duration: Config.ui_color_ms } }

    Text {
        anchors.centerIn: parent
        text: root.glyph
        color: mouse.containsMouse ? root.hoverTint : root.tint
        font.family: Theme.font_awesome
        font.weight: Font.Black
        font.pixelSize: 11
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
