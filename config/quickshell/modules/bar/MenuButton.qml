import qs.config
import qs.components.common
import QtQuick

// Botão quadrado do grupo do menu do sistema na barra (rede, Bluetooth, som,
// energia). O destaque da página aberta é desenhado pelo grupo, que o desliza
// entre os botões; aqui fica só o hover e o retorno do clique.
Button {
    id: root

    required property string glyph
    property color glyphColor: Theme.textStrong
    property bool selected: false
    property int size: 30

    width: size
    height: size
    leftPadding: 0
    rightPadding: 0
    topPadding: 0
    bottomPadding: 0

    background: Rectangle {
        radius: Config.bar_button_radius
        color: root.hovered && !root.selected ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
        Behavior on color { ColorAnimation { duration: Config.ms(150) } }
    }

    contentItem: Item {
        Text {
            anchors.centerIn: parent
            text: root.glyph
            color: root.selected ? Theme.textStrong : root.glyphColor
            font.family: Theme.font_nerd
            // Os glifos da Nerd Font Mono são desenhados menores que a caixa
            // da fonte; o tamanho compensa.
            font.pixelSize: 24
            scale: root.down ? 0.86 : 1
            Behavior on color { ColorAnimation { duration: Config.ms(180) } }
            Behavior on scale { NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
        }
    }
}
