pragma ComponentBehavior: Bound

import qs.config
import qs.components.common
import qs.controllers
import QtQuick

// Página de clima da bandeja: condição atual, próximas horas, detalhes e a
// previsão de cinco dias com a faixa de cada dia sobre a da semana.
Item {
    id: root

    readonly property real gap: 12
    // Extremos da semana, para as faixas dos dias ficarem na mesma escala.
    readonly property real weekMin: Weather.forecast.length
        ? Math.min(...Weather.forecast.map(day => day.min)) : 0
    readonly property real weekMax: Weather.forecast.length
        ? Math.max(...Weather.forecast.map(day => day.max)) : 1

    implicitHeight: content.implicitHeight

    function capitalized(text: string): string {
        return text ? text.charAt(0).toUpperCase() + text.slice(1) : ""
    }

    function degrees(value: real): string {
        return `${Math.round(value)}°`
    }

    function dayName(day, index: int): string {
        if (index === 0)
            return "Hoje"
        const parts = day.date.split("-").map(Number)
        const date = new Date(parts[0], parts[1] - 1, parts[2])
        return ["Dom", "Seg", "Ter", "Qua", "Qui", "Sex", "Sáb"][date.getDay()]
    }

    Column {
        id: content
        anchors.fill: parent
        spacing: root.gap

        // Cabeçalho: local, hora da leitura e atalho para o navegador.
        Item {
            id: header
            width: parent.width
            height: 38

            Column {
                anchors.left: parent.left
                anchors.right: headerButtons.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    font.family: Theme.font_display
                    font.pixelSize: 18
                    color: Theme.text
                    text: Weather.hasData
                        ? Weather.placeLabel({ name: Weather.region, state: Weather.state })
                        : "Clima"
                }

                Text {
                    font.family: Theme.font_ui
                    font.pixelSize: 10
                    color: Theme.overlay1
                    text: !Weather.configured ? "Ainda não configurado"
                        : Weather.hasData ? `Atualizado às ${Weather.updatedAt}`
                        : Weather.lastError || "Carregando…"
                }
            }

            // Atalhos: configurar o clima e abrir a previsão no navegador.
            Row {
                id: headerButtons
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Repeater {
                    model: [
                        { glyph: "\uf2f9", tooltip: "", show: Weather.configured, action: "refresh" },
                        { glyph: "\uf013", tooltip: "Configurar", show: Weather.configured, action: "setup" },
                        { glyph: "\uf35d", tooltip: "Abrir no navegador", show: Weather.hasData, action: "browser" }
                    ].filter(button => button.show)

                    delegate: Rectangle {
                        id: headerButton

                        required property var modelData
                        readonly property bool isRefresh: modelData.action === "refresh"
                        // Lido pelo TooltipManager para confirmar o hover antes de mostrar a dica.
                        readonly property bool hovered: buttonArea.containsMouse
                        // Atualizar fica indisponível durante a busca e nos
                        // 5 minutos seguintes a cada ida ao serviço.
                        readonly property bool available: !isRefresh || Weather.canRefresh
                        readonly property string tooltipText: !isRefresh ? modelData.tooltip
                            : Weather.refreshing ? "Atualizando…"
                            : Weather.coolingDown
                                ? `Aguarde ${Math.floor(Weather.cooldownRemainingSec / 60)}:${String(Weather.cooldownRemainingSec % 60).padStart(2, "0")}`
                            : "Atualizar agora"

                        width: 30
                        height: 30
                        radius: Theme.radius_s
                        color: buttonArea.pressed && available ? Theme.surface1
                            : buttonArea.containsMouse && available ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)

                        onTooltipTextChanged: {
                            if (buttonArea.containsMouse)
                                TooltipManager.show(headerButton, tooltipText)
                        }

                        Behavior on color {
                            ColorAnimation { duration: Config.ui_color_ms; easing.type: Easing.OutCubic }
                        }

                        Text {
                            id: buttonGlyph
                            anchors.centerIn: parent
                            font.family: Theme.font_awesome
                            font.weight: Font.Black
                            font.pixelSize: 12
                            color: buttonArea.containsMouse && headerButton.available ? Theme.text : Theme.overlay1
                            opacity: headerButton.available || Weather.refreshing ? 1 : 0.45
                            text: headerButton.modelData.glyph

                            Behavior on opacity {
                                NumberAnimation { duration: Config.ui_color_ms; easing.type: Easing.OutCubic }
                            }

                            // Gira enquanto busca e termina a volta ao acabar.
                            RotationAnimation on rotation {
                                running: headerButton.isRefresh && Weather.refreshing
                                from: 0
                                to: 360
                                duration: 900
                                loops: Animation.Infinite
                                onRunningChanged: if (!running) buttonGlyph.rotation = 0
                            }
                        }

                        MouseArea {
                            id: buttonArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: headerButton.available ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onContainsMouseChanged: {
                                if (containsMouse)
                                    TooltipManager.show(headerButton, headerButton.tooltipText)
                                else
                                    TooltipManager.hide(headerButton)
                            }
                            onClicked: {
                                if (headerButton.isRefresh) {
                                    Weather.manualRefresh()
                                } else if (headerButton.modelData.action === "setup") {
                                    WeatherSetup.open()
                                } else {
                                    Notifications.trayOpen = false
                                    Weather.openInBrowser()
                                }
                            }
                        }
                    }
                }
            }
        }

        // Ainda sem serviço ou local: convite para o assistente.
        Rectangle {
            id: setupCard
            visible: !Weather.configured
            width: parent.width
            height: setupColumn.implicitHeight + 44
            radius: Theme.radius_m
            color: Theme.base

            Column {
                id: setupColumn
                anchors.centerIn: parent
                width: parent.width - 48
                spacing: 10

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    font.family: Theme.font_nerd
                    font.pixelSize: 54
                    color: Theme.sky
                    text: "\ue21d"
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    font.family: Theme.font_display
                    font.pixelSize: 17
                    color: Theme.text
                    text: "Configure o clima"
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    font.family: Theme.font_ui
                    font.pixelSize: 12
                    color: Theme.subtext0
                    text: "Escolha o serviço, informe a chave da API e defina o local, por busca ou automaticamente."
                }

                Item { width: 1; height: 4 }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: startLabel.implicitWidth + 36
                    height: 36
                    radius: Theme.radius_s
                    color: startArea.pressed ? Theme.sapphire : Theme.blue
                    scale: startArea.containsMouse && !startArea.pressed ? 1.03 : 1

                    Behavior on scale {
                        NumberAnimation { duration: Config.ui_hover_ms; easing.type: Easing.OutCubic }
                    }

                    Text {
                        id: startLabel
                        anchors.centerIn: parent
                        font.family: Theme.font_ui
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: Theme.crust
                        text: "Configurar"
                    }

                    MouseArea {
                        id: startArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: WeatherSetup.open()
                    }
                }
            }
        }

        // Condição atual.
        Item {
            id: hero
            visible: Weather.configured
            width: parent.width
            height: 84

            WeatherIcon {
                id: heroGlyph
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 76
                height: 76
                visible: Weather.hasData
                condition: Weather.condition
                isDay: Weather.isDay
            }

            Column {
                anchors.left: heroGlyph.right
                anchors.leftMargin: 14
                anchors.right: heroRange.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: -2

                Text {
                    font.family: Theme.font_display
                    font.pixelSize: 46
                    color: Theme.textStrong
                    text: Weather.hasData
                        ? `${Weather.tempCurrent}${Config.temperature_metric}`
                        : `--${Config.temperature_metric}`
                }

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    font.family: Theme.font_ui
                    font.pixelSize: 13
                    color: Theme.subtext0
                    text: root.capitalized(Weather.description)
                }
            }

            Column {
                id: heroRange
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: Weather.hasData
                spacing: 4

                Row {
                    anchors.right: parent.right
                    spacing: 10

                    Text {
                        font.family: Theme.font_display
                        font.pixelSize: 13
                        color: Theme.text
                        text: `↑ ${root.degrees(Weather.tempMax)}`
                    }

                    Text {
                        font.family: Theme.font_display
                        font.pixelSize: 13
                        color: Theme.overlay1
                        text: `↓ ${root.degrees(Weather.tempMin)}`
                    }
                }

                Text {
                    anchors.right: parent.right
                    font.family: Theme.font_ui
                    font.pixelSize: 11
                    color: Theme.overlay1
                    text: `Sensação ${root.degrees(Weather.tempFeelsLike)}`
                }
            }
        }

        // Próximas horas, de 3 em 3.
        Rectangle {
            id: hourlyCard
            visible: Weather.configured
            width: parent.width
            height: 88
            radius: Theme.radius_m
            color: Theme.base

            Row {
                id: hourlyRow
                anchors.fill: parent
                anchors.margins: 8

                Repeater {
                    model: Weather.hourly

                    delegate: Column {
                        id: hour
                        required property var modelData
                        required property int index

                        width: hourlyRow.width / Math.max(1, Weather.hourly.length)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            font.family: Theme.font_ui
                            font.pixelSize: 10
                            color: hour.index === 0 ? Theme.text : Theme.subtext0
                            // A primeira entrada é a faixa de 3h em curso.
                            text: hour.index === 0 ? "Agora" : hour.modelData.time
                        }

                        WeatherIcon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 28
                            height: 28
                            condition: hour.modelData.condition ?? "cloudy"
                            isDay: hour.modelData.isDay ?? true
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            font.family: Theme.font_display
                            font.pixelSize: 12
                            color: Theme.text
                            text: root.degrees(hour.modelData.temp)
                        }

                        // Chance de chuva; some quando é desprezível.
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            font.family: Theme.font_ui
                            font.pixelSize: 9
                            color: Theme.sky
                            opacity: hour.modelData.pop >= 10 ? 1 : 0
                            text: `${hour.modelData.pop}%`
                        }
                    }
                }
            }
        }

        // Detalhes da condição atual, em duas linhas de três.
        Grid {
            id: details
            visible: Weather.configured
            width: parent.width
            columns: 3
            spacing: 8

            readonly property real tileWidth: (width - spacing * (columns - 1)) / columns

            Repeater {
                model: [
                    { glyph: "", label: "Umidade", value: `${Weather.humidity}%` },
                    { glyph: "", label: "Vento", value: `${Weather.windSpeed} km/h ${Weather.windDirection}` },
                    { glyph: "", label: "Pressão", value: `${Weather.pressure} hPa` },
                    { glyph: "\uf0c2", label: "Nuvens", value: `${Weather.cloudiness}%` },
                    { glyph: "", label: "Nascer", value: Weather.sunrise || "--" },
                    { glyph: "", label: "Pôr do sol", value: Weather.sunset || "--" }
                ]

                delegate: Rectangle {
                    id: tile
                    required property var modelData

                    width: details.tileWidth
                    height: 48
                    radius: Theme.radius_m
                    color: Theme.base

                    Text {
                        id: tileGlyph
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24
                        horizontalAlignment: Text.AlignHCenter
                        font.family: Theme.font_nerd
                        font.pixelSize: 24
                        color: Theme.sapphire
                        text: tile.modelData.glyph
                    }

                    Column {
                        anchors.left: tileGlyph.right
                        anchors.leftMargin: 6
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            font.family: Theme.font_ui
                            font.pixelSize: 9
                            color: Theme.overlay1
                            text: tile.modelData.label
                        }

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            font.family: Theme.font_display
                            font.pixelSize: 12
                            color: Theme.text
                            text: Weather.hasData ? tile.modelData.value : "--"
                        }
                    }
                }
            }
        }

        // Previsão de cinco dias: a faixa colorida é a variação do dia dentro
        // da variação da semana.
        Rectangle {
            id: daysCard
            visible: Weather.configured
            width: parent.width
            height: daysColumn.implicitHeight + 16
            radius: Theme.radius_m
            color: Theme.base

            Column {
                id: daysColumn
                anchors.fill: parent
                anchors.margins: 8
                anchors.leftMargin: 12
                anchors.rightMargin: 12

                Repeater {
                    model: Weather.forecast

                    delegate: Item {
                        id: dayRow
                        required property var modelData
                        required property int index

                        readonly property real span: Math.max(1, root.weekMax - root.weekMin)

                        width: daysColumn.width
                        height: 28

                        Text {
                            id: dayLabel
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: 44
                            font.family: dayRow.index === 0 ? Theme.font_display : Theme.font_ui
                            font.pixelSize: 12
                            color: dayRow.index === 0 ? Theme.text : Theme.subtext0
                            text: root.dayName(dayRow.modelData, dayRow.index)
                        }

                        WeatherIcon {
                            id: dayGlyph
                            anchors.left: dayLabel.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 26
                            height: 26
                            condition: dayRow.modelData.condition ?? "cloudy"
                        }

                        Text {
                            id: dayMin
                            anchors.left: dayGlyph.right
                            anchors.leftMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            horizontalAlignment: Text.AlignRight
                            font.family: Theme.font_ui
                            font.pixelSize: 12
                            color: Theme.overlay1
                            text: root.degrees(dayRow.modelData.min)
                        }

                        Text {
                            id: dayMax
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            horizontalAlignment: Text.AlignRight
                            font.family: Theme.font_display
                            font.pixelSize: 12
                            color: Theme.text
                            text: root.degrees(dayRow.modelData.max)
                        }

                        Rectangle {
                            id: track
                            anchors.left: dayMin.right
                            anchors.leftMargin: 10
                            anchors.right: dayMax.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            height: 6
                            radius: 3
                            color: Theme.surface1

                            Rectangle {
                                x: track.width * (dayRow.modelData.min - root.weekMin) / dayRow.span
                                width: Math.max(height, track.width
                                    * (dayRow.modelData.max - dayRow.modelData.min) / dayRow.span)
                                height: parent.height
                                radius: parent.radius
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0; color: Theme.sky }
                                    GradientStop { position: 1; color: Theme.yellow }
                                }
                            }

                            // Temperatura de agora, só na linha de hoje.
                            Rectangle {
                                visible: dayRow.index === 0 && Weather.hasData
                                width: 10
                                height: 10
                                radius: 5
                                anchors.verticalCenter: parent.verticalCenter
                                x: Math.max(0, Math.min(track.width,
                                    track.width * (Weather.tempCurrent - root.weekMin) / dayRow.span)) - width / 2
                                color: Theme.textStrong
                                border.width: 2
                                border.color: Theme.base
                            }
                        }
                    }
                }
            }
        }
    }
}
