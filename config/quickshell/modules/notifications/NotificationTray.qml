pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.components.common as Common
import Quickshell
import QtQuick
import QtQuick.Controls

// Painel que desce da barra, com duas páginas lado a lado no mesmo tamanho:
// clima à esquerda e o histórico de notificações com calendário, clima e mídia
// à direita. Na troca, o conteúdo desliza horizontalmente para a página nova.
Item {
    id: root

    // Barra da qual o painel brota e monitor onde ele está montado.
    required property Item attachedBar
    required property ShellScreen targetScreen
    // Botão da barra de cada página ({ weather: item, notifications: item }).
    // Com o painel aberto, um clique neles troca de página em vez de fechar.
    property var pageButtons: ({})

    readonly property bool isActiveOnScreen: Notifications.trayOpen
        && Notifications.trayScreen === root.targetScreen
    property bool mounted: false

    // Emitido quando a animação de fechamento termina, permitindo que o
    // Loader destrua a instância ociosa fora da tela.
    signal closed()

    // 0 = clima (esquerda), 1 = notificações (direita). Sem binding direto com
    // Notifications.trayPage para que a troca só ocorra no monitor ativo.
    property real pageIndex: 1
    readonly property bool sliding: pageIndex > 0 && pageIndex < 1
    // Pré-carrega a página inativa de forma assíncrona após abrir a gaveta:
    // evita instanciar QML no primeiro quadro do deslize horizontal.
    property bool preloadInactive: false
    // Transição horizontal entre as páginas (curva "emphasized decelerate").
    readonly property int slideMs: 420
    readonly property var slideCurve: [0.05, 0.7, 0.1, 1, 1, 1]

    readonly property real maxWidth: root.width - 24
    readonly property real barBottom: root.attachedBar ? root.attachedBar.barBottom : Config.bar_bottom
    readonly property real maxHeight: root.height - root.barBottom - 24
    readonly property real panelWidth: Math.min(Config.notification_panel_max_width, maxWidth)
    readonly property real panelHeight: Math.min(Config.notification_panel_height, maxHeight)
    readonly property real pageInnerWidth: Math.max(0, panelWidth - Config.notification_panel_inset * 2)
    readonly property real pageInnerHeight: Math.max(0, panelHeight - Config.notification_panel_inset * 2)

    function indexForPage(page: string): real {
        return page === "weather" ? 0 : 1
    }

    Behavior on pageIndex {
        enabled: root.mounted
        NumberAnimation {
            duration: root.slideMs
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.slideCurve
        }
    }

    property real expansionProgress: mounted && isActiveOnScreen ? 1 : 0

    anchors.fill: parent
    visible: isActiveOnScreen || expansionProgress > 0

    Behavior on expansionProgress {
        NumberAnimation {
            duration: Config.notification_panel_ms
            easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
        }
    }

    onExpansionProgressChanged: {
        if (mounted && !isActiveOnScreen && expansionProgress <= 0)
            closed()
    }

    onIsActiveOnScreenChanged: {
        if (isActiveOnScreen) {
            notificationsPageLoader.item?.resetCalendar()
            pageIndex = indexForPage(Notifications.trayPage)
        }
    }

    Connections {
        target: Notifications
        function onTrayPageChanged(): void {
            if (root.isActiveOnScreen)
                root.pageIndex = root.indexForPage(Notifications.trayPage)
        }
    }

    Timer {
        id: preloadTimer
        interval: 120
        onTriggered: {
            if (root.isActiveOnScreen)
                root.preloadInactive = true
        }
    }

    Component.onCompleted: {
        pageIndex = indexForPage(Notifications.trayPage)
        notificationsPageLoader.item?.resetCalendar()
        Qt.callLater(() => {
            if (!root.isActiveOnScreen) {
                root.closed()
                return
            }
            root.mounted = true
            preloadTimer.restart()
        })
    }

    // Qualquer clique fora do painel (inclusive na barra) o fecha, exceto nos
    // botões das páginas, que trocam de página. Fica abaixo da superfície do
    // painel, cujos controles continuam clicáveis.
    MouseArea {
        id: outside
        anchors.fill: parent
        visible: root.isActiveOnScreen
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton) {
                for (const page in root.pageButtons) {
                    const button = root.pageButtons[page]
                    if (button && button.visible
                            && button.contains(button.mapFromItem(outside, mouse.x, mouse.y))) {
                        Notifications.toggleTray(page, root.targetScreen)
                        return
                    }
                }
            }
            if (root.isActiveOnScreen)
                Notifications.trayOpen = false
        }
    }

    // Retângulo dos botões das páginas, nas coordenadas da bandeja. Lê as
    // geometrias de que depende para recalcular quando o texto deles muda.
    readonly property rect pageButtonsRect: {
        if (!visible)
            return Qt.rect(0, 0, 0, 0)
        let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity
        for (const page in pageButtons) {
            const button = pageButtons[page]
            if (!button || !button.visible)
                continue
            void [button.x, button.width, button.height, button.parent?.x, button.parent?.width, root.width]
            const topLeft = button.mapToItem(root, 0, 0)
            left = Math.min(left, topLeft.x)
            top = Math.min(top, topLeft.y)
            right = Math.max(right, topLeft.x + button.width)
            bottom = Math.max(bottom, topLeft.y + button.height)
        }
        return left === Infinity ? Qt.rect(0, 0, 0, 0) : Qt.rect(left, top, right - left, bottom - top)
    }

    // Seguram o hover em volta dos botões das páginas: o resto da barra não
    // reage por baixo da bandeja, mas clima e relógio continuam respondendo
    // ao mouse. Não aceitam clique, que segue para a área de fora.
    Item {
        anchors.fill: parent
        visible: root.isActiveOnScreen

        Repeater {
            model: {
                const hole = root.pageButtonsRect
                return [
                    Qt.rect(0, 0, hole.x, root.height),
                    Qt.rect(hole.x + hole.width, 0, root.width - hole.x - hole.width, root.height),
                    Qt.rect(hole.x, 0, hole.width, hole.y),
                    Qt.rect(hole.x, hole.y + hole.height, hole.width, root.height - hole.y - hole.height)
                ]
            }

            delegate: MouseArea {
                required property rect modelData
                x: modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
            }
        }
    }

    Common.DockSilhouette {
        x: background.x
        y: background.y
        width: background.width
        height: background.height
    }

    Rectangle {
        id: background

        x: Math.round((root.width - width) / 2)
        y: root.barBottom
        width: root.panelWidth
        height: root.panelHeight * Math.max(0, root.expansionProgress)
        // Só recorta o conteúdo; o fundo é a silhueta desenhada atrás.
        color: "transparent"
        clip: true
        z: 1

        // Consome cliques em áreas vazias do painel para que não cheguem ao
        // fechamento por clique externo. Os controles ficam acima dele.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
        }

        // Trilho horizontal com as duas páginas lado a lado (clima à esquerda,
        // notificações à direita). Cada página mantém o tamanho final enquanto
        // o painel expande/recolhe ou desliza para os lados; durante o deslize,
        // cada página é cacheada em textura (layer) para rodar liso sem
        // redesenhar dezenas de controles por quadro.
        Item {
            id: pageTrack
            x: -root.pageIndex * root.panelWidth
            y: 0
            width: root.panelWidth * 2
            height: root.panelHeight
            opacity: root.expansionProgress

            // Página 0: Clima (carregada na abertura se ativa, ou pré-carregada
            // de forma assíncrona enquanto a gaveta está aberta).
            Loader {
                id: weatherPageLoader
                active: root.pageIndex < 1 || root.preloadInactive
                asynchronous: root.pageIndex >= 1
                x: Config.notification_panel_inset
                y: Config.notification_panel_inset
                width: root.pageInnerWidth
                height: root.pageInnerHeight
                opacity: 1 - root.pageIndex
                visible: opacity > 0
                layer.enabled: root.sliding
                layer.smooth: true

                sourceComponent: WeatherPage {
                    width: weatherPageLoader.width
                    height: weatherPageLoader.height
                }
            }

            // Página 1: Notificações + widgets (carregada na abertura se ativa,
            // ou pré-carregada de forma assíncrona enquanto a gaveta está aberta).
            Loader {
                id: notificationsPageLoader
                active: root.pageIndex > 0 || root.preloadInactive
                asynchronous: root.pageIndex <= 0
                x: root.panelWidth + Config.notification_panel_inset
                y: Config.notification_panel_inset
                width: root.pageInnerWidth
                height: root.pageInnerHeight
                opacity: root.pageIndex
                visible: opacity > 0
                layer.enabled: root.sliding
                layer.smooth: true

                sourceComponent: Item {
                    id: panelContent
                    readonly property real gap: 15
                    readonly property real weightSum: Config.notification_panel_left_weight
                        + Config.notification_panel_right_weight
                    readonly property bool historyEmptyOrLeaving: {
                        for (let i = 0; i < Notifications.tray.count; ++i) {
                            if (!Notifications.tray.get(i).group.dismissPending)
                                return false
                        }
                        return true
                    }

                    function resetCalendar(): void {
                        calendarCard.resetToToday()
                    }

                    Component.onCompleted: resetCalendar()

                    Item {
                        id: notificationsPane
                        width: (panelContent.width - panelContent.gap)
                            * Config.notification_panel_left_weight / panelContent.weightSum
                        height: panelContent.height

                        Column {
                            anchors.fill: parent
                            spacing: 12

                            Text {
                                id: notificationsTitle
                                text: "Notificações"
                                font.family: Theme.font_display
                                font.pixelSize: 18
                                color: Theme.text
                            }

                            ListView {
                                id: notificationList
                                width: parent.width
                                height: Math.max(0, parent.height - notificationsTitle.implicitHeight
                                    - notificationActions.height - parent.spacing * 2)
                                model: Notifications.tray
                                clip: true
                                spacing: 0

                                delegate: Item {
                                    id: notificationRow
                                    required property var group
                                    readonly property real rowGap: 6
                                    width: notificationList.width
                                    implicitHeight: notification.implicitHeight + rowGap
                                    // O espaço entre cartões encolhe junto com a
                                    // linha, para a remoção não terminar em um salto.
                                    height: notification.height
                                        + rowGap * Math.max(0, 1 - notification.exitProgress)
                                    clip: true

                                    NotificationItem {
                                        id: notification
                                        scene: "tray"
                                        group: notificationRow.group
                                        modelData: notificationRow.group.head
                                        width: notificationRow.width
                                    }
                                }

                                Column {
                                    anchors.centerIn: parent
                                    visible: panelContent.historyEmptyOrLeaving
                                    opacity: visible ? 1 : 0

                                    Text {
                                        height: 55
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        font.family: Theme.font_nerd
                                        font.pixelSize: 48
                                        color: Theme.subtext0
                                        text: "\udb84\udde5"
                                    }

                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        font.family: Theme.font_display
                                        font.pixelSize: 14
                                        color: Theme.subtext0
                                        text: "Sem notificações"
                                    }

                                    Behavior on opacity {
                                        NumberAnimation{ duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve}
                                    }
                                }
                            }

                            Row {
                                id: notificationActions
                                width: parent.width
                                height: 34
                                spacing: 8

                                Row {
                                    id: doNotDisturbControl
                                    width: parent.width - clearButton.width - parent.spacing
                                    height: parent.height
                                    spacing: 8

                                    Text {
                                        id: doNotDisturbLabel
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Não perturbe"
                                        font.family: Theme.font_display
                                        font.pixelSize: 11
                                        color: Theme.text
                                    }

                                    Switch {
                                        id: doNotDisturbSwitch
                                        width: 40
                                        height: parent.height
                                        checked: Notifications.doNotDisturb
                                        onToggled: Preferences.notifications.doNotDisturb = checked
                                        leftPadding: 0
                                        rightPadding: 0
                                        text: ""
                                        contentItem: Item {}

                                        indicator: Rectangle {
                                            width: 38
                                            height: 22
                                            x: doNotDisturbSwitch.leftPadding
                                            y: (doNotDisturbSwitch.height - height) / 2
                                            radius: height / 2
                                            color: doNotDisturbSwitch.checked ? Theme.blue : Theme.surface1
                                            border.width: doNotDisturbSwitch.checked ? 0 : 1
                                            border.color: Theme.surface2

                                            Behavior on color {
                                                ColorAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                                            }

                                            Rectangle {
                                                width: 16
                                                height: 16
                                                y: 3
                                                x: doNotDisturbSwitch.checked ? parent.width - width - 3 : 3
                                                radius: width / 2
                                                color: doNotDisturbSwitch.checked ? Theme.crust : Theme.text

                                                Behavior on x {
                                                    NumberAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                                                }
                                            }
                                        }
                                    }
                                }

                                Button {
                                    id: clearButton
                                    width: 76
                                    height: parent.height
                                    text: "Limpar"
                                    enabled: Notifications.all.count > 0
                                    onClicked: Notifications.clearAll()

                                    contentItem: Text {
                                        text: clearButton.text
                                        font.family: Theme.font_display
                                        font.pixelSize: 11
                                        color: clearButton.enabled
                                            ? (clearButton.hovered ? Theme.red : Theme.text)
                                            : Theme.surface2
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }

                                    background: Rectangle {
                                        radius: Theme.radius_s
                                        color: clearButton.hovered && clearButton.enabled ? Qt.tint(Theme.base, Theme.alpha(Theme.red, 0.12)) : Theme.base

                                        Behavior on color {
                                            ColorAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Column {
                        id: widgetsPane
                        anchors.right: parent.right
                        width: (panelContent.width - panelContent.gap)
                            * Config.notification_panel_right_weight / panelContent.weightSum
                        height: panelContent.height
                        spacing: 12

                        CalendarCard {
                            id: calendarCard
                            width: parent.width
                        }

                        WeatherCard {
                            width: parent.width
                        }

                        MediaCard {
                            width: parent.width
                        }
                    }
                }
            }
        }
    }


}
