pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import Quickshell
import QtQuick

// Página "Rede" do menu do sistema: conexão ativa e gerenciamento de Wi-Fi.
Column {
    id: page

    // Um campo de texto do painel recebeu foco (ex.: senha do Wi-Fi).
    signal inputFocused()

    spacing: 11

    Text {
        text: "Rede"
        color: Theme.text
        font.family: Theme.font_ui
        font.pixelSize: 17
        font.weight: Font.DemiBold
    }

    // Conexão atual e acesso à internet.
    Rectangle {
        id: statusCard

        readonly property color stateColor: !Network.online ? Theme.overlay1
            : Network.internet ? Theme.green
            : Network.connectivity === "unknown" ? Theme.overlay1
            : Network.connectivity === "portal" ? Theme.yellow : Theme.red

        width: parent.width
        height: Network.online ? 92 : 60
        radius: Theme.radius_m
        color: Theme.base

        Behavior on height {
            NumberAnimation { duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
        }

        Text {
            id: statusGlyph
            x: 12
            y: 12
            width: 30
            height: 36
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: Network.connectionKind === "Ethernet" ? "󰈀"
                : Network.connectionKind === "Wi-Fi" ? "" : "󰈂"
            color: Network.online ? Theme.blue : Theme.overlay0
            font.family: Theme.font_nerd
            font.pixelSize: 26
        }

        Column {
            anchors.left: statusGlyph.right
            anchors.leftMargin: 10
            anchors.right: statusPill.left
            anchors.rightMargin: 8
            anchors.verticalCenter: statusGlyph.verticalCenter
            spacing: 2

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: Network.connectionKind || "Desconectado"
                color: Theme.text
                font.family: Theme.font_ui
                font.pixelSize: 14
            }

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: Network.connectionKind === "Wi-Fi" && Network.activeWifiSsid
                    ? Network.activeWifiSsid : Network.activeConnection
                color: Theme.subtext0
                font.family: Theme.font_ui
                font.pixelSize: 11
            }
        }

        // Selo do acesso à internet; um clique verifica de novo.
        Rectangle {
            id: statusPill
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: statusGlyph.verticalCenter
            width: pillRow.implicitWidth + 18
            height: 24
            radius: 12
            color: Theme.alpha(statusCard.stateColor, pillMouse.containsMouse ? 0.24 : 0.15)

            Behavior on color {
                ColorAnimation { duration: Config.ms(140) }
            }

            Row {
                id: pillRow
                anchors.centerIn: parent
                spacing: 6

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 7
                    height: 7
                    radius: 3.5
                    color: statusCard.stateColor

                    // Pisca enquanto verifica.
                    SequentialAnimation on opacity {
                        running: Network.checkingConnectivity
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) parent.opacity = 1
                        NumberAnimation { to: 0.25; duration: 400 }
                        NumberAnimation { to: 1; duration: 400 }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Network.connectivityLabel
                    color: statusCard.stateColor
                    font.family: Theme.font_ui
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }

            MouseArea {
                id: pillMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Network.online ? Qt.PointingHandCursor : Qt.ArrowCursor
                enabled: Network.online
                onClicked: Network.checkConnectivity()
            }
        }

        // Tráfego e latência da conexão.
        Row {
            visible: Network.online
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 10
            spacing: 0

            Repeater {
                model: [
                    { glyph: "\udb80\udc45", label: "Download", value: Network.formatRate(Network.rxRate), color: Theme.sky },
                    { glyph: "\udb80\udc5d", label: "Upload", value: Network.formatRate(Network.txRate), color: Theme.mauve },
                    { glyph: "\udb81\udd1b", label: "Latência",
                      value: Network.latencyMs >= 0 ? `${Network.latencyMs} ms` : "--", color: Theme.yellow }
                ]

                delegate: Row {
                    id: stat
                    required property var modelData
                    width: parent.width / 3
                    spacing: 7

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        height: 22
                        radius: 11
                        color: Theme.alpha(stat.modelData.color, 0.14)

                        Text {
                            anchors.centerIn: parent
                            text: stat.modelData.glyph
                            color: stat.modelData.color
                            font.family: Theme.font_nerd
                            font.pixelSize: 14
                        }
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 0

                        Text {
                            text: stat.modelData.label
                            color: Theme.overlay1
                            font.family: Theme.font_ui
                            font.pixelSize: 9
                        }

                        Text {
                            text: stat.modelData.value
                            color: Theme.text
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                        }
                    }
                }
            }
        }
    }

    // Detalhes da conexão; um clique numa linha copia o valor.
    Rectangle {
        id: detailsCard

        property string copiedKey: ""

        readonly property var rows: {
            const rows = []
            const device = [Network.activeDevice]
            if (Network.connectionKind === "Ethernet" && Network.linkSpeed > 0)
                device.push(Network.linkSpeed >= 1000
                    ? `${(Network.linkSpeed / 1000).toString().replace(".", ",")} Gb/s`
                    : `${Network.linkSpeed} Mb/s`)
            if (Network.connectionKind === "Wi-Fi") {
                if (Network.wifiBand) device.push(Network.wifiBand)
                if (Network.wifiSignal >= 0) device.push(`sinal ${Network.wifiSignal}%`)
            }
            rows.push({ key: "device", label: "Interface", value: device.filter(Boolean).join(" · "), copy: Network.activeDevice })
            if (Network.ipv4) rows.push({ key: "ipv4", label: "IPv4", value: Network.ipv4, copy: Network.ipv4.split("/")[0] })
            if (Network.gateway) rows.push({ key: "gateway", label: "Gateway", value: Network.gateway, copy: Network.gateway })
            if (Network.dnsServers.length)
                rows.push({ key: "dns", label: "DNS", value: Network.dnsServers.join(", "), copy: Network.dnsServers.join(" ") })
            if (Network.ipv6) rows.push({ key: "ipv6", label: "IPv6", value: Network.ipv6, copy: Network.ipv6.split("/")[0] })
            if (Network.macAddress) rows.push({ key: "mac", label: "MAC", value: Network.macAddress, copy: Network.macAddress })
            return rows
        }

        visible: Network.online && Network.activeDevice !== ""
        width: parent.width
        height: detailsColumn.implicitHeight + 12
        radius: Theme.radius_m
        color: Theme.base

        Timer {
            id: copiedTimer
            interval: 1200
            onTriggered: detailsCard.copiedKey = ""
        }

        Column {
            id: detailsColumn
            x: 6
            y: 6
            width: parent.width - 12

            Repeater {
                model: detailsCard.rows

                delegate: Rectangle {
                    id: detailRow
                    required property var modelData
                    readonly property bool copied: detailsCard.copiedKey === modelData.key

                    width: detailsColumn.width
                    height: 26
                    radius: Theme.radius_s
                    color: rowMouse.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)

                    Behavior on color {
                        ColorAnimation { duration: Config.ms(120) }
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: detailRow.modelData.label
                        color: Theme.overlay1
                        font.family: Theme.font_ui
                        font.pixelSize: 11
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 90
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideMiddle
                        text: detailRow.copied ? "Copiado" : detailRow.modelData.value
                        color: detailRow.copied ? Theme.green : Theme.text
                        font.family: Theme.font_ui
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Quickshell.clipboardText = detailRow.modelData.copy
                            detailsCard.copiedKey = detailRow.modelData.key
                            copiedTimer.restart()
                        }
                    }
                }
            }
        }
    }

    // VPNs ativas.
    Rectangle {
        visible: Network.vpnConnections.length > 0
        width: parent.width
        height: 46
        radius: Theme.radius_m
        color: Theme.base

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                horizontalAlignment: Text.AlignHCenter
                text: "\udb81\udd65"
                color: Theme.green
                font.family: Theme.font_nerd
                font.pixelSize: 24
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 40
                spacing: 1

                Text {
                    text: Network.vpnConnections.length > 1 ? "VPNs ativas" : "VPN ativa"
                    color: Theme.text
                    font.family: Theme.font_ui
                    font.pixelSize: 12
                }

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: Network.vpnConnections.map(vpn => vpn.type === "wireguard"
                        ? `${vpn.name} (WireGuard)` : vpn.name).join(" · ")
                    color: Theme.subtext0
                    font.family: Theme.font_ui
                    font.pixelSize: 10
                }
            }
        }
    }

    Rectangle {
        width: parent.width
        height: 58
        radius: Theme.radius_s
        color: Theme.base
        Row {
            id: wifiHeaderContent
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.right: wifiToggle.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10
            Text {
                text: "\uf1eb"
                color: Theme.blue
                font.family: Theme.font_nerd
                font.pixelSize: 26
                anchors.verticalCenter: parent.verticalCenter
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 36
                spacing: 1
                Text {
                    text: "Wi-Fi"
                    color: Theme.text
                    font.family: Theme.font_ui
                    font.pixelSize: 13
                }
                Text {
                    width: parent.width
                    visible: text !== ""
                    text: !Network.wifiDeviceAvailable ? "Nenhum adaptador Wi-Fi"
                        : !Network.wifiEnabled ? "Desligado" : Network.activeWifiSsid
                    color: Theme.subtext0
                    font.family: Theme.font_ui
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }
            }
        }
        Rectangle {
            id: wifiToggle
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 44
            height: 24
            radius: 12
            opacity: Network.wifiDeviceAvailable ? 1.0 : 0.4

            color: Network.wifiDeviceAvailable
                ? (Network.wifiEnabled ? Theme.blue : Theme.surface1)
                : Theme.surface1
            Rectangle {
                x: Network.wifiDeviceAvailable && Network.wifiEnabled ? parent.width - width - 3 : 3
                anchors.verticalCenter: parent.verticalCenter
                width: 18
                height: 18
                radius: 9
                color: Theme.text

                Behavior on x {
                    NumberAnimation { duration: Config.ms(360); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                }
            }
            Behavior on color {
                ColorAnimation { duration: Config.ms(120) }
            }
            MouseArea {
                anchors.fill: parent
                enabled: Network.wifiDeviceAvailable && !Network.connectingWifiSsid

                onClicked: Network.setWifiEnabled(!Network.wifiEnabled)
            }
        }
    }

    Text {
        text: "Redes disponíveis"
        color: Theme.subtext0
        font.family: Theme.font_ui
        font.pixelSize: 12
        visible: Network.wifiDeviceAvailable && Network.wifiEnabled
    }

    ListView {
        id: availableWifiList

        width: parent.width
        height: 210
        clip: true
        spacing: 4
        visible: Network.wifiDeviceAvailable && Network.wifiEnabled

        model: Network.availableWifi

        add: Transition {
            ParallelAnimation {
                NumberAnimation {
                    properties: "scale"
                    from: 0
                    to: 1
                    duration: Config.ms(220)
                    easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
                }
                NumberAnimation {
                    properties: "opacity"
                    from: 0
                    to: 1
                    duration: Config.ms(220)
                    easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
                }
            }
        }

        remove: Transition {
            ParallelAnimation {
                NumberAnimation {
                    properties: "scale"
                    to: 0
                    duration: Config.ms(180)
                    easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_exit_curve
                }
                NumberAnimation {
                    properties: "opacity"
                    to: 0
                    duration: Config.ms(180)
                    easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_exit_curve
                }
            }
        }

        delegate: Rectangle {
            id: wifiNetworkDelegate

            required property string ssid
            required property int signal
            required property string security
            required property bool inUse

            readonly property bool expanded:
                Network.expandedWifiSsid === ssid

            readonly property var savedConnection:
                Network.savedWifiConnections.find(
                    connection => connection.ssid === ssid
                ) ?? null
            readonly property bool connectionStatusVisible:
                Network.wifiStatusSsid === ssid && Network.wifiStatusMessage !== ""
            readonly property bool connecting:
                Network.connectingWifiSsid !== ""
            readonly property string connectionActionLabel:
                Network.connectingWifiSsid === ssid
                    ? (Network.pendingWifiForget ? "Esquecendo"
                        : Network.pendingWifiDisconnect ? "Desconectando" : "Conectando")
                    : (inUse ? "Desconectar" : "Conectar")

            width: availableWifiList.width
            height: expanded ? (connectionStatusVisible ? 101 : 82) : 38
            scale: 1
            opacity: 1
            transformOrigin: Item.Center
            radius: Theme.radius_s
            color: networkHeaderMouse.pressed ? Theme.basePressed
                : networkHeaderMouse.containsMouse ? Theme.baseHover : Theme.base
            clip: true

            Behavior on color {
                ColorAnimation { duration: Config.ms(140); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
            }

            function connectWifi() {
                if (Network.connectingWifiSsid)
                    return

                const saved = wifiNetworkDelegate.savedConnection
                const password = saved === null ? wifiPasswordInput.text : ""
                if (saved === null && wifiNetworkDelegate.security !== "" && !password)
                    return

                Network.startWifiConnection(
                    wifiNetworkDelegate.ssid,
                    password,
                    saved?.uuid ?? ""
                )
            }

            function forgetWifi() {
                if (savedConnection === null)
                    return
                const active = wifiNetworkDelegate.inUse
                    || Network.activeWifiConnectionUuid === savedConnection.uuid
                    || Network.activeWifiSsid === wifiNetworkDelegate.ssid
                Network.startWifiForget(
                    wifiNetworkDelegate.ssid,
                    savedConnection.uuid,
                    active
                )
            }

            function toggleSavedWifi() {
                if (savedConnection === null)
                    return

                if (inUse) {
                    Network.startWifiDisconnection(
                        wifiNetworkDelegate.ssid,
                        savedConnection.uuid
                    )
                } else {
                    Network.startWifiConnection(
                        wifiNetworkDelegate.ssid,
                        "",
                        savedConnection.uuid
                    )
                }
            }

            Behavior on height {
                NumberAnimation {
                    duration: Config.ms(180)
                    easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
                }
            }

            // Cabeçalho da rede
            Row {
                id: networkHeader

                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 11
                anchors.rightMargin: 11

                height: 38
                spacing: 9

                Item {
                    width: 26
                    height: parent.height

                    Text {
                        anchors.centerIn: parent
                        text: Network.wifiSignalGlyph(
                            wifiNetworkDelegate.security,
                            wifiNetworkDelegate.signal
                        )
                        color: wifiNetworkDelegate.inUse ? Theme.green : Theme.blue
                        font.family: Theme.font_nerd
                        font.pixelSize: 24
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 26 - 24 - 18
                    spacing: 1

                    Text {
                        width: parent.width
                        text: wifiNetworkDelegate.ssid
                        color: Theme.text
                        font.family: Theme.font_ui
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: wifiNetworkDelegate.security
                            ? `${wifiNetworkDelegate.security} · ${wifiNetworkDelegate.signal}%`
                            : `Aberta · ${wifiNetworkDelegate.signal}%`
                        color: Theme.overlay0
                        font.family: Theme.font_ui
                        font.pixelSize: 10
                        visible: false
                    }
                }

                Item {
                    width: 24
                    height: parent.height

                    Text {
                        anchors.centerIn: parent
                        text: wifiNetworkDelegate.inUse ? "\uf00c" : wifiNetworkDelegate.expanded ? "\uf107" : "\uf105"
                        color: wifiNetworkDelegate.inUse ? Theme.green : Theme.overlay0
                        font.family: Theme.font_nerd
                        font.pixelSize: 24
                    }
                }
            }

            MouseArea {
                id: networkHeaderMouse
                anchors.fill: networkHeader
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (wifiNetworkDelegate.expanded) {
                        Network.expandedWifiSsid = ""
                        return
                    }

                    Network.expandedWifiSsid = wifiNetworkDelegate.ssid

                    if (
                        wifiNetworkDelegate.savedConnection === null
                        && wifiNetworkDelegate.security !== ""
                    ) {
                        Qt.callLater(() => {
                            wifiPasswordInput.forceActiveFocus(Qt.MouseFocusReason)
                        })
                    }
                }
            }

            // Área expansível
            Row {
                id: wifiActionsRow
                anchors.top: networkHeader.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 11
                anchors.rightMargin: 11
                height: 38
                spacing: 7
                visible: wifiNetworkDelegate.expanded

                // Rede conhecida: esquecer
                Rectangle {
                    visible: wifiNetworkDelegate.savedConnection !== null
                    width: visible ? (parent.width - parent.spacing) / 2 : 0
                    height: 32
                    radius: Theme.radius_s
                    scale: forgetMouse.pressed ? 0.97
                        : forgetMouse.containsMouse ? 1.02 : 1
                    opacity: forgetMouse.enabled ? 1 : 0.45
                    color: forgetMouse.containsMouse ? Theme.surface1 : Theme.surface0

                    Behavior on scale {
                        NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }
                    Behavior on color {
                        ColorAnimation { duration: Config.ms(140); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            text: "\uf1f8"
                            color: Theme.red
                            font.family: Theme.font_nerd
                            font.pixelSize: 17
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Text {
                            text: Network.connectingWifiSsid === wifiNetworkDelegate.ssid
                                && Network.pendingWifiForget ? "Esquecendo" : "Esquecer"
                            color: Theme.red
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    MouseArea {
                        id: forgetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !Network.connectingWifiSsid
                        onClicked: wifiNetworkDelegate.forgetWifi()
                    }
                }

                // Rede conhecida: conectar ou desconectar
                Rectangle {
                    visible: wifiNetworkDelegate.savedConnection !== null
                    width: visible ? (parent.width - parent.spacing) / 2 : 0
                    height: 32
                    radius: Theme.radius_s
                    scale: connectionActionMouse.pressed ? 0.97
                        : connectionActionMouse.containsMouse ? 1.02 : 1
                    opacity: connectionActionMouse.enabled ? 1 : 0.45
                    color: connectionActionMouse.containsMouse ? Theme.surface1 : Theme.surface0

                    Behavior on scale {
                        NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }
                    Behavior on color {
                        ColorAnimation { duration: Config.ms(140); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            text: wifiNetworkDelegate.inUse ? "\udb81\uddaa" : "\uf1eb"
                            color: Theme.green
                            font.family: Theme.font_nerd
                            font.pixelSize: 17
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Text {
                            text: wifiNetworkDelegate.connectionActionLabel
                            color: Theme.green
                            font.family: Theme.font_ui
                            font.pixelSize: 11
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    MouseArea {
                        id: connectionActionMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !Network.connectingWifiSsid
                        onClicked: wifiNetworkDelegate.toggleSavedWifi()
                    }
                }

                // Rede desconhecida: campo de senha
                Rectangle {
                    visible: wifiNetworkDelegate.savedConnection === null
                        && wifiNetworkDelegate.security !== ""

                    width: visible ? parent.width - connectWifiButton.width - parent.spacing : 0
                    height: 32
                    radius: Theme.radius_s
                    color: Theme.surface0

                    TextInput {
                        id: wifiPasswordInput

                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 9

                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        font.family: Theme.font_ui
                        font.pixelSize: 12

                        echoMode: TextInput.Password
                        passwordCharacter: "•"
                        clip: true
                        enabled: !Network.connectingWifiSsid
                        opacity: enabled ? 1 : 0.55
                        property int passwordResetVersion: Network.wifiPasswordResetVersion
                        onPasswordResetVersionChanged: text = ""

                        onActiveFocusChanged: {
                            if (activeFocus)
                                page.inputFocused()
                        }

                        Text {
                            anchors.fill: parent
                            enabled: false
                            verticalAlignment: Text.AlignVCenter
                            visible: !wifiPasswordInput.text
                            text: "Digite a senha..."
                            color: Theme.overlay0
                            font: wifiPasswordInput.font
                        }

                        Keys.onReturnPressed: wifiNetworkDelegate.connectWifi()

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.NoButton
                            cursorShape: Qt.IBeamCursor
                        }
                    }
                }

                // Conectar em rede desconhecida
                Rectangle {
                    id: connectWifiButton

                    visible: wifiNetworkDelegate.savedConnection === null
                    enabled: !Network.connectingWifiSsid
                    opacity: enabled ? 1 : 0.55
                    scale: connectMouse.pressed ? 0.96
                        : connectMouse.containsMouse ? 1.02 : 1
                    width: visible ? 88 : 0
                    height: 32
                    radius: Theme.radius_s
                    color: connectMouse.containsMouse ? Theme.lavender : Theme.blue

                    Behavior on opacity {
                        NumberAnimation { duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }
                    Behavior on scale {
                        NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: wifiNetworkDelegate.connectionActionLabel
                        color: Theme.crust
                        font.family: Theme.font_ui
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        id: connectMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: connectWifiButton.enabled
                        onClicked: wifiNetworkDelegate.connectWifi()
                    }
                }
            }

            Text {
                anchors.top: wifiActionsRow.bottom
                anchors.topMargin: 1
                anchors.left: parent.left
                anchors.leftMargin: 11
                anchors.right: parent.right
                anchors.rightMargin: 11
                height: 16
                visible: wifiNetworkDelegate.expanded
                    && wifiNetworkDelegate.connectionStatusVisible
                text: Network.wifiStatusMessage
                color: Theme.red
                font.family: Theme.font_ui
                font.pixelSize: 10
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
            }
        }

        Text {
            anchors.centerIn: parent
            visible: Network.availableWifi.count === 0
            text: Network.wifiEnabled ? "Atualizando lista de redes disponíveis..." :
                "Wi-Fi desativado"
            color: Theme.overlay0
            font.family: Theme.font_ui
            font.pixelSize: 12
        }
    }

    ActionTile {
        width: parent.width
        height: 38
        glyph: "\uf021"
        label: "Atualizar redes"
        visible: Network.wifiDeviceAvailable && Network.wifiEnabled
        enabled: Network.availableWifi.count > 0
            && !Network.wifiPasswordInputExpanded()
            && !Network.connectingWifiSsid
            && Network.wifiDeviceAvailable
            && Network.wifiEnabled
            && !Network.scanPending
        onClicked: {
            if (Network.wifiPasswordInputExpanded() || Network.connectingWifiSsid
                    || Network.scanPending)
                return
            Network.refresh()
            Network.requestWifiScan()
        }
    }
}
