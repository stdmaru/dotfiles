pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.modules.notifications
import qs.modules.systempanel
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Hyprland
import QtQuick

// Painel dos monitores secundários: relógio grande, mídia, clima, sistema e
// calendário sobre o papel de parede. Fica na camada da área de trabalho
// (atrás das janelas) e se recolhe assim que a workspace ganha uma janela.
Item {
  id: root

  required property ShellScreen targetScreen
  // Preferência do painel (botão na barra dos secundários); desligado, o
  // painel se recolhe como quando a workspace ganha uma janela.
  property bool allowed: true

  readonly property var hyprMonitor: Hyprland.monitors.values.find(m => m.name === targetScreen?.name) ?? null
  readonly property int workspaceId: hyprMonitor?.activeWorkspace?.id ?? -1
  // Workspace vazia (minimizadas não contam): o painel aparece.
  readonly property bool empty: !Hyprland.toplevels.values.some(toplevel =>
    toplevel.workspace?.id === root.workspaceId && !Hypr.isMinimized(toplevel.address))
  readonly property bool shown: allowed && empty && !Session.locked

  // 0 = recolhido, 1 = à mostra. Cada bloco entra um pouco depois do anterior.
  property real reveal: shown ? 1 : 0
  Behavior on reveal {
    NumberAnimation {
      duration: root.shown ? 700 : 320
      easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
    }
  }
  function stage(index: int): real {
    const delay = index * 0.08
    return Math.max(0, Math.min(1, (root.reveal - delay) / (1 - delay * 2)))
  }

  visible: reveal > 0.001

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  Column {
    id: column

    readonly property real topOffset: Config.bar_bottom + Math.round(root.height * 0.06)

    width: Math.min(620, root.width - 96)
    anchors.horizontalCenter: parent.horizontalCenter
    y: topOffset
    spacing: 14

    // ---- Relógio e data ----

    Item {
      id: clockBlock
      readonly property real stageValue: root.stage(0)
      width: parent.width
      height: clockColumn.height + 24
      opacity: stageValue
      transform: Translate { y: (1 - clockBlock.stageValue) * -24 }

      Column {
        id: clockColumn

        readonly property real clockSize: Math.round(Math.min(150, root.width * 0.13))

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

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: {
            const label = clock.date.toLocaleDateString(Qt.locale("pt_BR"), "dddd, d 'de' MMMM")
            return label.charAt(0).toUpperCase() + label.slice(1)
          }
          color: Theme.wallpaperSubtext
          font.family: Theme.font_ui
          font.pixelSize: Math.round(clockColumn.clockSize * 0.17)
        }
      }
    }

    // ---- Cartões ----

    // Música direto sobre o papel de parede, sem cartão.
    Item {
      id: media
      readonly property real stageValue: root.stage(1)
      width: parent.width
      height: desktopMedia.height + 30
      visible: Lyrics.player !== null
      opacity: stageValue
      transform: Translate { y: (1 - media.stageValue) * 28 }

      DesktopMedia {
        id: desktopMedia
        y: 4
        width: parent.width
      }
    }

    // Calendário e clima lado a lado.
    AgendaWeatherCard {
      id: agenda
      readonly property real stageValue: root.stage(2)
      width: parent.width
      targetScreen: root.targetScreen
      opacity: stageValue
      transform: Translate { y: (1 - agenda.stageValue) * 28 }
    }

    SystemCard {
      id: system
      shown: root.shown
      readonly property real stageValue: root.stage(3)
      width: parent.width
      opacity: stageValue
      transform: Translate { y: (1 - system.stageValue) * 28 }
    }

  }
}
