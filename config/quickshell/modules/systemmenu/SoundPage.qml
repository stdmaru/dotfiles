pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import Quickshell
import Quickshell.Services.Pipewire
import QtQuick

// Página "Som" do menu do sistema: a saída atual em destaque, o microfone,
// e as abas de saídas e de volume por aplicativo.
Column {
    id: page

    // Aba selecionada: "outputs" ou "applications".
    property string tab: "outputs"

    spacing: 11

    readonly property var streamNodes: Audio.streams
    readonly property var appGroups: {
        const groups = Object.create(null)
        for (const node of streamNodes) {
            const props = node.properties ?? ({})
            const mediaClass = String(props["media.class"] || node.type || "")
            if (mediaClass.includes("Input/Audio") || mediaClass.includes("Audio/Source"))
                continue
            const name = String(props["application.name"]
                || props["application.process.binary"]
                || node.description
                || node.name
                || "Aplicativo")
            if (!groups[name])
                groups[name] = { name: name, nodes: [] }
            groups[name].nodes.push(node)
        }
        return Object.values(groups)
    }
    readonly property var output: Audio.sink ? Audio.deviceInfo(Audio.sink) : null
    readonly property var input: Audio.source ? Audio.deviceInfo(Audio.source) : null

    function volumeGlyph(volume: real, muted: bool): string {
        return muted || volume <= 0 ? "󰖁"
            : volume < 0.34 ? "󰕿"
            : volume < 0.67 ? "󰖀" : "󰕾"
    }

    function percent(volume: real): string {
        return `${Math.round(volume * 100)}%`
    }

    function appIconFor(group) {
        const firstNode = group.nodes[0]
        const props = firstNode?.properties ?? ({})
        const fallback = "application-x-executable"
        const explicitIcon = String(props["application.icon-name"]
            || props["application.icon"] || "").trim()

        if (explicitIcon) {
            if (explicitIcon.startsWith("/") || explicitIcon.startsWith("file://"))
                return explicitIcon
            return Quickshell.iconPath(explicitIcon, fallback)
        }

        const candidates = [
            props["application.id"],
            props["application.process.binary"],
            group.name
        ]
        for (const candidate of candidates) {
            const identity = String(candidate || "").trim()
            if (!identity)
                continue
            const entry = DesktopEntries.heuristicLookup(identity)
            if (entry?.icon)
                return Quickshell.iconPath(entry.icon, fallback)
        }

        return Utils.getAppIcon(group.name, fallback)
    }

    // Volumes por aplicativo e propriedades das saídas (nomes legíveis) só
    // chegam de nós acompanhados; só com a página aberta.
    PwObjectTracker {
        objects: page.streamNodes.concat(Audio.outputs)
    }

    Text {
        text: "Som"
        color: Theme.text
        font.family: Theme.font_ui
        font.pixelSize: 17
        font.weight: Font.DemiBold
    }

    // ---- Saída atual ----

    Rectangle {
        width: parent.width
        height: 104
        radius: Theme.radius_m
        color: Theme.base

        Rectangle {
            id: outputIcon
            x: 12
            y: 12
            width: 38
            height: 38
            radius: Theme.radius_s
            color: Audio.muted ? Theme.alpha(Theme.red, 0.15) : Theme.alpha(Theme.blue, 0.15)
            Behavior on color { ColorAnimation { duration: Config.ms(150) } }

            Text {
                anchors.centerIn: parent
                text: page.output?.glyph ?? "󰓃"
                color: Audio.muted ? Theme.red : Theme.blue
                font.family: Theme.font_nerd
                font.pixelSize: 21
            }
        }

        Column {
            anchors.left: outputIcon.right
            anchors.leftMargin: 11
            anchors.right: outputPercent.left
            anchors.rightMargin: 10
            anchors.verticalCenter: outputIcon.verticalCenter
            spacing: 2

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: page.output?.label ?? "Nenhuma saída"
                color: Theme.text
                font.family: Theme.font_ui
                font.pixelSize: 14
            }

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: [page.output?.detail, "saída padrão"].filter(part => part).join(" · ")
                color: Theme.subtext0
                font.family: Theme.font_ui
                font.pixelSize: 11
            }
        }

        Text {
            id: outputPercent
            anchors.right: parent.right
            anchors.rightMargin: 14
            anchors.verticalCenter: outputIcon.verticalCenter
            text: Audio.muted ? "Mudo" : page.percent(Audio.volume)
            color: Audio.muted ? Theme.red : Theme.textStrong
            font.family: Theme.font_display
            font.pixelSize: 20
        }

        Row {
            x: 8
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 10
            width: parent.width - 20
            spacing: 6

            MuteButton {
                anchors.verticalCenter: parent.verticalCenter
                glyph: page.volumeGlyph(Audio.volume, Audio.muted)
                muted: Audio.muted
                enabled: Audio.available
                onClicked: Audio.toggleMute()
            }

            VolumeSlider {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 40
                value: Audio.volume
                dimmed: Audio.muted
                enabled: Audio.available
                onMoved: value => Audio.setVolume(value)
            }
        }
    }

    // ---- Microfone ----

    Rectangle {
        visible: Audio.inputAvailable
        width: parent.width
        height: 50
        radius: Theme.radius_m
        color: Theme.base

        Row {
            x: 8
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 22
            spacing: 6

            MuteButton {
                anchors.verticalCenter: parent.verticalCenter
                glyph: Audio.inputMuted ? "󰍭" : "󰍬"
                muted: Audio.inputMuted
                onClicked: Audio.toggleInputMute()
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: 96
                spacing: 1

                Text {
                    text: "Microfone"
                    color: Theme.text
                    font.family: Theme.font_ui
                    font.pixelSize: 12
                }

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: Audio.inputMuted ? "Silenciado" : page.input?.label ?? ""
                    color: Audio.inputMuted ? Theme.red : Theme.overlay1
                    font.family: Theme.font_ui
                    font.pixelSize: 10
                }
            }

            VolumeSlider {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 34 - 96 - 40 - parent.spacing * 3
                value: Audio.inputVolume
                dimmed: Audio.inputMuted
                accent: Theme.mauve
                onMoved: value => Audio.setInputVolume(value)
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: 40
                horizontalAlignment: Text.AlignRight
                text: page.percent(Audio.inputVolume)
                color: Theme.subtext0
                font.family: Theme.font_ui
                font.pixelSize: 11
            }
        }
    }

    // ---- Abas ----

    Rectangle {
        width: parent.width
        height: 34
        radius: Theme.radius_s
        color: Theme.base

        Rectangle {
            id: tabHighlight
            y: 3
            x: 3 + (page.tab === "applications" ? (parent.width - 6) / 2 : 0)
            width: (parent.width - 6) / 2
            height: parent.height - 6
            radius: Theme.radius_s - 2
            color: Theme.surface0
            Behavior on x { NumberAnimation { duration: Config.ms(220); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
        }

        Row {
            anchors.fill: parent
            anchors.margins: 3

            Repeater {
                model: [
                    { id: "outputs", label: "Saídas", count: Audio.outputs.length },
                    { id: "applications", label: "Aplicativos", count: page.appGroups.length }
                ]

                delegate: Item {
                    id: tabItem
                    required property var modelData
                    readonly property bool selected: page.tab === modelData.id

                    width: parent.width / 2
                    height: parent.height

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: tabItem.modelData.label
                            color: tabItem.selected ? Theme.text : Theme.subtext0
                            font.family: Theme.font_ui
                            font.pixelSize: 12
                            font.weight: tabItem.selected ? Font.DemiBold : Font.Normal
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: tabItem.modelData.count > 0
                            width: Math.max(height, tabCount.implicitWidth + 8)
                            height: 16
                            radius: 8
                            color: tabItem.selected ? Theme.alpha(Theme.blue, 0.2) : Theme.surface0

                            Text {
                                id: tabCount
                                anchors.centerIn: parent
                                text: tabItem.modelData.count
                                color: tabItem.selected ? Theme.blue : Theme.overlay1
                                font.family: Theme.font_ui
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: page.tab = tabItem.modelData.id
                    }
                }
            }
        }
    }

    // ---- Lista da aba ----

    Rectangle {
        width: parent.width
        height: Math.min(list.contentHeight + 8, 214)
        radius: Theme.radius_m
        color: Theme.base
        clip: true

        Behavior on height { NumberAnimation { duration: Config.ms(200); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

        Flickable {
            id: list
            anchors.fill: parent
            anchors.margins: 4
            contentHeight: page.tab === "outputs" ? outputsColumn.height : appsColumn.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            // Saídas: a linha inteira escolhe a padrão.
            Column {
                id: outputsColumn
                visible: page.tab === "outputs"
                width: parent.width

                Repeater {
                    model: Audio.outputs

                    delegate: Item {
                        id: outputRow
                        required property var modelData
                        required property int index
                        readonly property var info: Audio.deviceInfo(modelData)
                        readonly property bool current: Pipewire.defaultAudioSink === modelData

                        width: outputsColumn.width
                        height: 36

                        Rectangle {
                            visible: outputRow.index > 0
                            x: 10
                            width: parent.width - 20
                            height: 1
                            color: Theme.alpha(Theme.text, 0.06)
                        }

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 2
                            radius: Theme.radius_s
                            color: outputMouse.pressed ? Theme.surface1
                                : outputMouse.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
                            Behavior on color { ColorAnimation { duration: Config.ms(120) } }
                        }

                        Text {
                            id: outputGlyph
                            x: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            horizontalAlignment: Text.AlignHCenter
                            text: outputRow.info.glyph
                            color: outputRow.current ? Theme.blue : Theme.overlay1
                            font.family: Theme.font_nerd
                            font.pixelSize: 16
                        }

                        // Nome e, ao lado, o tipo.
                        Text {
                            anchors.left: outputGlyph.right
                            anchors.leftMargin: 8
                            anchors.right: radio.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            textFormat: Text.StyledText
                            text: outputRow.info.detail
                                ? `${outputRow.info.label}&nbsp;&nbsp;<font color="${Theme.overlay0}" size="2">${outputRow.info.detail}</font>`
                                : outputRow.info.label
                            color: outputRow.current ? Theme.text : Theme.subtext0
                            font.family: Theme.font_ui
                            font.pixelSize: 12
                            font.weight: outputRow.current ? Font.DemiBold : Font.Normal
                        }

                        // Escolhida: anel com o ponto no meio.
                        Rectangle {
                            id: radio
                            anchors.right: parent.right
                            anchors.rightMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            width: 16
                            height: 16
                            radius: 8
                            color: "transparent"
                            border.width: 2
                            border.color: outputRow.current ? Theme.blue : Theme.surface2
                            Behavior on border.color { ColorAnimation { duration: Config.ms(150) } }

                            Rectangle {
                                anchors.centerIn: parent
                                width: 6
                                height: 6
                                radius: 3
                                color: Theme.blue
                                scale: outputRow.current ? 1 : 0
                                Behavior on scale { NumberAnimation { duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_pop_curve } }
                            }
                        }

                        MouseArea {
                            id: outputMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Audio.setDefaultOutput(outputRow.modelData)
                        }
                    }
                }

                Text {
                    visible: Audio.outputs.length === 0
                    width: parent.width
                    height: 44
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: "Nenhuma saída de áudio encontrada"
                    color: Theme.overlay0
                    font.family: Theme.font_ui
                    font.pixelSize: 12
                }
            }

            // Aplicativos: volume (até 150%) e mudo de cada um.
            Column {
                id: appsColumn
                visible: page.tab === "applications"
                width: parent.width

                Repeater {
                    model: page.appGroups

                    delegate: Item {
                        id: appRow
                        required property var modelData
                        required property int index

                        readonly property var streams: modelData.nodes.filter(node => node.audio !== null)
                        readonly property real appVolume: streams.length === 0 ? 0
                            : streams.reduce((sum, node) => sum + node.audio.volume, 0) / streams.length
                        readonly property bool appMuted: streams.length > 0
                            && streams.every(node => node.audio.muted)
                        // Acima de 100% (com folga para o arredondamento do PipeWire).
                        readonly property bool amplified: Math.round(appVolume * 100) > 100

                        width: appsColumn.width
                        height: 40

                        Rectangle {
                            visible: appRow.index > 0
                            x: 10
                            width: parent.width - 20
                            height: 1
                            color: Theme.alpha(Theme.text, 0.06)
                        }

                        // O ícone do app é o botão de mudo.
                        Rectangle {
                            id: appMute
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            radius: 15
                            color: appRow.appMuted ? Theme.alpha(Theme.red, appMuteMouse.containsMouse ? 0.28 : 0.18)
                                : appMuteMouse.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
                            Behavior on color { ColorAnimation { duration: Config.ms(150) } }

                            Image {
                                anchors.centerIn: parent
                                width: 20
                                height: 20
                                source: page.appIconFor(appRow.modelData)
                                sourceSize: Qt.size(40, 40)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                mipmap: true
                                asynchronous: true
                                opacity: appRow.appMuted ? 0.35 : 1
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                visible: appRow.appMuted
                                text: "\udb81\udd81"
                                color: Theme.red
                                font.family: Theme.font_nerd
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: appMuteMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const mute = !appRow.appMuted
                                    for (const node of appRow.streams)
                                        node.audio.muted = mute
                                }
                            }
                        }

                        Text {
                            id: appName
                            anchors.left: appMute.right
                            anchors.leftMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 92
                            elide: Text.ElideRight
                            text: appRow.modelData.name
                            color: appRow.appMuted ? Theme.overlay1 : Theme.text
                            font.family: Theme.font_ui
                            font.pixelSize: 12
                        }

                        VolumeSlider {
                            anchors.left: appName.right
                            anchors.leftMargin: 6
                            anchors.right: appPercent.left
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            maximum: 1.5
                            value: appRow.appVolume
                            dimmed: appRow.appMuted
                            accent: appRow.amplified ? Theme.yellow : Theme.blue
                            onMoved: value => {
                                for (const node of appRow.streams) {
                                    node.audio.volume = value
                                    if (node.audio.muted && value > 0)
                                        node.audio.muted = false
                                }
                            }
                        }

                        Text {
                            id: appPercent
                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 36
                            horizontalAlignment: Text.AlignRight
                            text: appRow.appMuted ? "Mudo" : page.percent(appRow.appVolume)
                            color: appRow.appMuted ? Theme.red
                                : appRow.amplified ? Theme.yellow : Theme.subtext0
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                        }
                    }
                }

                Column {
                    visible: page.appGroups.length === 0
                    width: parent.width
                    height: 64
                    topPadding: 14
                    spacing: 3

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Nenhum aplicativo tocando áudio"
                        color: Theme.subtext0
                        font.family: Theme.font_ui
                        font.pixelSize: 12
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Os apps aparecem aqui enquanto reproduzem som"
                        color: Theme.overlay0
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                    }
                }
            }
        }
    }

    // Mixer completo.
    Item {
        width: parent.width
        height: 22

        Row {
            id: mixerLink
            anchors.right: parent.right
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰘮"
                color: mixerMouse.containsMouse ? Theme.blue : Theme.overlay1
                font.family: Theme.font_nerd
                font.pixelSize: 13
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Mixer avançado"
                color: mixerMouse.containsMouse ? Theme.text : Theme.overlay1
                font.family: Theme.font_ui
                font.pixelSize: 11
            }
        }

        MouseArea {
            id: mixerMouse
            anchors.fill: mixerLink
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Quickshell.execDetached(["pavucontrol"])
        }
    }
}
