pragma ComponentBehavior: Bound

import qs.config
import qs.components.common
import qs.controllers
import QtQuick
import QtQuick.Shapes

// Página de clima da bandeja, no mesmo esqueleto da página de notificações:
// à esquerda, a condição atual, a curva das próximas horas e os cinco dias;
// à direita, cartões com o sol, o vento e os detalhes da leitura.
Item {
    id: root

    readonly property real gap: 15
    readonly property real cardGap: 12
    readonly property real weightSum: Config.notification_panel_left_weight
        + Config.notification_panel_right_weight
    // Extremos da semana, para as faixas dos dias ficarem na mesma escala.
    readonly property real weekMin: Weather.forecast.length
        ? Math.min(...Weather.forecast.map(day => day.min)) : 0
    readonly property real weekMax: Weather.forecast.length
        ? Math.max(...Weather.forecast.map(day => day.max)) : 1

    // Relógio para o sol andar no arco; um minuto basta.
    property real now: Date.now()

    Timer {
        interval: 60000
        repeat: true
        running: root.visible
        triggeredOnStart: true
        onTriggered: root.now = Date.now()
    }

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

    // "HH:MM" em minutos desde a meia-noite; -1 sem horário.
    function minutesOf(time: string): int {
        const match = /^(\d{1,2}):(\d{2})/.exec(time ?? "")
        return match ? Number(match[1]) * 60 + Number(match[2]) : -1
    }

    function duration(minutes: int): string {
        const hours = Math.floor(minutes / 60)
        const rest = minutes % 60
        return hours > 0 ? `${hours}h${rest > 0 ? ` ${String(rest).padStart(2, "0")}` : ""}` : `${rest} min`
    }

    // Clima configurado mas sem dados por falha (sem internet ou erro do
    // serviço): os cartões ficam vazios e o topo explica.
    readonly property bool unavailable: Weather.configured && !Weather.hasData && Weather.failed

    // Uma frase sobre a chuva nas próximas horas.
    readonly property string rainOutlook: {
        const hours = Weather.hourly ?? []
        const wet = hours.findIndex(hour => (hour.pop ?? 0) >= 40)
        if (wet < 0)
            return hours.length ? "Sem chuva prevista nas próximas horas" : ""
        const chance = hours[wet].pop
        return wet === 0 ? `Chance de chuva agora (${chance}%)`
            : `Chuva provável a partir das ${hours[wet].time} (${chance}%)`
    }

    // Ainda sem serviço ou local: convite para o assistente.
    Rectangle {
        id: setupCard
        visible: !Weather.configured
        anchors.fill: parent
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
                    NumberAnimation { duration: Config.ui_hover_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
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


    // Coluna principal.
    Item {
        id: mainPane
        visible: Weather.configured
        width: (root.width - root.gap) * Config.notification_panel_left_weight / root.weightSum
        height: root.height

        Column {
            id: content
            anchors.fill: parent
            spacing: root.cardGap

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
                            : root.unavailable ? "Indisponível" : "Carregando…"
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
                                if (buttonArea.containsMouse) {
                                    const screen = Screens.byName(headerButton.Window.window?.screen?.name ?? "") ?? Screens.primary
                                    TooltipManager.show(headerButton, tooltipText, screen)
                                }
                            }

                            Behavior on color {
                                ColorAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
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
                                    NumberAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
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
                                    if (containsMouse) {
                                        const screen = Screens.byName(headerButton.Window.window?.screen?.name ?? "") ?? Screens.primary
                                        TooltipManager.show(headerButton, headerButton.tooltipText, screen)
                                    } else {
                                        TooltipManager.hide(headerButton)
                                    }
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

            // Condição atual.
            Item {
                id: hero
                width: parent.width
                height: 92

                WeatherIcon {
                    id: heroGlyph
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: 80
                    height: 80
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
                    visible: !root.unavailable
                    spacing: 0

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
                        color: Theme.text
                        text: root.capitalized(Weather.description)
                    }

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        topPadding: 2
                        font.family: Theme.font_ui
                        font.pixelSize: 11
                        color: Theme.sky
                        visible: text !== ""
                        text: Weather.hasData ? root.rainOutlook : ""
                    }
                }

                // Clima indisponível (sem internet ou falha do serviço): o
                // motivo e uma nova tentativa, no lugar da condição atual.
                Item {
                    anchors.fill: parent
                    visible: root.unavailable

                    Text {
                        id: offlineGlyph
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        font.family: Theme.font_nerd
                        font.pixelSize: 58
                        color: Theme.overlay1
                        text: "\udb80\udd64"
                    }

                    Column {
                        anchors.left: offlineGlyph.right
                        anchors.leftMargin: 16
                        anchors.right: retryButton.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            font.family: Theme.font_display
                            font.pixelSize: 18
                            color: Theme.text
                            text: "Não foi possível obter o clima"
                        }

                        Text {
                            width: parent.width
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            font.family: Theme.font_ui
                            font.pixelSize: 12
                            color: Theme.subtext0
                            text: Weather.offline
                                ? "Sem conexão com a internet. O clima volta sozinho quando a conexão voltar."
                                : Weather.lastError
                        }
                    }

                    Rectangle {
                        id: retryButton
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !Weather.offline
                        width: retryRow.implicitWidth + 28
                        height: 34
                        radius: Theme.radius_s
                        color: retryArea.pressed ? Theme.surface1
                            : retryArea.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
                        border.width: 1
                        border.color: Theme.outline
                        opacity: Weather.refreshing ? 0.6 : 1

                        Behavior on color { ColorAnimation { duration: Config.ui_color_ms } }

                        Row {
                            id: retryRow
                            anchors.centerIn: parent
                            spacing: 8

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: Theme.font_awesome
                                font.weight: Font.Black
                                font.pixelSize: 11
                                color: Theme.subtext0
                                text: "\uf2f9"

                                RotationAnimation on rotation {
                                    running: Weather.refreshing
                                    loops: Animation.Infinite
                                    from: 0
                                    to: 360
                                    duration: 900
                                    onRunningChanged: if (!running) parent.rotation = 0
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                font.family: Theme.font_ui
                                font.pixelSize: 12
                                color: Theme.text
                                text: Weather.refreshing ? "Tentando…" : "Tentar de novo"
                            }
                        }

                        MouseArea {
                            id: retryArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: !Weather.refreshing
                            onClicked: Weather.manualRefresh()
                        }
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

            // Próximas horas, de 3 em 3: a temperatura vira uma curva.
            Rectangle {
                radius: Theme.radius_m
                color: Theme.base
                id: hourlyCard
                width: parent.width
                height: 158

                readonly property var hours: Weather.hourly ?? []
                readonly property real columnWidth: hourlyColumns.width / Math.max(1, hours.length)
                readonly property real tempMin: hours.length ? Math.min(...hours.map(hour => hour.temp)) : 0
                readonly property real tempMax: hours.length ? Math.max(...hours.map(hour => hour.temp)) : 1
                // Faixa vertical da curva dentro do cartão.
                readonly property real curveTop: 82
                readonly property real curveBottom: 118

                function pointY(temp: real): real {
                    const span = Math.max(1, tempMax - tempMin)
                    return curveBottom - (temp - tempMin) / span * (curveBottom - curveTop)
                }

                function pointX(index: int): real {
                    return hourlyColumns.x + columnWidth * (index + 0.5)
                }

                // Curva suave passando pelos pontos (Catmull-Rom), como caminho
                // SVG. Declarativa: acompanha horas, tamanho e tema sozinha, sem
                // depender de repintar um Canvas (que às vezes ficava em branco
                // quando a página carregava escondida).
                readonly property var points: hours.length < 2 || hourlyColumns.width <= 0 ? []
                    : hours.map((hour, index) => ({ x: pointX(index), y: pointY(hour.temp) }))
                readonly property string curvePath: {
                    const points = hourlyCard.points
                    if (points.length < 2)
                        return ""
                    const f = value => value.toFixed(2)
                    let path = `M ${f(points[0].x)} ${f(points[0].y)}`
                    for (let i = 0; i < points.length - 1; ++i) {
                        const p0 = points[Math.max(0, i - 1)]
                        const p1 = points[i]
                        const p2 = points[i + 1]
                        const p3 = points[Math.min(points.length - 1, i + 2)]
                        path += ` C ${f(p1.x + (p2.x - p0.x) / 6)} ${f(p1.y + (p2.y - p0.y) / 6)}`
                            + ` ${f(p2.x - (p3.x - p1.x) / 6)} ${f(p2.y - (p3.y - p1.y) / 6)}`
                            + ` ${f(p2.x)} ${f(p2.y)}`
                    }
                    return path
                }
                readonly property real fillBottom: curveBottom + 18

                Shape {
                    id: curve
                    anchors.fill: parent
                    visible: hourlyCard.curvePath !== ""
                    preferredRendererType: Shape.CurveRenderer

                    // Área sob a curva, sumindo para baixo.
                    ShapePath {
                        strokeColor: "transparent"
                        fillGradient: LinearGradient {
                            x1: 0; y1: hourlyCard.curveTop
                            x2: 0; y2: hourlyCard.fillBottom
                            GradientStop { position: 0; color: Theme.alpha(Theme.yellow, 0.16) }
                            GradientStop { position: 1; color: Theme.alpha(Theme.yellow, 0) }
                        }

                        PathSvg {
                            path: hourlyCard.curvePath === "" ? "" : hourlyCard.curvePath
                                + ` L ${hourlyCard.points[hourlyCard.points.length - 1].x.toFixed(2)} ${hourlyCard.fillBottom}`
                                + ` L ${hourlyCard.points[0].x.toFixed(2)} ${hourlyCard.fillBottom} Z`
                        }
                    }

                    ShapePath {
                        strokeColor: Theme.yellow
                        strokeWidth: 2
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin

                        PathSvg { path: hourlyCard.curvePath }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: hourlyCard.hours.length === 0
                    font.family: Theme.font_ui
                    font.pixelSize: 12
                    color: Theme.overlay1
                    text: root.unavailable ? "Previsão por hora indisponível" : "Carregando…"
                }

                Item {
                    id: hourlyColumns
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6

                    Repeater {
                        model: hourlyCard.hours

                        delegate: Item {
                            id: hour
                            required property var modelData
                            required property int index

                            x: hourlyCard.columnWidth * index
                            width: hourlyCard.columnWidth
                            height: hourlyColumns.height

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: 10
                                font.family: hour.index === 0 ? Theme.font_display : Theme.font_ui
                                font.pixelSize: 11
                                color: hour.index === 0 ? Theme.text : Theme.subtext0
                                // A primeira entrada é a faixa de 3h em curso.
                                text: hour.index === 0 ? "Agora" : hour.modelData.time
                            }

                            WeatherIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: 27
                                width: 26
                                height: 26
                                condition: hour.modelData.condition ?? "cloudy"
                                isDay: hour.modelData.isDay ?? true
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: hourlyCard.pointY(hour.modelData.temp) - height - 4
                                font.family: Theme.font_display
                                font.pixelSize: 12
                                color: Theme.text
                                text: root.degrees(hour.modelData.temp)
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: hourlyCard.pointY(hour.modelData.temp) - height / 2
                                width: 7
                                height: 7
                                radius: 3.5
                                color: Theme.yellow
                                border.width: 2
                                border.color: Theme.base
                            }

                            // Chance de chuva; apagada quando é desprezível.
                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: hourlyCard.height - height - 9
                                spacing: 3
                                opacity: hour.modelData.pop >= 10 ? 1 : 0.35

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    font.family: Theme.font_nerd
                                    font.pixelSize: 10
                                    color: hour.modelData.pop >= 10 ? Theme.sky : Theme.overlay1
                                    text: ""
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    font.family: Theme.font_ui
                                    font.pixelSize: 10
                                    color: hour.modelData.pop >= 10 ? Theme.sky : Theme.overlay1
                                    text: `${hour.modelData.pop}%`
                                }
                            }
                        }
                    }
                }
            }

            // Cinco dias: a faixa colorida é a variação do dia dentro da
            // variação da semana. Preenche a altura restante.
            Rectangle {
                radius: Theme.radius_m
                color: Theme.base
                id: daysCard
                width: parent.width
                height: Math.max(16 + Math.max(1, Weather.forecast.length) * 30,
                    content.height - header.height - hero.height - hourlyCard.height - root.cardGap * 3)

                Text {
                    anchors.centerIn: parent
                    visible: Weather.forecast.length === 0
                    font.family: Theme.font_ui
                    font.pixelSize: 12
                    color: Theme.overlay1
                    text: root.unavailable ? "Previsão da semana indisponível" : "Carregando…"
                }

                Column {
                    id: daysColumn
                    anchors.fill: parent
                    anchors.topMargin: 6
                    anchors.bottomMargin: 6
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14

                    Repeater {
                        model: Weather.forecast

                        delegate: Item {
                            id: dayRow
                            required property var modelData
                            required property int index

                            readonly property real span: Math.max(1, root.weekMax - root.weekMin)

                            width: daysColumn.width
                            height: Math.max(30, daysColumn.height / Math.max(1, Weather.forecast.length))

                            // Divisória entre os dias.
                            Rectangle {
                                visible: dayRow.index > 0
                                width: parent.width
                                height: 1
                                color: Theme.alpha(Theme.surface1, 0.6)
                            }

                            Text {
                                id: dayLabel
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: 42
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
                                id: dayDescription
                                anchors.left: dayGlyph.right
                                anchors.leftMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width * 0.3
                                elide: Text.ElideRight
                                font.family: Theme.font_ui
                                font.pixelSize: 12
                                color: Theme.subtext0
                                text: root.capitalized(dayRow.modelData.description ?? "")
                            }

                            Text {
                                id: dayMin
                                anchors.left: dayDescription.right
                                anchors.leftMargin: 6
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

    // Coluna de cartões.
    Column {
        id: sidePane
        visible: Weather.configured
        x: mainPane.width + root.gap
        width: root.width - x
        height: root.height
        spacing: root.cardGap

        // Sol: o arco do dia, com o sol na posição de agora.
        Rectangle {
            radius: Theme.radius_m
            color: Theme.base
            id: sunCard
            width: parent.width
            height: 172

            readonly property int rise: root.minutesOf(Weather.sunrise)
            readonly property int set: root.minutesOf(Weather.sunset)
            readonly property bool known: rise >= 0 && set > rise
            readonly property int nowMinutes: {
                const date = new Date(root.now)
                return date.getHours() * 60 + date.getMinutes()
            }
            readonly property bool daytime: known && nowMinutes >= rise && nowMinutes <= set
            // 0 no nascer, 1 no pôr.
            readonly property real progress: !known ? 0
                : Math.max(0, Math.min(1, (nowMinutes - rise) / (set - rise)))

            Text {
                font.family: Theme.font_ui
                font.pixelSize: 12
                color: Theme.subtext0
                x: 14
                y: 12
                text: "Sol"
            }

            Text {
                anchors.right: parent.right
                anchors.rightMargin: 14
                y: 12
                font.family: Theme.font_ui
                font.pixelSize: 11
                color: Theme.overlay1
                visible: sunCard.known
                text: sunCard.daytime ? `Pôr em ${root.duration(sunCard.set - sunCard.nowMinutes)}`
                    : `Nasce em ${root.duration(((sunCard.rise - sunCard.nowMinutes) + 1440) % 1440)}`
            }

            Item {
                id: arc
                anchors.horizontalCenter: parent.horizontalCenter
                y: 40
                width: parent.width - 44
                height: 76

                readonly property real radiusX: width / 2
                readonly property real radiusY: height - 8
                readonly property real centerY: height
                readonly property real angle: Math.PI * (1 - sunCard.progress)

                // Horizonte.
                Rectangle {
                    x: -8
                    y: arc.centerY - 0.5
                    width: arc.width + 16
                    height: 1
                    color: Theme.surface1
                }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer

                    // Caminho inteiro, tracejado.
                    ShapePath {
                        strokeColor: Theme.surface2
                        strokeWidth: 1.5
                        strokeStyle: ShapePath.DashLine
                        dashPattern: [3, 4]
                        fillColor: "transparent"
                        startX: 0
                        startY: arc.centerY
                        PathArc {
                            x: arc.width
                            y: arc.centerY
                            radiusX: arc.radiusX
                            radiusY: arc.radiusY
                        }
                    }

                    // Trecho já percorrido hoje.
                    ShapePath {
                        strokeColor: Theme.yellow
                        strokeWidth: 2
                        capStyle: ShapePath.RoundCap
                        fillColor: "transparent"
                        startX: 0
                        startY: arc.centerY
                        PathArc {
                            x: arc.radiusX + arc.radiusX * Math.cos(arc.angle)
                            y: arc.centerY - arc.radiusY * Math.sin(arc.angle)
                            radiusX: arc.radiusX
                            radiusY: arc.radiusY
                        }
                    }
                }

                // O sol (ou, à noite, apagado no horizonte).
                Rectangle {
                    readonly property real size: sunCard.daytime ? 16 : 12
                    width: size
                    height: size
                    radius: size / 2
                    x: arc.radiusX + arc.radiusX * Math.cos(arc.angle) - size / 2
                    y: arc.centerY - arc.radiusY * Math.sin(arc.angle) - size / 2
                    color: sunCard.daytime ? Theme.yellow : Theme.overlay0
                    border.width: 3
                    border.color: Theme.alpha(sunCard.daytime ? Theme.yellow : Theme.overlay0, 0.35)
                    visible: sunCard.known
                }
            }

            Row {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 12

                Column {
                    width: parent.width / 2
                    spacing: 1

                    Text {
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                        color: Theme.overlay1
                        text: "Nascer"
                    }

                    Text {
                        font.family: Theme.font_display
                        font.pixelSize: 13
                        color: Theme.text
                        text: Weather.sunrise || "--"
                    }
                }

                Column {
                    width: parent.width / 2
                    spacing: 1

                    Text {
                        anchors.right: parent.right
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                        color: Theme.overlay1
                        text: "Pôr do sol"
                    }

                    Text {
                        anchors.right: parent.right
                        font.family: Theme.font_display
                        font.pixelSize: 13
                        color: Theme.text
                        text: Weather.sunset || "--"
                    }
                }
            }
        }

        // Vento: rosa dos ventos com a seta de onde ele vem.
        Rectangle {
            radius: Theme.radius_m
            color: Theme.base
            id: windCard
            width: parent.width
            height: 104

            Text {
                font.family: Theme.font_ui
                font.pixelSize: 12
                color: Theme.subtext0
                x: 14
                y: 12
                text: "Vento"
            }

            Column {
                anchors.left: parent.left
                anchors.leftMargin: 14
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14
                spacing: 0

                Row {
                    spacing: 4

                    Text {
                        font.family: Theme.font_display
                        font.pixelSize: 26
                        color: Theme.textStrong
                        text: Weather.hasData ? Weather.windSpeed : "--"
                    }

                    Text {
                        anchors.baseline: parent.children[0].baseline
                        font.family: Theme.font_ui
                        font.pixelSize: 12
                        color: Theme.subtext0
                        text: "km/h"
                    }
                }

                Text {
                    font.family: Theme.font_ui
                    font.pixelSize: 11
                    color: Theme.overlay1
                    text: Weather.windDirection ? `Vindo de ${Weather.windDirection}` : "Direção desconhecida"
                }
            }

            Item {
                id: compass
                anchors.right: parent.right
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                width: 72
                height: 72

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: "transparent"
                    border.width: 1.5
                    border.color: Theme.surface1
                }

                Repeater {
                    model: [{ label: "N", angle: 0 }, { label: "L", angle: 90 },
                            { label: "S", angle: 180 }, { label: "O", angle: 270 }]

                    delegate: Text {
                        required property var modelData
                        readonly property real radians: modelData.angle * Math.PI / 180
                        x: compass.width / 2 + Math.sin(radians) * (compass.width / 2 - 9) - width / 2
                        y: compass.height / 2 - Math.cos(radians) * (compass.height / 2 - 9) - height / 2
                        font.family: Theme.font_ui
                        font.pixelSize: 9
                        color: modelData.label === "N" ? Theme.text : Theme.overlay1
                        text: modelData.label
                    }
                }

                // Seta apontando para onde o vento vai (o grau informado é de
                // onde ele vem).
                Text {
                    anchors.centerIn: parent
                    visible: Weather.windDeg >= 0
                    rotation: Weather.windDeg + 180
                    font.family: Theme.font_awesome
                    font.weight: Font.Black
                    font.pixelSize: 18
                    color: Theme.sapphire
                    text: ""

                    Behavior on rotation {
                        RotationAnimation { duration: Config.ms(600); direction: RotationAnimation.Shortest; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }
                }
            }
        }

        // Detalhes da leitura, dois a dois.
        Grid {
            id: details
            width: parent.width
            height: parent.height - sunCard.height - windCard.height - root.cardGap * 2
            columns: 2
            spacing: 8

            readonly property real tileWidth: (width - spacing) / 2
            readonly property real tileHeight: (height - spacing) / 2

            Repeater {
                model: [
                    { glyph: "", label: "Umidade", value: `${Weather.humidity}%`, meter: Weather.humidity / 100 },
                    { glyph: "", label: "Nuvens", value: `${Weather.cloudiness}%`, meter: Weather.cloudiness / 100 },
                    { glyph: "", label: "Pressão", value: `${Weather.pressure}`, unit: "hPa", meter: -1 },
                    { glyph: "", label: "Visibilidade", value: `${Weather.visibility}`, unit: "km",
                      meter: Math.min(1, Weather.visibility / 10) }
                ]

                delegate: Rectangle {
                    radius: Theme.radius_m
                    color: Theme.base
                    id: tile
                    required property var modelData

                    width: details.tileWidth
                    height: details.tileHeight

                    Row {
                        x: 12
                        y: 12
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            font.family: Theme.font_nerd
                            font.pixelSize: 14
                            color: Theme.sapphire
                            text: tile.modelData.glyph
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                            color: Theme.subtext0
                            text: tile.modelData.label
                        }
                    }

                    Row {
                        x: 12
                        anchors.bottom: tile.modelData.meter >= 0 ? meter.top : parent.bottom
                        anchors.bottomMargin: tile.modelData.meter >= 0 ? 8 : 12
                        spacing: 3

                        Text {
                            id: tileValue
                            font.family: Theme.font_display
                            font.pixelSize: 20
                            color: Theme.text
                            text: Weather.hasData ? tile.modelData.value : "--"
                        }

                        Text {
                            anchors.baseline: tileValue.baseline
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                            color: Theme.subtext0
                            visible: !!tile.modelData.unit && Weather.hasData
                            text: tile.modelData.unit ?? ""
                        }
                    }

                    // Medidor da porcentagem (umidade, nuvens, visibilidade).
                    Rectangle {
                        id: meter
                        visible: tile.modelData.meter >= 0
                        x: 12
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 12
                        width: parent.width - 24
                        height: 4
                        radius: 2
                        color: Theme.surface1

                        Rectangle {
                            width: Weather.hasData ? parent.width * Math.max(0, Math.min(1, tile.modelData.meter)) : 0
                            height: parent.height
                            radius: parent.radius
                            color: Theme.sapphire

                            Behavior on width {
                                NumberAnimation { duration: Config.ms(500); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                            }
                        }
                    }
                }
            }
        }
    }
}
