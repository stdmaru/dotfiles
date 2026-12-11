pragma ComponentBehavior: Bound

import qs.components.common
import qs.config
import qs.controllers
import Qt5Compat.GraphicalEffects
import Quickshell
import QtQuick

// Relógio grande, a data e, como na tela de bloqueio, o clima ao lado.
Item {
  id: root

  property bool shown: true
  property ShellScreen targetScreen: null

  // Entra descendo (os outros widgets sobem).
  readonly property real entryShift: -24

  height: clockColumn.height + 24

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  Column {
    id: clockColumn

    readonly property real clockSize: Math.round(Math.min(150, (root.targetScreen?.width ?? 1080) * 0.13))

    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 4

    layer.enabled: true
    layer.effect: DropShadow {
      radius: 22
      samples: 25
      color: "#70000000"
      verticalOffset: 3
    }

    Row {
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: Math.round(clockColumn.clockSize * 0.04)

      Text {
        id: hours
        text: Qt.formatDateTime(clock.date, "HH")
        color: Theme.wallpaperText
        font.family: Theme.font_display
        font.pixelSize: clockColumn.clockSize
        renderType: Text.CurveRendering
      }

      Text {
        anchors.baseline: hours.baseline
        text: ":"
        color: Theme.blue
        font.family: Theme.font_display
        font.pixelSize: clockColumn.clockSize
        renderType: Text.CurveRendering
      }

      Text {
        anchors.baseline: hours.baseline
        text: Qt.formatDateTime(clock.date, "mm")
        color: Theme.wallpaperSubtext
        font.family: Theme.font_ui
        font.weight: Font.Light
        font.pixelSize: clockColumn.clockSize
        renderType: Text.CurveRendering
      }
    }

    Row {
      id: dateRow
      readonly property real textSize: Math.round(clockColumn.clockSize * 0.17)

      anchors.horizontalCenter: parent.horizontalCenter
      spacing: 14

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: {
          const label = clock.date.toLocaleDateString(Qt.locale("pt_BR"), "dddd, d 'de' MMMM")
          return label.charAt(0).toUpperCase() + label.slice(1)
        }
        color: Theme.wallpaperSubtext
        font.family: Theme.font_ui
        font.pixelSize: dateRow.textSize
      }

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        visible: Weather.hasData
        width: 5
        height: 5
        radius: 2.5
        color: Theme.wallpaperSubtext
        opacity: 0.6
      }

      Row {
        id: weatherRow
        anchors.verticalCenter: parent.verticalCenter
        visible: Weather.hasData
        spacing: 8

        // Lugar do ícone; ele é desenhado por cima, fora da camada de sombra
        // (veja weatherIcon).
        Item {
          id: iconSlot
          anchors.verticalCenter: parent.verticalCenter
          width: Math.round(dateRow.textSize * 1.4)
          height: width
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: `${Math.round(Weather.tempCurrent)}°`
          color: Theme.wallpaperText
          font.family: Theme.font_display
          font.pixelSize: dateRow.textSize
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: Weather.description
            ? Weather.description.charAt(0).toUpperCase() + Weather.description.slice(1) : ""
          color: Theme.wallpaperSubtext
          font.family: Theme.font_ui
          font.pixelSize: Math.round(dateRow.textSize * 0.8)
        }
      }
    }
  }

  // O ícone animado fica fora da coluna do relógio: lá dentro, cada quadro da
  // animação refazia o desfoque da sombra do relógio inteiro. Aqui tem a
  // própria sombra, igual à do relógio, só do tamanho dele.
  WeatherIcon {
    id: weatherIcon
    visible: weatherRow.visible
    x: clockColumn.x + dateRow.x + weatherRow.x + iconSlot.x
    y: clockColumn.y + dateRow.y + weatherRow.y + iconSlot.y
    width: iconSlot.width
    height: iconSlot.height
    condition: Weather.condition
    isDay: Weather.isDay
    animated: root.shown
    layer.effect: DropShadow {
      transparentBorder: true
      radius: 22
      samples: 25
      color: "#70000000"
      verticalOffset: 3
    }
  }
}
