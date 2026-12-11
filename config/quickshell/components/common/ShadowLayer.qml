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
            // A sombra nativa do MultiEffect: sai do alfa da própria camada e
            // desenha as superfícies por cima, num efeito só. Antes a silhueta
            // passava por uma camada oculta intermediária (nove cópias
            // pintadas de preto), que às vezes ficava presa opaca e cobria a
            // tela inteira com um véu escuro até a sombra ser religada.
            layer.effect: MultiEffect {
                autoPaddingEnabled: false
                shadowEnabled: true
                shadowColor: "black"
                shadowBlur: 1
                blurMax: Config.shadow_size
                shadowOpacity: Config.shadow_opacity
                shadowHorizontalOffset: 0
                shadowVerticalOffset: 0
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
