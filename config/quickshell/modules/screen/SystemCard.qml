pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.modules.systempanel
import QtQuick

// Sistema: anéis de CPU, RAM e GPU com o histórico, rede, processos e
// discos.
Rectangle {
  id: card

  // Painel recolhido: não precisa ler processos e discos.
  property bool shown: true

  readonly property bool hasGpu: System.gpuType !== "NONE"
  // Processos e discos só são lidos enquanto o cartão está à mostra.
  readonly property bool measuring: card.shown
  property bool counted: false

  function updateCount(): void {
    if (measuring === counted)
      return
    System.detailUsers += measuring ? 1 : -1
    counted = measuring
  }
  onMeasuringChanged: updateCount()
  Component.onCompleted: updateCount()
  Component.onDestruction: {
    if (counted)
      System.detailUsers -= 1
  }

  function degrees(value: real): string {
    return `${Math.round(value)}${Config.temperature_metric}`
  }
  function temperatureColor(value: real): color {
    return value >= 90 ? Theme.red : value >= 75 ? Theme.yellow : Theme.subtext0
  }
  function usageColor(value: real, base: color): color {
    return value >= 0.92 ? Theme.red : value >= 0.8 ? Theme.yellow : base
  }

  height: content.implicitHeight + 32
  radius: Theme.radius_m
  color: Theme.base

  Column {
    id: content
    x: 16
    y: 16
    width: parent.width - 32
    spacing: 14

    // ---- Cabeçalho ----

    Item {
      width: parent.width
      height: 18

      Row {
        spacing: 8
        anchors.verticalCenter: parent.verticalCenter

        Text {
          anchors.baseline: hostLabel.baseline
          text: "Sistema"
          color: Theme.text
          font.family: Theme.font_ui
          font.pixelSize: 13
          font.weight: Font.DemiBold
        }

        Text {
          id: hostLabel
          text: [System.hostname, System.kernel ? `Linux ${System.kernel}` : ""]
            .filter(part => part).join(" · ")
          color: Theme.overlay1
          font.family: Theme.font_ui
          font.pixelSize: 11
        }
      }

      Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: `ligado há ${System.formatUptime(System.uptimeSec)}`
        color: Theme.overlay1
        font.family: Theme.font_ui
        font.pixelSize: 11
      }
    }

    // ---- CPU, RAM e GPU ----

    Row {
      id: gauges
      width: parent.width
      spacing: 8

      readonly property int count: card.hasGpu ? 3 : 2
      readonly property real tileWidth: (width - spacing * (count - 1)) / count

      ResourceTile {
        label: "CPU"
        model: System.cpuModel.replace(/^(AMD|Intel)\s+/, "")
        value: System.cpuPerc
        accent: Theme.blue
        history: System.cpuHistory
        primary: System.cpuTemp > 0 ? card.degrees(System.cpuTemp) : ""
        primaryColor: card.temperatureColor(System.cpuTemp)
        secondary: `carga ${System.loadAvg.map(value => value.toFixed(2)).join("  ")}`
      }

      ResourceTile {
        readonly property var used: System.formatKib(System.memUsed)
        readonly property var total: System.formatKib(System.memTotal)
        label: "RAM"
        model: "Memória"
        value: System.memPerc
        accent: Theme.mauve
        history: System.memHistory
        primary: `${used.value.toFixed(1)} ${used.unit}`
        primaryColor: Theme.text
        secondary: `de ${total.value.toFixed(1)} ${total.unit}`
      }

      ResourceTile {
        visible: card.hasGpu
        label: "GPU"
        model: System.gpuModel
        value: System.gpuPerc
        accent: Theme.green
        history: System.gpuHistory
        primary: {
          const parts = []
          if (System.gpuTemp > 0)
            parts.push(card.degrees(System.gpuTemp))
          if (!isNaN(System.gpuPower))
            parts.push(`${Math.round(System.gpuPower)} W`)
          return parts.join(" · ")
        }
        primaryColor: card.temperatureColor(System.gpuTemp)
        secondary: System.vramTotal > 0
          ? `VRAM ${(System.vramUsed / 1024).toFixed(1)} de ${Math.round(System.vramTotal / 1024)} GiB`
          : ""
      }
    }

    // ---- Rede e discos | processos ----

    Item {
      width: parent.width
      height: leftColumn.implicitHeight

      Column {
        id: leftColumn
        width: (parent.width - 33) / 2
        spacing: 10

        Item {
          width: parent.width
          height: 20

          SectionTitle {
            id: netTitle
            anchors.verticalCenter: parent.verticalCenter
            text: "Rede"
          }

          // Estado da internet, como o ponto do botão de rede da barra.
          Rectangle {
            id: netBadge
            readonly property color tone: !Network.online ? Theme.red
              : Network.connectivity === "full" ? Theme.green
              : Network.connectivity === "portal" ? Theme.yellow
              : Network.connectivity === "unknown" ? Theme.overlay1
              : Theme.red

            anchors.right: parent.right
            anchors.verticalCenter: netTitle.verticalCenter
            width: badgeRow.implicitWidth + 16
            height: 20
            radius: height / 2
            color: Theme.alpha(tone, 0.14)

            Row {
              id: badgeRow
              anchors.centerIn: parent
              spacing: 6

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 6
                height: 6
                radius: 3
                color: netBadge.tone
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Network.online && Network.connectionKind
                  ? `${Network.connectivityLabel} · ${Network.connectionKind}`
                  : Network.connectivityLabel
                color: netBadge.tone
                font.family: Theme.font_ui
                font.pixelSize: 10
                font.weight: Font.DemiBold
              }
            }
          }
        }

        Item {
          width: parent.width
          height: rates.height

          Row {
            id: rates
            spacing: 18

            RateLabel {
              glyph: ""
              accent: Theme.sapphire
              text: System.formatRate(System.netRx)
            }

            RateLabel {
              glyph: ""
              accent: Theme.mauve
              text: System.formatRate(System.netTx)
            }
          }

          // Escala do gráfico.
          Text {
            anchors.right: parent.right
            anchors.verticalCenter: rates.verticalCenter
            text: `pico ${System.formatRate(netGraph.peak)}`
            color: Theme.overlay0
            font.family: Theme.font_ui
            font.pixelSize: 10
          }
        }

        // Download e upload na mesma escala (o pico da janela).
        Item {
          id: netGraph
          readonly property real peak: Math.max(16384,
            ...System.netRxHistory, ...System.netTxHistory)

          width: parent.width
          height: 40

          Sparkline {
            anchors.fill: parent
            values: System.netRxHistory.map(value => value / netGraph.peak)
            capacity: System.historyLength
            color: Theme.sapphire
          }

          Sparkline {
            anchors.fill: parent
            values: System.netTxHistory.map(value => value / netGraph.peak)
            capacity: System.historyLength
            color: Theme.mauve
          }
        }

        Item { width: 1; height: 2 }

        SectionTitle { text: "Armazenamento" }

        Repeater {
          model: System.disks

          delegate: Item {
            id: diskRow
            required property var modelData
            readonly property real usage: modelData.used / modelData.size

            width: leftColumn.width
            height: 30

            Text {
              anchors.left: parent.left
              anchors.right: diskSize.left
              anchors.rightMargin: 8
              anchors.top: parent.top
              elide: Text.ElideMiddle
              text: diskRow.modelData.mount
              color: Theme.text
              font.family: Theme.font_ui
              font.pixelSize: 11
            }

            Text {
              id: diskSize
              anchors.right: parent.right
              anchors.top: parent.top
              textFormat: Text.StyledText
              text: `${System.formatBytes(diskRow.modelData.used)} <font color="${Theme.overlay1}">/ ${System.formatBytes(diskRow.modelData.size)}</font>`
              color: Theme.text
              font.family: Theme.font_ui
              font.pixelSize: 10
            }

            Rectangle {
              anchors.bottom: parent.bottom
              anchors.bottomMargin: 4
              width: parent.width
              height: 5
              radius: 2.5
              color: Theme.surface1

              Rectangle {
                width: Math.max(height, parent.width * diskRow.usage)
                height: parent.height
                radius: parent.radius
                color: card.usageColor(diskRow.usage, Theme.sapphire)
              }
            }
          }
        }

        Text {
          visible: System.disks.length === 0
          text: "Medindo…"
          color: Theme.overlay1
          font.family: Theme.font_ui
          font.pixelSize: 11
        }
      }

      Rectangle {
        x: leftColumn.width + 16
        width: 1
        height: parent.height
        color: Theme.alpha(Theme.text, 0.08)
      }

      Column {
        id: processColumn

        // Quantos processos cabem na altura da coluna da esquerda; as
        // linhas esticam para fechar a altura exata.
        readonly property real available: parent.height - processHeader.height - spacing
        readonly property int rowCount: Math.max(1, Math.floor((available + spacing) / (30 + spacing)))
        readonly property real rowHeight: (available - spacing * (rowCount - 1)) / rowCount

        x: leftColumn.width + 33
        width: parent.width - x
        spacing: 6

        Item {
          id: processHeader
          width: parent.width
          height: 20

          SectionTitle {
            id: processTitle
            anchors.verticalCenter: parent.verticalCenter
            text: "Processos"
          }

          // Ordem (a mesma do painel do sistema).
          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Repeater {
              model: [{ key: "cpu", label: "CPU" }, { key: "mem", label: "RAM" }]

              delegate: Rectangle {
                id: chip
                required property var modelData
                readonly property bool selected: System.processSort === modelData.key

                width: chipLabel.implicitWidth + 14
                height: 18
                radius: height / 2
                color: selected ? Theme.alpha(Theme.blue, 0.18)
                  : chipMouse.containsMouse ? Theme.alpha(Theme.text, 0.08) : "transparent"

                Text {
                  id: chipLabel
                  anchors.centerIn: parent
                  text: chip.modelData.label
                  color: chip.selected ? Theme.blue : Theme.overlay1
                  font.family: Theme.font_ui
                  font.pixelSize: 10
                  font.weight: Font.DemiBold
                }

                MouseArea {
                  id: chipMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: System.processSort = chip.modelData.key
                }
              }
            }
          }
        }

        Repeater {
          model: System.sortedProcesses.slice(0, processColumn.rowCount)

          delegate: Item {
            id: processRow
            required property var modelData
            readonly property bool byMem: System.processSort === "mem"
            readonly property real share: byMem
              ? modelData.mem * 1024 / Math.max(1, System.memTotal)
              : modelData.cpu

            width: processColumn.width
            height: processColumn.rowHeight

            Text {
              anchors.left: parent.left
              anchors.right: processValues.left
              anchors.rightMargin: 8
              anchors.top: parent.top
              elide: Text.ElideRight
              textFormat: Text.StyledText
              text: processRow.modelData.count > 1
                ? `${processRow.modelData.name} <font color="${Theme.overlay1}">×${processRow.modelData.count}</font>`
                : processRow.modelData.name
              color: Theme.text
              font.family: Theme.font_ui
              font.pixelSize: 11
            }

            Text {
              id: processValues
              anchors.right: parent.right
              anchors.top: parent.top
              textFormat: Text.StyledText
              text: {
                const cpu = `${(processRow.modelData.cpu * 100).toFixed(processRow.modelData.cpu < 0.1 ? 1 : 0)}%`
                const mem = System.formatBytes(processRow.modelData.mem * 1048576)
                // CPU sempre à esquerda; a métrica da ordem fica em destaque.
                return processRow.byMem
                  ? `<font color="${Theme.overlay1}">${cpu} ·</font> ${mem}`
                  : `${cpu} <font color="${Theme.overlay1}">· ${mem}</font>`
              }
              color: Theme.text
              font.family: Theme.font_ui
              font.pixelSize: 10
            }

            Rectangle {
              anchors.bottom: parent.bottom
              anchors.bottomMargin: 6
              width: parent.width
              height: 3
              radius: 1.5
              color: Theme.surface1

              Rectangle {
                width: Math.max(height, parent.width * Math.min(1, processRow.share))
                height: parent.height
                radius: parent.radius
                color: processRow.byMem ? Theme.mauve : Theme.blue

                Behavior on width {
                  NumberAnimation { duration: 400; easing.type: Easing.OutCubic }
                }
              }
            }
          }
        }

        Text {
          visible: System.sortedProcesses.length === 0
          text: "Medindo…"
          color: Theme.overlay1
          font.family: Theme.font_ui
          font.pixelSize: 11
        }
      }
    }
  }

  // Um recurso: anel de uso, detalhes ao lado e o histórico embaixo.
  component ResourceTile: Rectangle {
    id: tile

    property string label
    property string model
    property real value
    property color accent
    property var history: []
    property string primary
    property color primaryColor: Theme.text
    property string secondary

    width: parent?.tileWidth ?? 0
    height: 132
    radius: Theme.radius_s
    color: Theme.alpha(Theme.text, 0.04)
    clip: true

    UsageGauge {
      id: gauge
      x: 10
      y: 10
      width: 64
      height: 64
      thickness: 6
      value: tile.value
      color: tile.value >= 0.92 ? Theme.red : tile.value >= 0.8 ? Theme.yellow : tile.accent
      label: tile.label
    }

    Column {
      anchors.left: gauge.right
      anchors.leftMargin: 10
      anchors.right: parent.right
      anchors.rightMargin: 10
      anchors.verticalCenter: gauge.verticalCenter
      spacing: 2

      Text {
        width: parent.width
        visible: text.length > 0
        elide: Text.ElideRight
        text: tile.model
        color: Theme.subtext0
        font.family: Theme.font_ui
        font.pixelSize: 10
      }

      Text {
        width: parent.width
        visible: text.length > 0
        elide: Text.ElideRight
        text: tile.primary
        color: tile.primaryColor
        font.family: Theme.font_ui
        font.pixelSize: 13
        font.weight: Font.DemiBold
      }

      Text {
        width: parent.width
        visible: text.length > 0
        elide: Text.ElideRight
        text: tile.secondary
        color: Theme.overlay1
        font.family: Theme.font_ui
        font.pixelSize: 10
      }
    }

    Sparkline {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      height: 44
      values: tile.history
      capacity: System.historyLength
      color: tile.accent
    }
  }

  component SectionTitle: Text {
    color: Theme.subtext0
    font.family: Theme.font_ui
    font.pixelSize: 11
    font.weight: Font.DemiBold
  }

  component RateLabel: Row {
    id: rate

    property string glyph
    property color accent
    property string text

    spacing: 6

    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: rate.glyph
      color: rate.accent
      font.family: Theme.font_awesome
      font.pixelSize: 11
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: rate.text
      color: Theme.text
      font.family: Theme.font_ui
      font.pixelSize: 13
      font.weight: Font.DemiBold
    }
  }
}
