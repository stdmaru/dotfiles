import qs.config
import QtQuick

// Interruptor liga/desliga das páginas do menu do sistema.
Rectangle {
    id: root

    property bool checked: false
    property bool busy: false
    signal toggled(bool value)

    implicitWidth: 44
    implicitHeight: 24
    radius: height / 2
    opacity: enabled ? 1 : 0.4
    color: root.checked ? Theme.blue : mouse.containsMouse && root.enabled ? Theme.surface2 : Theme.surface1

    Behavior on color { ColorAnimation { duration: Config.ms(160) } }
    Behavior on opacity { NumberAnimation { duration: Config.ms(160); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

    Rectangle {
        id: knob
        x: root.checked ? root.width - width - 3 : 3
        anchors.verticalCenter: parent.verticalCenter
        width: 18
        height: 18
        radius: 9
        color: Theme.text
        // Pulsa enquanto o estado está mudando.
        SequentialAnimation on scale {
            running: root.busy
            loops: Animation.Infinite
            onRunningChanged: if (!running) knob.scale = 1
            NumberAnimation { to: 0.75; duration: 380; easing.type: Easing.InOutQuad }
            NumberAnimation { to: 1; duration: 380; easing.type: Easing.InOutQuad }
        }
        Behavior on x { NumberAnimation { duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled && !root.busy
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled(!root.checked)
    }
}
