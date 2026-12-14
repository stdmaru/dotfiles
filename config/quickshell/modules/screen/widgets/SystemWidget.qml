pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.modules.systempanel
import QtQuick

// Sistema: CPU (com a RAM) e GPU (com a VRAM), cada um com anel de uso,
// histórico e termômetro; rede, processos e discos.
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

    // ---- CPU (com a RAM) e GPU (com a VRAM) ----

    Row {
      id: gauges
      width: parent.width
      spacing: 8

      readonly property int count: card.hasGpu ? 2 : 1
      readonly property real tileWidth: (width - spacing * (count - 1)) / count

      ResourceTile {
        label: "CPU"
        model: System.cpuModel.replace(/^(AMD|Intel)\s+/, "")
        info: `carga ${System.loadAvg[0].toFixed(2)}`
        value: System.cpuPerc
        accent: Theme.blue
        history: System.cpuHistory
        memLabel: "RAM"
        memUsed: System.memUsed * 1024
        memTotal: System.memTotal * 1024
        temperature: System.cpuTemp
        // Ryzen 7 5800X: 90° é o Tjmax da AMD, onde o boost passa a cortar
        // clock para segurar a temperatura; quente nos últimos graus antes.
        limits: [60, 75, 85, 90]
      }

      ResourceTile {
        visible: card.hasGpu
        label: "GPU"
        model: System.gpuModel
        info: isNaN(System.gpuPower) ? "" : `${Math.round(System.gpuPower)} W`
        value: System.gpuPerc
        accent: Theme.green
        history: System.gpuHistory
        memLabel: "VRAM"
        memUsed: System.vramUsed * 1048576
        memTotal: System.vramTotal * 1048576
        temperature: System.gpuTemp
        // RTX 3060: em 83° (alvo do GPU Boost) a placa começa a tirar clock
        // do boost para não esquentar mais, daí quente; o máximo de operação
        // da NVIDIA é 93° e o corte forçado de clock por calor, 95°.
        limits: [60, 72, 83, 93]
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
                  NumberAnimation { duration: Config.ms(400); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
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

  // Termômetro: tubo com escala de 30° a 100° e bulbo embaixo; o líquido
  // sobe e muda de cor com a temperatura.
  component Thermometer: Item {
    id: thermo

    property real temperature
    property color tone

    readonly property real minimum: 30
    readonly property real maximum: 100
    function levelOf(value: real): real {
      return Math.max(0, Math.min(1, (value - minimum) / (maximum - minimum)))
    }

    property real level: temperature > 0 ? levelOf(temperature) : 0
    Behavior on level {
      NumberAnimation { duration: Config.ms(700); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
    }

    readonly property real bulbSize: 18
    readonly property real tubeWidth: 8
    readonly property real tubeX: bulbSize / 2
    readonly property real bulbCenter: height - bulbSize / 2
    // Altura útil da escala: do topo do bulbo ao topo do tubo.
    readonly property real scaleBottom: bulbCenter - bulbSize / 2
    readonly property real scaleTop: tubeWidth / 2 + 2
    function yOf(fraction: real): real {
      return scaleBottom - fraction * (scaleBottom - scaleTop)
    }

    width: bulbSize + 20
    implicitHeight: 60

    // Brilho do bulbo, mais forte quanto mais quente.
    Rectangle {
      x: thermo.tubeX - width / 2
      y: thermo.bulbCenter - height / 2
      width: thermo.bulbSize + 8
      height: width
      radius: width / 2
      color: Theme.alpha(thermo.tone, 0.08 + 0.22 * thermo.level)
      visible: thermo.temperature > 0
    }

    // Vidro: tubo e bulbo.
    Rectangle {
      x: thermo.tubeX - width / 2
      width: thermo.tubeWidth
      height: thermo.bulbCenter
      radius: width / 2
      color: Theme.surface1
    }

    Rectangle {
      x: thermo.tubeX - width / 2
      y: thermo.bulbCenter - height / 2
      width: thermo.bulbSize
      height: width
      radius: width / 2
      color: Theme.surface1
    }

    // Líquido.
    Rectangle {
      x: thermo.tubeX - width / 2
      y: thermo.yOf(thermo.level)
      width: thermo.tubeWidth - 4
      height: thermo.bulbCenter - y
      radius: width / 2
      color: thermo.tone
      visible: thermo.temperature > 0

      // Reflexo do vidro.
      Rectangle {
        x: 1
        y: 3
        width: 1.5
        height: Math.max(0, parent.height - 6)
        radius: 1
        color: Qt.rgba(1, 1, 1, 0.3)
      }
    }

    Rectangle {
      x: thermo.tubeX - width / 2
      y: thermo.bulbCenter - height / 2
      width: thermo.bulbSize - 6
      height: width
      radius: width / 2
      color: thermo.temperature > 0 ? thermo.tone : Theme.overlay0

      Rectangle {
        x: parent.width * 0.24
        y: parent.height * 0.2
        width: parent.width * 0.26
        height: width
        radius: width / 2
        color: Qt.rgba(1, 1, 1, 0.35)
      }
    }

    // Escala.
    Repeater {
      model: [40, 60, 80, 100]

      delegate: Item {
        id: tick
        required property int modelData
        readonly property bool passed: thermo.temperature >= modelData

        x: thermo.tubeX + thermo.tubeWidth / 2 + 2
        y: thermo.yOf(thermo.levelOf(modelData))
        width: thermo.width - x
        height: 1

        Rectangle {
          width: 3
          height: 1
          color: Theme.alpha(Theme.text, 0.25)
        }

        Text {
          x: 5
          anchors.verticalCenter: parent.verticalCenter
          text: tick.modelData
          color: tick.passed ? thermo.tone : Theme.overlay0
          font.family: Theme.font_ui
          font.pixelSize: 8
        }
      }
    }
  }

  // Um processador e a sua memória: anel de uso, memória ao lado, o
  // histórico embaixo e o termômetro na coluna da direita.
  component ResourceTile: Rectangle {
    id: tile

    property string label
    property string model
    property string info
    property real value
    property color accent
    property var history: []
    property string memLabel
    property real memUsed      // bytes
    property real memTotal     // bytes
    property real temperature
    // Fim das faixas normal, moderada, elevada e quente. Quente começa onde o
    // chip passa a cortar clock por temperatura (ou logo antes); a partir do
    // último limite, a temperatura máxima de operação do fabricante, crítica.
    property var limits: [60, 75, 85, 90]
    readonly property var states: ["normal", "moderada", "elevada", "quente", "crítica"]

    // Uma cor por faixa: verde (normal), amarelo (moderada), laranja
    // (elevada), laranja-avermelhado (quente) e vermelho (crítica). Nos
    // últimos graus de cada faixa a cor já vai virando a da seguinte, para a
    // troca não ser um salto.
    function temperatureColor(value: real): color {
      if (value <= 0)
        return Theme.overlay1
      const lerp = (a, b, t) => Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1)
      const fade = 3
      const hot = lerp(Theme.peach, Theme.red, 0.6)
      const bands = [Theme.green, Theme.yellow, Theme.peach, hot, Theme.red]
      for (let i = 0; i < limits.length; i++) {
        if (value < limits[i]) {
          const t = (value - (limits[i] - fade)) / fade
          return t <= 0 ? bands[i] : lerp(bands[i], bands[i + 1], t)
        }
      }
      return Theme.red
    }
    function temperatureState(value: real): string {
      if (value <= 0)
        return "sem leitura"
      const band = limits.findIndex(limit => value < limit)
      return states[band < 0 ? limits.length : band]
    }
    function usageColor(value: real, base: color): color {
      return value >= 0.92 ? Theme.red : value >= 0.8 ? Theme.yellow : base
    }

    readonly property real memPerc: memTotal > 0 ? memUsed / memTotal : 0
    readonly property color memColor: usageColor(memPerc, Theme.mauve)
    property color tempColor: temperatureColor(temperature)
    Behavior on tempColor { ColorAnimation { duration: Config.ms(600) } }

    width: parent?.tileWidth ?? 0
    height: 148
    radius: Theme.radius_s
    color: Theme.alpha(Theme.text, 0.04)
    clip: true

    // ---- Coluna do termômetro ----

    Rectangle {
      id: thermoPanel
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      anchors.margins: 6
      width: 54
      radius: Theme.radius_s - 2
      color: Theme.alpha(tile.tempColor, 0.08)
      border.width: 1
      border.color: Theme.alpha(tile.tempColor, 0.14)

      Text {
        id: tempValue
        anchors.horizontalCenter: parent.horizontalCenter
        y: 8
        text: tile.temperature > 0 ? `${Math.round(tile.temperature)}°` : "—"
        color: tile.tempColor
        font.family: Theme.font_display
        font.pixelSize: 17
      }

      Text {
        id: tempState
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: tempValue.bottom
        anchors.topMargin: -3
        text: tile.temperatureState(tile.temperature)
        color: Theme.alpha(tile.tempColor, 0.85)
        font.family: Theme.font_ui
        font.pixelSize: 9
        font.weight: Font.DemiBold
      }

      Thermometer {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.horizontalCenterOffset: 3
        anchors.top: tempState.bottom
        anchors.topMargin: 8
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 10
        temperature: tile.temperature
        tone: tile.tempColor
      }
    }

    // ---- Cabeçalho ----

    Item {
      id: tileHeader
      x: 12
      y: 10
      width: thermoPanel.x - x - 10
      height: 16

      Row {
        anchors.left: parent.left
        anchors.right: infoLabel.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6

        Text {
          id: tileLabel
          anchors.verticalCenter: parent.verticalCenter
          text: tile.label
          color: tile.accent
          font.family: Theme.font_ui
          font.pixelSize: 12
          font.weight: Font.Bold
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width - tileLabel.width - parent.spacing
          elide: Text.ElideRight
          text: tile.model
          color: Theme.subtext0
          font.family: Theme.font_ui
          font.pixelSize: 10
        }
      }

      Text {
        id: infoLabel
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: tile.info
        color: Theme.overlay1
        font.family: Theme.font_ui
        font.pixelSize: 10
      }
    }

    // ---- Uso e memória ----

    UsageGauge {
      id: gauge
      x: 10
      y: tileHeader.y + tileHeader.height + 8
      width: 62
      height: 62
      thickness: 6
      value: tile.value
      color: tile.usageColor(tile.value, tile.accent)
      label: "uso"
    }

    Column {
      anchors.left: gauge.right
      anchors.leftMargin: 12
      anchors.right: tileHeader.right
      anchors.verticalCenter: gauge.verticalCenter
      spacing: 4
      visible: tile.memTotal > 0

      Item {
        width: parent.width
        height: memTitle.implicitHeight

        Text {
          id: memTitle
          text: tile.memLabel
          color: tile.memColor
          font.family: Theme.font_ui
          font.pixelSize: 10
          font.weight: Font.Bold
        }

        Text {
          anchors.right: parent.right
          text: `${Math.round(tile.memPerc * 100)}%`
          color: Theme.overlay1
          font.family: Theme.font_ui
          font.pixelSize: 10
        }
      }

      Text {
        width: parent.width
        elide: Text.ElideRight
        textFormat: Text.StyledText
        text: `${System.formatBytes(tile.memUsed)} <font color="${Theme.overlay1}" size="2">de ${System.formatBytes(tile.memTotal)}</font>`
        color: Theme.text
        font.family: Theme.font_ui
        font.pixelSize: 14
        font.weight: Font.DemiBold
      }

      Rectangle {
        width: parent.width
        height: 5
        radius: 2.5
        color: Theme.surface1

        Rectangle {
          width: Math.max(height, parent.width * Math.min(1, tile.memPerc))
          height: parent.height
          radius: parent.radius
          color: tile.memColor

          Behavior on width {
            NumberAnimation { duration: Config.ms(400); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
          }
        }
      }
    }

    // ---- Histórico de uso ----

    Item {
      anchors.left: parent.left
      anchors.right: thermoPanel.left
      anchors.rightMargin: 6
      anchors.bottom: parent.bottom
      height: 40

      Sparkline {
        anchors.fill: parent
        values: tile.history
        capacity: System.historyLength
        color: tile.accent
      }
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
