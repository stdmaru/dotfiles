import qs.config
import QtQuick
import QtQuick.Shapes

// Anel de uso em 270°, aberto embaixo, com o valor no centro.
Item {
    id: root

    property real value: 0          // 0 a 1
    property color color: Theme.blue
    property string label: ""
    property real thickness: 7
    // Multiplica o arco; a abertura do painel o faz varrer a partir do zero.
    property real reveal: 1

    property real shownValue: Math.max(0, Math.min(1, value)) * reveal
    Behavior on shownValue {
        enabled: root.reveal >= 1
        NumberAnimation { duration: Config.ms(600); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
    }

    readonly property real radius: (Math.min(width, height) - thickness) / 2

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeColor: Theme.surface1
            strokeWidth: root.thickness
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap

            PathAngleArc {
                centerX: root.width / 2
                centerY: root.height / 2
                radiusX: root.radius
                radiusY: root.radius
                startAngle: 135
                sweepAngle: 270
            }
        }

        ShapePath {
            strokeColor: root.shownValue > 0.004 ? root.color : "transparent"
            strokeWidth: root.thickness
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap

            PathAngleArc {
                centerX: root.width / 2
                centerY: root.height / 2
                radiusX: root.radius
                radiusY: root.radius
                startAngle: 135
                sweepAngle: 270 * root.shownValue
            }
        }
    }

    Column {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 2
        spacing: -2

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            font.family: Theme.font_display
            font.pixelSize: 19
            color: Theme.textStrong
            text: `${Math.round(Math.max(0, Math.min(1, root.value)) * 100)}%`
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            font.family: Theme.font_ui
            font.pixelSize: 10
            color: Theme.overlay1
            text: root.label
        }
    }
}
