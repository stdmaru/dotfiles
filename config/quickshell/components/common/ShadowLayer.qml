import qs.config
import QtQuick
import QtQuick.Effects

// Sombra projetada pelas superfícies do shell (Config.shadow_enabled). Os
// filhos são desenhados normalmente; com a sombra ligada, viram uma camada
// com MultiEffect, e a sombra sai do contorno da união de todos eles. Assim
// a moldura, a barra e os painéis que brotam dela projetam uma sombra só, sem
// emendas onde se encontram.
//
// Em janelas à parte (lançador, menu do sistema), `clipToWorkArea` recorta a
// sombra à área das janelas, para ela não cair sobre a barra e a moldura,
// que estão em outra janela.
//
// `bleed` aumenta a camada para além das bordas do item. O desfoque da sombra
// considera transparente tudo que fica fora da camada, então uma superfície
// estreita encostada na borda (as laterais e a base da moldura) projeta uma
// sombra fraca demais para se ver. Com a camada maior e a superfície
// estendida até ela, a sombra sai com a mesma força em todos os lados.
Item {
    id: root

    default property alias surfaces: content.data
    property bool clipToWorkArea: false
    property real bleed: 0

    readonly property real workSide: clipToWorkArea && Config.frame_enabled ? Config.frame_thickness : 0
    readonly property real workTop: clipToWorkArea ? Config.bar_bottom : 0

    Item {
        id: viewport

        x: root.workSide
        y: root.workTop
        width: root.width - 2 * root.workSide
        height: root.height - root.workTop - root.workSide
        clip: root.clipToWorkArea && Config.shadow_enabled

        Item {
            id: source

            x: -viewport.x - root.bleed
            y: -viewport.y - root.bleed
            width: root.width + 2 * root.bleed
            height: root.height + 2 * root.bleed

            layer.enabled: Config.shadow_enabled
            layer.effect: Item {
                id: effect

                // Textura da camada, entregue pelo layer.
                property var source
                // Quanto a sombra avança além do contorno antes de desfocar.
                // Faz o papel do antigo deslocamento para baixo, só que para
                // todos os lados, então a sombra tem a mesma cara em cima,
                // nas laterais e embaixo.
                readonly property real spread: Math.round(Config.shadow_size / 8)
                readonly property real diagonal: spread * Math.SQRT1_2

                // Silhueta preta das superfícies, alargada por cópias
                // deslocadas em oito direções.
                Item {
                    id: silhouette

                    anchors.fill: parent
                    visible: false
                    layer.enabled: true

                    Repeater {
                        model: [
                            Qt.point(0, 0),
                            Qt.point(effect.spread, 0), Qt.point(-effect.spread, 0),
                            Qt.point(0, effect.spread), Qt.point(0, -effect.spread),
                            Qt.point(effect.diagonal, effect.diagonal), Qt.point(-effect.diagonal, effect.diagonal),
                            Qt.point(effect.diagonal, -effect.diagonal), Qt.point(-effect.diagonal, -effect.diagonal)
                        ]

                        MultiEffect {
                            required property point modelData

                            x: modelData.x
                            y: modelData.y
                            width: silhouette.width
                            height: silhouette.height
                            source: effect.source
                            autoPaddingEnabled: false
                            // Pinta de preto mantendo a transparência. Com
                            // brightness: -1 as áreas vazias também ficavam
                            // pretas e a sombra escurecia a tela inteira.
                            colorization: 1
                            colorizationColor: "black"
                        }
                    }
                }

                // A sombra: a silhueta desfocada.
                MultiEffect {
                    anchors.fill: parent
                    source: silhouette
                    blurEnabled: true
                    blur: 1
                    blurMax: Config.shadow_size
                    opacity: Config.shadow_opacity
                }

                // As superfícies por cima da sombra.
                ShaderEffect {
                    anchors.fill: parent
                    property var source: effect.source
                }
            }

            Item {
                id: content

                x: root.bleed
                y: root.bleed
                width: root.width
                height: root.height
            }
        }
    }
}
