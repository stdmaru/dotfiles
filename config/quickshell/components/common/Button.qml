import qs.config
import qs.controllers
import Quickshell
import QtQuick
import QtQuick.Controls

Button {
    id: root

    property int fontSize: 14
    property bool active: false
    property string tooltip
    // Monitor da dica; vazio = o da janela do Quickshell que contém o botão.
    property var tooltipScreen: null

    // Left icon
    property string iconSource: ""
    property int iconSize: 18

    leftPadding: 10
    rightPadding: 10

    background: Rectangle {
        radius: Config.bar_button_radius
        color: (root.down || root.active) ? Theme.surface1 :
               root.hovered ? Theme.surface0 :
               // Repouso: a cor do hover sem alfa. "transparent" é preto
               // transparente, e a transição passaria por um cinza escuro.
               Theme.alpha(Theme.surface0, 0)

        Behavior on color {
            ColorAnimation {
                duration: Config.ms(150)
                easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
            }
        }
    }

    property string fontFamily: Theme.font_display
    // Centraliza o rótulo pelo desenho do glifo, não pela largura de avanço
    // (ícones de fonte têm margens laterais desiguais).
    property bool centerByInk: false
    // Ajuste fino da posição do rótulo, em px.
    property real labelOffsetX: 0
    property real labelOffsetY: 0

    contentItem: Item {
        // Largura inteira: frações deslocariam os botões seguintes da grade de
        // pixels, e o texto (que se alinha a ela) sairia do centro do fundo.
        implicitWidth: Math.ceil(contentRow.implicitWidth)
        implicitHeight: contentRow.implicitHeight

        Row {
            id: contentRow
            anchors.centerIn: parent
            spacing: 10

            Image {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.iconSource !== ""
                source: root.iconSource
                width: root.iconSize
                height: root.iconSize
                sourceSize: Qt.size(root.iconSize * 2, root.iconSize * 2)
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
                asynchronous: true
            }
        
            // Default label shown when `text` property is used.
            Text {
                id: label
                anchors.verticalCenter: parent.verticalCenter
                text: root.text
                visible: root.text !== "" && root.text !== undefined
                font.family: root.fontFamily
                font.pixelSize: root.fontSize
                font.weight: Font.Bold
                color: root.active ? Theme.textStrong : Theme.barText
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                transform: Translate {
                    x: (root.centerByInk ? Math.round(label.implicitWidth / 2
                        - inkMetrics.tightBoundingRect.x - inkMetrics.tightBoundingRect.width / 2) : 0)
                        + root.labelOffsetX
                    y: root.labelOffsetY
                }

                TextMetrics {
                    id: inkMetrics
                    font: label.font
                    text: root.centerByInk ? label.text : ""
                }
            }
        }
    }


    onHoveredChanged: {
        if (hovered && root.tooltip) {
            // QsWindow dá o ShellScreen da janela; o screen do QQuickWindow
            // (Window.window) volta o principal nas barras secundárias.
            const screen = root.tooltipScreen ?? root.QsWindow.window?.screen
                ?? Screens.byName(root.Window.window?.screen?.name ?? "") ?? Screens.primary
            TooltipManager.show(root, root.tooltip, screen);
        } else {
            TooltipManager.hide(root);
        }
    }
}
