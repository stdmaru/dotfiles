pragma Singleton

import Quickshell
import Quickshell.Bluetooth
import QtQuick

// Estado do Bluetooth (BlueZ) para a barra e o menu do sistema: o adaptador
// padrão, a lista de dispositivos já ordenada e as ações de cada um.
Singleton {
    id: root

    readonly property BluetoothAdapter adapter: Bluetooth.defaultAdapter
    readonly property bool available: root.adapter !== null
    readonly property bool enabled: root.adapter?.enabled ?? false
    readonly property bool blocked: root.adapter?.state === BluetoothAdapterState.Blocked
    readonly property bool busy: root.adapter?.state === BluetoothAdapterState.Enabling
        || root.adapter?.state === BluetoothAdapterState.Disabling
    readonly property bool discovering: root.adapter?.discovering ?? false

    // A página do menu liga a busca enquanto está na tela.
    property bool scanWanted: false

    readonly property var allDevices: root.adapter ? root.adapter.devices.values : []
    // Conectados primeiro, depois os pareados e por fim os encontrados na
    // busca; aparelhos sem nome (só o endereço) ficam de fora.
    readonly property var devices: root.allDevices
        .filter(device => device.paired || device.connected || root.hasName(device))
        .sort((a, b) => root.rank(a) - root.rank(b)
            || root.nameOf(a).localeCompare(root.nameOf(b)))
    readonly property var connected: root.devices.filter(device => device.connected)
    readonly property var paired: root.devices.filter(device => !device.connected && device.paired)
    readonly property var nearby: root.devices.filter(device => !device.connected && !device.paired)

    onScanWantedChanged: root.updateDiscovery()
    onEnabledChanged: root.updateDiscovery()
    onAdapterChanged: root.updateDiscovery()

    function updateDiscovery(): void {
        if (!root.adapter || !root.enabled)
            return
        if (root.adapter.discovering !== root.scanWanted)
            root.adapter.discovering = root.scanWanted
    }

    function setEnabled(value: bool): void {
        if (root.adapter && !root.blocked)
            root.adapter.enabled = value
    }

    function hasName(device): bool {
        const name = String(device?.name ?? "")
        return name !== "" && name.replace(/[-:]/g, "").toUpperCase()
            !== String(device?.address ?? "").replace(/:/g, "").toUpperCase()
    }

    function nameOf(device): string {
        return String(device?.name || device?.deviceName || device?.address || "Dispositivo")
    }

    function rank(device): int {
        return device.connected ? 0 : device.paired ? 1 : 2
    }

    // Clique numa linha: desconecta, conecta ou pareia (e já conecta).
    function activate(device): void {
        if (!device || root.isBusy(device))
            return
        if (device.connected) {
            device.disconnect()
        } else if (device.paired) {
            device.connect()
        } else {
            device.trusted = true
            device.pair()
        }
    }

    function forget(device): void {
        device?.forget()
    }

    function isBusy(device): bool {
        return device?.pairing
            || device?.state === BluetoothDeviceState.Connecting
            || device?.state === BluetoothDeviceState.Disconnecting
    }

    // Ícone (Nerd Font) pelo tipo que o BlueZ informa.
    function glyphFor(device): string {
        const icon = String(device?.icon ?? "")
        if (/headset|headphone/.test(icon)) return "󰋋"
        if (/audio|speaker/.test(icon)) return "󰓃"
        if (/keyboard/.test(icon)) return "󰌌"
        if (/mouse/.test(icon)) return "󰍽"
        if (/gaming|joystick/.test(icon)) return "󰊖"
        if (/phone/.test(icon)) return "󰄜"
        if (/computer|laptop/.test(icon)) return "󰌢"
        if (/tablet/.test(icon)) return "󰓷"
        if (/watch/.test(icon)) return "󰓼"
        if (/display|video|tv/.test(icon)) return "󰍹"
        return "󰂯"
    }

    // Pareados recém-pareados conectam sozinhos assim que o pareamento termina.
    Instantiator {
        model: root.allDevices

        delegate: Connections {
            required property var modelData
            target: modelData
            function onPairedChanged(): void {
                if (modelData.paired && !modelData.connected)
                    modelData.connect()
            }
        }
    }
}
