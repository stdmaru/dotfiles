pragma ComponentBehavior: Bound

import qs.config
import qs.components.common
import qs.controllers
import QtQuick

// Indicador de volume: brota da borda de baixo da moldura (como os painéis
// brotam da barra) quando o volume, o mudo ou a saída de áudio mudam, e se
// recolhe sozinho. Sem moldura, aparece como um cartão flutuante.
//
// Ocupa a tela toda do monitor principal, mas não recebe cliques: a janela só
// aceita entrada nas regiões da sua máscara.
Item {
    id: root

    readonly property real panelWidth: 300
    readonly property real panelHeight: 58
    // Altura ocupada pela doca de janelas, quando aberta: o indicador vai
    // para cima dela, como cartão flutuante.
    property real liftedBy: 0
    readonly property bool docked: Config.frame_enabled && liftedBy <= 0
    // Borda de onde o indicador brota (ou a margem, sem moldura).
    readonly property real bottomEdge: height - (docked ? Config.frame_thickness
        : Math.max(16, (Config.frame_enabled ? Config.frame_thickness : 0) + liftedBy + 10))
    readonly property real percent: Math.round(Audio.volume * 100)
    readonly property string deviceName: Audio.sink?.description || Audio.sink?.nickname
        || Audio.sink?.name || "Saída de áudio"

    property bool open: false
    property real progress: open ? 1 : 0

    anchors.fill: parent
    visible: progress > 0

    Behavior on progress {
        NumberAnimation {
            duration: root.open ? Config.notification_panel_ms : Config.motion_effect_ms + 80
            easing.type: Easing.BezierSpline; easing.bezierCurve: root.open ? Config.motion_standard_curve : Config.motion_exit_curve
        }
    }

    // Ao iniciar e ao trocar de saída, o volume "muda" sem o usuário mexer.
    Timer {
        id: settle
        interval: 800
        running: true
    }

    Timer {
        id: hideTimer
        interval: 1500
        onTriggered: root.open = false
    }

    function show(): void {
        if (settle.running || !Audio.available || Session.locked)
            return
        root.open = true
        hideTimer.restart()
    }

    Connections {
        target: Audio

        function onVolumeChanged(): void { root.show() }
        function onMutedChanged(): void { root.show() }
        function onSinkChanged(): void {
            // Mostra a saída nova assim que o volume dela estiver disponível.
            if (!settle.running)
                deviceSwitch.restart()
            settle.restart()
        }
    }

    Timer {
        id: deviceSwitch
        interval: 850
        onTriggered: {
            if (!Audio.available || Session.locked)
                return
            root.open = true
            hideTimer.restart()
        }
    }

    Connections {
        target: Session
        function onLockedChanged(): void {
            if (Session.locked)
                root.open = false
        }
    }

    // Fundo encaixado: a silhueta dos painéis, de cabeça para baixo, com as
    // rampas descendo até a borda da moldura.
    DockSilhouette {
        visible: root.docked
        x: panel.x
        y: panel.y
        width: panel.width
        height: panel.height
        transform: Scale {
            origin.y: root.docked ? panel.height / 2 : 0
            yScale: -1
        }
    }

    Rectangle {
        id: panel

        width: root.panelWidth
        height: root.docked ? root.panelHeight * root.progress : root.panelHeight
        x: Math.round((root.width - width) / 2)
        y: root.bottomEdge - height
        // Encaixado, o fundo é a silhueta; flutuante, o próprio cartão.
        color: root.docked ? "transparent" : Theme.crust
        radius: Theme.radius_l
        border.width: root.docked ? 0 : 1
        border.color: Theme.outline
        opacity: root.docked ? 1 : root.progress
        scale: root.docked ? 1 : 0.94 + 0.06 * root.progress
        transformOrigin: Item.Bottom
        clip: true

        Item {
            id: content
            // Ancorado embaixo: quando o painel cresce, o conteúdo sobe junto.
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: root.panelHeight
            opacity: Math.max(0, root.progress * 1.6 - 0.6)

            Text {
                id: glyph
                anchors.left: parent.left
                anchors.leftMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                width: 26
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.font_nerd
                font.pixelSize: 24
                color: Audio.muted ? Theme.overlay1 : Theme.blue
                text: Audio.muted || root.percent === 0 ? "󰖁"
                    : root.percent < 34 ? "󰕿"
                    : root.percent < 67 ? "󰖀" : "󰕾"
            }

            Text {
                id: value
                anchors.right: parent.right
                anchors.rightMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                width: 40
                horizontalAlignment: Text.AlignRight
                font.family: Theme.font_display
                font.pixelSize: 15
                font.features: { "tnum": 1 }
                color: Audio.muted ? Theme.overlay1 : Theme.text
                text: Audio.muted ? "Mudo" : `${root.percent}%`
            }

            Column {
                anchors.left: glyph.right
                anchors.leftMargin: 12
                anchors.right: value.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    font.family: Theme.font_ui
                    font.pixelSize: 11
                    color: Theme.subtext0
                    text: root.deviceName
                }

                Rectangle {
                    id: track
                    width: parent.width
                    height: 6
                    radius: 3
                    color: Theme.surface1

                    Rectangle {
                        width: Math.max(track.height, track.width * Math.min(1, Audio.volume))
                        height: parent.height
                        radius: parent.radius
                        visible: Audio.volume > 0
                        color: Audio.muted ? Theme.overlay0 : Theme.blue

                        Behavior on width {
                            NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                        }
                        Behavior on color {
                            ColorAnimation { duration: Config.ui_color_ms }
                        }
                    }
                }
            }
        }
    }
}
