pragma Singleton

import Quickshell
import Quickshell.Services.Pipewire
import QtQuick

// Saída e entrada de áudio padrão via PipeWire. Volume e mudo são reativos:
// mudanças feitas por teclas de mídia ou outros programas aparecem
// imediatamente.
Singleton {
    id: root

    readonly property PwNode sink: Pipewire.defaultAudioSink
    readonly property bool available: !!root.sink?.audio
    readonly property real volume: root.sink?.audio?.volume ?? 0
    readonly property bool muted: root.sink?.audio?.muted ?? false

    // Microfone padrão.
    readonly property PwNode source: Pipewire.defaultAudioSource
    readonly property bool inputAvailable: !!root.source?.audio
    readonly property real inputVolume: root.source?.audio?.volume ?? 0
    readonly property bool inputMuted: root.source?.audio?.muted ?? false

    readonly property var outputs: Pipewire.nodes.values.filter(node =>
        node.isSink && !node.isStream && node.audio !== null)
    readonly property var streams: Pipewire.nodes.values.filter(node =>
        node.isStream && node.audio !== null)

    // Um nó só expõe (e aceita) volume enquanto estiver sendo acompanhado.
    PwObjectTracker {
        objects: [root.sink, root.source].filter(node => node)
    }

    function setVolume(value: real): void {
        if (!root.available)
            return

        const volume = Math.max(0, Math.min(1, value))
        root.sink.audio.volume = volume
        // Mexer no controle deslizante desfaz o mudo, como em qualquer mixer.
        if (root.sink.audio.muted && volume > 0)
            root.sink.audio.muted = false
    }

    function toggleMute(): void {
        if (root.available)
            root.sink.audio.muted = !root.sink.audio.muted
    }

    function setInputVolume(value: real): void {
        if (!root.inputAvailable)
            return
        const volume = Math.max(0, Math.min(1, value))
        root.source.audio.volume = volume
        if (root.source.audio.muted && volume > 0)
            root.source.audio.muted = false
    }

    function toggleInputMute(): void {
        if (root.inputAvailable)
            root.source.audio.muted = !root.source.audio.muted
    }

    function setDefaultOutput(node: PwNode): void {
        Pipewire.preferredDefaultAudioSink = node
    }

    // Nome legível, detalhe e ícone (Nerd Font) de uma saída ou entrada, a
    // partir das propriedades do ALSA: o monitor no HDMI, o produto no USB e
    // no Bluetooth, e "Placa-mãe" no áudio onboard.
    function deviceInfo(node: PwNode): var {
        const props = node?.properties ?? ({})
        const port = String(props["device.profile.name"] ?? "")
        const profile = String(props["device.profile.description"] ?? "")
        const bus = String(props["device.bus"] ?? "")
        const formFactor = String(props["device.form-factor"] ?? "")
        const nick = String(props["node.nick"] ?? "").replace(/\s+/g, " ").trim()
        let description = String(node?.description || props["node.description"] || node?.name || "")
        // "Wireless Headset Estéreo analógico" → "Wireless Headset".
        if (profile && description.endsWith(profile))
            description = description.slice(0, -profile.length).trim()
        description = description.replace(/\s*\[.*\]$/, "").trim()

        const isHdmi = /hdmi|displayport/i.test(port)
        const isOptical = /iec958/i.test(port)
        const isHeadset = formFactor === "headset" || formFactor === "headphone"
            || /headset|headphone|fone/i.test(description)

        let label = description
        let kind = bus === "usb" ? "USB" : bus === "bluetooth" ? "Bluetooth" : ""
        if (isHdmi) {
            label = nick && !/hdmi/i.test(nick) ? nick : "Monitor (HDMI)"
            kind = /displayport/i.test(port) ? "DisplayPort" : "HDMI"
        } else if (bus === "pci") {
            label = isOptical ? "Óptico (S/PDIF)" : "Placa-mãe"
            kind = isOptical ? "Digital" : "Analógico"
        }

        const glyph = bus === "bluetooth" ? "󰂯"
            : isHdmi ? "󰍹"
            : isHeadset ? "󰋎"
            : formFactor === "microphone" ? "󰍬"
            : "󰓃"

        return { label: label || "Dispositivo de áudio", detail: kind, glyph: glyph }
    }
}
