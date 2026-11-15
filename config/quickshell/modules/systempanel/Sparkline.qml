import qs.config
import QtQuick
import QtQuick.Shapes

// Histórico em área: as amostras mais novas ficam à direita e a escala vai
// de 0 a 1.
Shape {
    id: root

    property var values: []
    property int capacity: 40
    property color color: Theme.blue

    readonly property real step: width / Math.max(1, capacity - 1)
    readonly property var points: {
        const list = []
        const offset = capacity - values.length
        for (let i = 0; i < values.length; ++i)
            list.push(Qt.point((offset + i) * step, height - 1 - values[i] * (height - 2)))
        return list
    }

    preferredRendererType: Shape.CurveRenderer
    visible: points.length > 1

    ShapePath {
        strokeColor: "transparent"
        fillGradient: LinearGradient {
            x1: 0; y1: 0
            x2: 0; y2: root.height
            GradientStop { position: 0; color: Theme.alpha(root.color, 0.35) }
            GradientStop { position: 1; color: Theme.alpha(root.color, 0) }
        }

        PathPolyline {
            path: root.points.length > 1
                ? [Qt.point(root.points[0].x, root.height), ...root.points,
                   Qt.point(root.points[root.points.length - 1].x, root.height)]
                : []
        }
    }

    ShapePath {
        strokeColor: root.color
        strokeWidth: 1.5
        fillColor: "transparent"
        joinStyle: ShapePath.RoundJoin
        capStyle: ShapePath.RoundCap

        PathPolyline { path: root.points }
    }
}
