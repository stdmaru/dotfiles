import qs.components.common
import qs.config
import qs.controllers
import QtQuick
import Quickshell

// Uso do sistema na barra: CPU, RAM e GPU, cada um com seu ícone. A
// temperatura vem logo após o uso, mais apagada, e esquenta de cor quando
// passa dos limites. Clique abre o painel do sistema.
Row {
    id: root

    readonly property Item button: btn

    readonly property var memUsed: System.formatKib(System.memUsed)
    readonly property bool hasGpu: System.gpuType !== "NONE"

    function percent(value: real): string {
        return `${Math.round(value * 100)}%`
    }

    function degrees(value: real): string {
        return `${Math.round(value)}°`
    }

    Button {
        id: btn
        height: root.parent.height
        tooltip: [
            `CPU: ${root.percent(System.cpuPerc)}, ${Math.round(System.cpuTemp)}${Config.temperature_metric}`,
            `RAM: ${root.percent(System.memPerc)}, ${root.memUsed.value.toFixed(1)} ${root.memUsed.unit} de ${System.formatKib(System.memTotal).value.toFixed(1)} ${System.formatKib(System.memTotal).unit}`,
            root.hasGpu ? `GPU: ${root.percent(System.gpuPerc)}, ${Math.round(System.gpuTemp)}${Config.temperature_metric}` : ""
        ].filter(line => line).join("\n")

        contentItem: Row {
            spacing: 10

            ResourceStat {
                textColor: btn.active ? Theme.textStrong : Theme.barText
                fontSize: btn.fontSize
                icon: "\uf2db" // microchip
                value: root.percent(System.cpuPerc)
                widest: "99%"
                temperature: System.cpuTemp
            }

            ResourceStat {
                textColor: btn.active ? Theme.textStrong : Theme.barText
                fontSize: btn.fontSize
                icon: "\uf538" // memory (pente de RAM)
                value: root.percent(System.memPerc)
                widest: "99%"
                detail: `${root.memUsed.value.toFixed(1)} ${root.memUsed.unit}`
                detailWidest: ""
            }

            ResourceStat {
                visible: root.hasGpu
                icon: "\udb82\udcae" // expansion-card (placa de vídeo)
                iconFont: Theme.font_nerd_propo
                iconSize: 20
                value: root.percent(System.gpuPerc)
                widest: "99%"
                temperature: System.gpuTemp
            }
        }

        active: System.panelOpen
        onClicked: System.panelOpen = !System.panelOpen
    }
}
