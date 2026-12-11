pragma ComponentBehavior: Bound

import qs.config
import qs.components.common
import qs.controllers
import qs.modules.bar
import qs.modules.dock
import qs.modules.notifications
import qs.modules.osd
import qs.modules.systempanel
import Quickshell
import Quickshell.Wayland
import QtQuick

// Camada transparente em tela cheia de um monitor. Desenha a moldura (modo
// moldura), a barra (completa no monitor principal, reduzida nos demais) e,
// no monitor principal, tudo que brota dela (popups, painel, menus). A máscara
// de entrada deixa passar cliques fora desses elementos.
PanelWindow {
  id: win

  required property ShellScreen modelData
  readonly property bool isPrimary: Screens.isPrimary(modelData)
  readonly property bool hasBar: isPrimary || Config.bar_show_on_all_screens
  readonly property var primaryLayer: primaryLoader.item
  readonly property real barHeight: barLoader.item ? barLoader.item.y + barLoader.item.height : 0
  // Altura da faixa superior da moldura: a barra quando presente, ou a
  // espessura da moldura nos demais monitores.
  readonly property real frameTop: hasBar ? Config.bar_bottom : Config.frame_thickness

  onHasBarChanged: {
    if (!hasBar && Notifications.trayOpen && Notifications.trayScreen === modelData)
      Notifications.trayOpen = false
  }

  screen: modelData
  visible: hasBar || Config.frame_enabled
  color: "transparent"
  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }
  WlrLayershell.exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "quickshell-shell"

  mask: Region {
    ItemRegion { target: barLoader.item ?? null }
    ItemRegion { target: trayLoader.item ?? null }
    ItemRegion { target: win.primaryLayer?.popups ?? null }
    ItemRegion { target: win.primaryLayer?.systemPanel ?? null }
    ItemRegion { target: win.primaryLayer?.trayMenu ?? null }
    ItemRegion { target: dock.hoverZone }
  }

  // Espaço que as janelas do Hyprland não ocupam. Cada borda é uma janela à
  // parte porque esta camada ignora zonas exclusivas. Flutuante, só a barra
  // reserva o topo; no modo moldura, as quatro bordas reservam a moldura.
  ReservedEdge {
    targetScreen: win.modelData
    edge: "top"
    active: win.hasBar || Config.frame_enabled
    size: Config.frame_enabled ? win.frameTop : win.barHeight
  }
  ReservedEdge { targetScreen: win.modelData; edge: "left"; active: Config.frame_enabled; size: Config.frame_thickness }
  ReservedEdge { targetScreen: win.modelData; edge: "right"; active: Config.frame_enabled; size: Config.frame_thickness }
  ReservedEdge { targetScreen: win.modelData; edge: "bottom"; active: Config.frame_enabled; size: Config.frame_thickness }

  // Copia as imagens das notificações para o histórico (só no principal).
  Loader {
    active: win.isPrimary
    sourceComponent: NotificationImageCapture {}
  }

  // Moldura, barra e o que brota dela projetam uma sombra só.
  ShadowLayer {
    id: shadowLayer
    anchors.fill: parent
    // Sobra além da tela para as faixas finas da moldura projetarem sombra.
    bleed: Config.shadow_enabled && Config.frame_enabled ? 2 * Config.shadow_size : 0

    Loader {
      anchors.fill: parent
      active: Config.frame_enabled
      // Some no bloqueio junto com a barra, da qual a faixa de cima é o fundo.
      opacity: !Session.locked || Session.barVisibleWhileLocked ? 1 : 0
      visible: opacity > 0

      Behavior on opacity {
        NumberAnimation { duration: Config.motion_effect_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
      }

      sourceComponent: ScreenFrame {
        topBand: win.frameTop
        bleed: shadowLayer.bleed
      }
    }

    // Doca das janelas da área de trabalho, brotando da borda de baixo.
    Dock {
      id: dock
      targetScreen: win.modelData
    }

    Loader {
      id: barLoader
      anchors {
        top: parent.top
        left: parent.left
        right: parent.right
      }
      active: win.hasBar

      sourceComponent: Bar {
        parentWindow: win
        trayMenu: win.primaryLayer?.trayMenu ?? null
        rightDocked: win.primaryLayer?.popups?.docking ?? false
        visible: !Session.locked || Session.barVisibleWhileLocked
      }
    }

    // Bandeja de notificações sob demanda: só existe na tela ativa enquanto
    // aberta ou animando a saída, evitando duplicar ListView e widgets nos
    // monitores ociosos.
    Loader {
      id: trayLoader
      anchors.fill: parent
      property bool keepAlive: false
      active: (win.hasBar && Notifications.trayOpen && Notifications.trayScreen === win.modelData) || keepAlive
      onLoaded: keepAlive = true

      sourceComponent: NotificationTray {
        attachedBar: barLoader.item
        targetScreen: win.modelData
        pageButtons: win.isPrimary
          ? ({ weather: barLoader.item?.weatherButton ?? null, notifications: barLoader.item?.clockButton ?? null })
          : ({ notifications: barLoader.item?.clockButton ?? null })
        onClosed: trayLoader.keepAlive = false
      }
    }

    Loader {
      id: primaryLoader
      anchors.fill: parent
      active: win.isPrimary && barLoader.item !== null

      sourceComponent: Item {
        readonly property alias popups: popups
        readonly property alias systemPanel: systemPanel
        readonly property alias trayMenu: trayMenu

        // Indicador de volume, brotando da borda de baixo.
        VolumeOsd { liftedBy: dock.occupied }

        NotificationPopups {
          id: popups
          attachedTo: barLoader.item
        }

        SystemPanel {
          id: systemPanel
          attachedBar: barLoader.item
          anchorButton: barLoader.item?.resourcesButton ?? null
        }

        TrayMenu {
          id: trayMenu
          parentWindow: win
        }
      }
    }
  }

  // Região de entrada que acompanha um item e some quando ele está oculto.
  component ItemRegion: Region {
    property Item target: null

    x: target?.x ?? 0
    y: target?.y ?? 0
    width: target?.visible ? target.width : 0
    height: target?.visible ? target.height : 0
  }
}
