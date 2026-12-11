import qs.config
import QtQuick

// Botão redondo de mudo do menu de som: o ícone do estado e, silenciado, o
// fundo avermelhado.
Rectangle {
    id: root

    property string glyph
    property bool muted: false
    property real glyphSize: 18
    signal clicked()

    implicitWidth: 34
    implicitHeight: 34
    radius: width / 2
    color: muted ? Theme.alpha(Theme.red, mouse.containsMouse ? 0.28 : 0.18)
        : mouse.pressed ? Theme.surface1
        : mouse.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
    scale: mouse.pressed ? 0.92 : 1

    Behavior on color { ColorAnimation { duration: Config.ms(150) } }
    Behavior on scale { NumberAnimation { duration: Config.ms(110); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

    Text {
        anchors.centerIn: parent
        text: root.glyph
        color: root.muted ? Theme.red : mouse.containsMouse ? Theme.text : Theme.subtext0
        font.family: Theme.font_nerd
        font.pixelSize: root.glyphSize
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
