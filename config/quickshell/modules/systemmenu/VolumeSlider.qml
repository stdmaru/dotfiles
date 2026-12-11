import qs.config
import QtQuick

// Controle de volume do menu de som: trilho com o preenchimento na cor de
// destaque e um pino que cresce no hover. Arrastar, clicar ou girar a roda
// (5% por passo) move o valor; `maximum` acima de 1 deixa amplificar, com
// uma marca nos 100%.
Item {
    id: root

    property real value: 0
    property real maximum: 1
    property color accent: Theme.blue
    // Mudo: o preenchimento fica apagado, mas o valor continua à vista.
    property bool dimmed: false
    property real trackHeight: 6

    signal moved(real value)

    readonly property bool active: mouse.pressed || mouse.containsMouse
    property real preview: 0
    readonly property real shown: mouse.pressed ? preview : Math.min(maximum, value)
    readonly property real ratio: maximum > 0 ? Math.max(0, Math.min(1, shown / maximum)) : 0

    implicitHeight: 22

    function setAt(x: real): void {
        const next = root.maximum * Math.max(0, Math.min(1, (x - knob.width / 2) / (width - knob.width)))
        root.preview = next
        root.moved(next)
    }

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        x: knob.width / 2
        width: parent.width - knob.width
        height: root.trackHeight
        radius: height / 2
        color: Theme.surface1

        Rectangle {
            width: Math.max(parent.height, parent.width * root.ratio)
            height: parent.height
            radius: parent.radius
            color: root.dimmed ? Theme.overlay0 : root.accent
            Behavior on color { ColorAnimation { duration: Config.ms(150) } }
            Behavior on width {
                enabled: !mouse.pressed
                NumberAnimation { duration: Config.ms(160); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
            }
        }

        // 100% quando dá para amplificar.
        Rectangle {
            visible: root.maximum > 1
            x: parent.width / root.maximum - width / 2
            anchors.verticalCenter: parent.verticalCenter
            width: 2
            height: parent.height + 6
            radius: 1
            color: Theme.overlay0
        }
    }

    Rectangle {
        id: knob
        anchors.verticalCenter: parent.verticalCenter
        x: track.width * root.ratio
        width: 16
        height: 16
        radius: 8
        color: Theme.textStrong
        border.width: 3
        border.color: root.dimmed ? Theme.overlay0 : root.accent
        scale: mouse.pressed ? 1.15 : root.active ? 1.05 : 0.85
        Behavior on scale { NumberAnimation { duration: Config.ms(140); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
        Behavior on x {
            enabled: !mouse.pressed
            NumberAnimation { duration: Config.ms(160); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.topMargin: -4
        anchors.bottomMargin: -4
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        preventStealing: true
        onPressed: event => root.setAt(event.x)
        onPositionChanged: event => {
            if (pressed)
                root.setAt(event.x)
        }
        onWheel: event => {
            const step = event.angleDelta.y > 0 ? 0.05 : event.angleDelta.y < 0 ? -0.05 : 0
            if (step !== 0)
                root.moved(Math.max(0, Math.min(root.maximum, Math.round((root.value + step) * 20) / 20)))
        }
    }
}
