import qs.config
import qs.components.common
import qs.controllers
import qs.modules.systemmenu
import Quickshell
import Quickshell.Hyprland
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes

Rectangle {
  id: root

  required property PanelWindow parentWindow
  property TrayMenu trayMenu: null
  readonly property bool isPrimary: Screens.isPrimary(parentWindow.screen)

  property bool systemTrayCollapsed: false
  property real systemTrayProgress: systemTrayCollapsed ? 0 : 1
  readonly property real barBottom: Config.bar_bottom
  // Botões que abrem a bandeja em cada página (clima e recursos apenas no principal).
  readonly property Item weatherButton: weatherButtonLoader.item
  readonly property Item clockButton: dateButton
  readonly property Item resourcesButton: rightControlsLoader.item?.resourcesButton ?? null

  anchors {
    top: parent.top
    left: parent.left
    right: parent.right
  }
  color: "transparent"
  implicitWidth: parent.width
  // Flutuante, a barra tem margem em volta; no modo moldura ela é a faixa
  // superior da moldura, que desenha o fundo (ScreenFrame).
  implicitHeight: Config.frame_enabled ? Config.bar_thickness : Config.topbar_height
  height: implicitHeight

  // Painel encaixado à direita além do menu do sistema (popups de
  // notificação); definido por quem monta a barra.
  property bool rightDocked: false

  // Lançador aberto e preso a esta barra (canto esquerdo).
  readonly property bool launcherDocked: Launcher.progress > 0 && Launcher.attached
    && Launcher.screen === parentWindow.screen

  // Cantos inferiores da barra flutuante: ficam retos enquanto há um painel
  // encaixado embaixo deles, para a lateral do painel continuar a borda da
  // barra.
  DockedCorner {
    id: leftCorner
    docked: root.launcherDocked
    radius: mainRect.radius
  }

  DockedCorner {
    id: rightCorner
    // O menu continua encaixado até terminar de recolher; os popups, até a
    // pilha sumir.
    docked: (systemMenuLoader.item?.panelProgress ?? 0) > 0 || root.rightDocked
    radius: mainRect.radius
  }

  Behavior on systemTrayProgress {
    NumberAnimation {
      // Width is clipped during this transition; avoid the spatial curve's
      // overshoot so the tray never stretches past its final size and snaps back.
      duration: 360
      easing.type: Easing.OutCubic
    }
  }

  Loader {
    id: systemMenuLoader
    active: root.isPrimary

    sourceComponent: SystemMenu {
      parentWindow: root.parentWindow
      barBottom: root.barBottom
      toggleButtons: rightControlsLoader.item
        ? [rightControlsLoader.item.networkButton,
           rightControlsLoader.item.soundButton,
           rightControlsLoader.item.powerButton]
        : []
    }
  }

  Connections {
    target: Session
    function onLockedChanged(): void {
      if (Session.locked && root.trayMenu)
        root.trayMenu.close()
    }
  }

  // Relógio da barra; só acorda na virada do minuto.
  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  // Main rect
  Rectangle {
    id: mainRect
    anchors.fill: parent
    anchors.margins: Config.frame_enabled ? 0 : Config.bar_margin
    color: Config.frame_enabled ? "transparent" : Theme.crust
    radius: Config.frame_enabled ? 0 : Config.topbar_corner_radius
    // Cantos inferiores retos enquanto há um painel encaixado embaixo deles
    // (lançador à esquerda; menu do sistema ou popups à direita), para a
    // lateral do painel continuar a borda da barra. Viram 90° assim que o
    // painel começa a abrir e só se arredondam depois que ele fecha.
    bottomLeftRadius: leftCorner.value
    bottomRightRadius: rightCorner.value

    RowLayout {
      anchors.fill: parent
      anchors.margins: Config.bar_padding
      // Na moldura, os controles se alinham à borda do recorte.
      anchors.leftMargin: Config.frame_enabled ? Config.frame_thickness : Config.bar_padding
      anchors.rightMargin: Config.frame_enabled ? Config.frame_thickness : Config.bar_padding

      // LEFT
      Item {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignLeft

        Row {
          spacing: 3
          anchors.verticalCenter: parent.verticalCenter

          Button {
            height: mainRect.height - 6
            contentItem: Label {
              font.family: Theme.font_nerd
              font.pixelSize: 32
              color: Theme.textStrong
              //text: "\ue795" // terminal
              text: "\udb82\udcc7" // arch-icon
              //text: "\uf40e" // Apps icon
            }
            tooltip: "Aplicativos"
            onClicked: {
              Launcher.toggle(root.parentWindow.screen)
            }
          }

          // Workspaces dedicadas deste monitor
          Workspaces {
            targetScreen: root.parentWindow.screen
          }

          // Focused window (apenas no monitor principal; não instancia nos secundários)
          Loader {
            active: root.isPrimary
            anchors.verticalCenter: parent.verticalCenter

            sourceComponent: Button {
              visible: (Hyprland.focusedWorkspace?.toplevels?.values.length ?? 0) > 0
              iconSource: Utils.getAppIcon(Hyprland.activeToplevel?.wayland?.appId ?? "", "application-x-executable")
              height: mainRect.height - 6
              text: Hyprland.activeToplevel?.title ? (Hyprland.activeToplevel.title.length > 60 ?
                    Hyprland.activeToplevel.title.substring(0, 60) + "…" :
                    Hyprland.activeToplevel.title) : ""
              tooltip: Hyprland.activeToplevel?.title ?? ""

              // Clique direito: menu contextual da janela em foco.
              TapHandler {
                acceptedButtons: Qt.RightButton
                onTapped: (eventPoint, button) => {
                  const window = Hyprland.activeToplevel
                  if (!window)
                    return
                  const point = parent.mapToItem(null, eventPoint.position.x, eventPoint.position.y)
                  TooltipManager.hide(parent)
                  ContextMenu.show(root.parentWindow.screen, point.x, point.y, [
                    { text: "Fechar", icon: "\uf00d", danger: true, action: () => {
                      if (window.wayland)
                        window.wayland.close()
                      else
                        Hyprland.dispatch(Hyprland.usingLua
                          ? `hl.dsp.window.close({ window = "address:${window.address}" })`
                          : `closewindow address:${window.address}`)
                    } }
                  ])
                }
              }
            }
          }
        }
      }

      // CENTER
      Item {
        Layout.alignment: Qt.AlignHCenter
        Layout.fillWidth: true

        Row {
          spacing: 3
          anchors.centerIn: parent

          // Weather (apenas no monitor principal; evita WeatherIcon animado nos secundários)
          Loader {
            id: weatherButtonLoader
            active: root.isPrimary
            anchors.verticalCenter: parent.verticalCenter

            sourceComponent: Button {
              id: btn
              height: mainRect.height - 6
              tooltip: "Clima"
              active: Notifications.trayOpen
                && Notifications.trayPage === "weather"
                && Notifications.trayScreen === root.parentWindow.screen
              onClicked: Notifications.toggleTray("weather", root.parentWindow.screen)

              contentItem: Row {
                spacing: 10

                // Na cor da barra.
                WeatherIcon {
                  visible: Weather.hasData
                  anchors.verticalCenter: parent.verticalCenter
                  width: 26
                  height: 26
                  condition: Weather.condition
                  isDay: Weather.isDay
                  tint: btn.active ? Theme.textStrong : Theme.barText
                }

                Label {
                  visible: !Weather.hasData
                  font.family: Theme.font_nerd
                  font.pixelSize: 28
                  color: btn.active ? Theme.textStrong : Theme.barText
                  text: "\ue347"
                }

                Label {
                  font.family: Theme.font_display
                  font.pixelSize: btn.fontSize
                  color: btn.active ? Theme.textStrong : Theme.barText
                  text: (Weather.hasData) ? `${Weather.tempCurrent}${Config.temperature_metric}` : "\uf141"
                }
              }
            }
          }
          
          // Data e hora; abre o painel de notificações neste monitor
          Button {
            id: dateButton
            height: mainRect.height - 6
            active: Notifications.trayOpen
              && Notifications.trayPage === "notifications"
              && Notifications.trayScreen === root.parentWindow.screen
            text: {
              const months = ["jan", "fev", "mar", "abr", "mai", "jun",
                              "jul", "ago", "set", "out", "nov", "dez"]
              const now = clock.date
              return `${Qt.formatDateTime(now, "dd")} de ${months[now.getMonth()]} ${Qt.formatDateTime(now, "HH:mm")}`
            }
            onClicked: Notifications.toggleTray("notifications", root.parentWindow.screen)
          }
        }
      }

      // RIGHT (controles completos só no monitor principal; nos secundários,
      // o botão do painel de widgets)
      Item {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignRight

        Loader {
          active: !root.isPrimary
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter

          sourceComponent: Button {
            height: mainRect.height - 6
            // Grade de blocos; apagada enquanto o painel está oculto.
            contentItem: Label {
              font.family: Theme.font_awesome
              font.pixelSize: 16
              color: Config.secondary_widgets ? Theme.textStrong : Theme.overlay1
              text: "\uf009"
            }
            tooltip: Config.secondary_widgets ? "Ocultar widgets" : "Mostrar widgets"
            tooltipScreen: root.parentWindow.screen
            onClicked: Preferences.behavior.secondaryWidgets = !Preferences.behavior.secondaryWidgets
          }
        }

        Loader {
          id: rightControlsLoader
          active: root.isPrimary
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          height: mainRect.height - 6

          sourceComponent: Row {
            // Keep every control in the right group on the same vertical axis.
            // SystemResources derives its height from this row, so an explicit
            // height also prevents the system tray from changing the row's geometry.
            height: mainRect.height - 6
            spacing: 3

            readonly property alias resourcesButton: systemResources.button
            readonly property alias networkButton: networkButton
            readonly property alias soundButton: soundButton
            readonly property alias powerButton: powerButton

            SystemResources {
              id: systemResources
            }

            Item {
              id: systemTrayClip
              width: systemTrayContent.implicitWidth * root.systemTrayProgress
              height: mainRect.height - 6
              clip: true

              SystemTray {
                id: systemTrayContent
                parentWindow: root.parentWindow
                trayMenu: root.trayMenu
                width: implicitWidth
                height: implicitHeight
                x: -implicitWidth * (1 - root.systemTrayProgress)
                opacity: root.systemTrayProgress
              }
            }

            // Collapse the application icons in the system tray.
            Button {
              height: mainRect.height - 6
              contentItem: Label {
                font.family: Theme.font_nerd
                font.pixelSize: 18
                color: Theme.textStrong
                text: root.systemTrayCollapsed ? "\uf053" : "\uf054"
              }
              tooltip: root.systemTrayCollapsed ? "Expandir ícones da bandeja" : "Recolher ícones da bandeja"
              onClicked: root.systemTrayCollapsed = !root.systemTrayCollapsed
            }

            // Network button
            Button {
              id: networkButton
              height: mainRect.height - 6
              contentItem: Label {
                font.family: Theme.font_awesome
                font.pixelSize: 16
                color: Network.online ? Theme.textStrong : Theme.overlay1
                text: Network.connectionKind === "Wi-Fi" ? "\uf1eb" : "\uf6ff"

                // Ponto no canto quando a rede está conectada mas sem
                // internet (vermelho) ou pedindo login (amarelo).
                Rectangle {
                  readonly property bool problem: Network.online && Network.connectivity !== "full"
                    && Network.connectivity !== "unknown"
                  visible: problem
                  anchors.right: parent.right
                  anchors.rightMargin: -2
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: 2
                  width: 7
                  height: 7
                  radius: 3.5
                  color: Network.connectivity === "portal" ? Theme.yellow : Theme.red
                  border.width: 1.5
                  border.color: Theme.crust
                }
              }
              tooltip: !Network.online ? "Rede (desconectado)"
                : `Rede (${Network.activeConnection} · ${Network.connectivityLabel.toLowerCase()})`
              onClicked: systemMenuLoader.item?.toggle("network")
            }

            // Sound button
            Button {
              id: soundButton
              height: mainRect.height - 6
              contentItem: Label {
                font.family: Theme.font_awesome
                font.pixelSize: 16
                color: Theme.textStrong
                text: Audio.muted || Audio.volume <= 0 ? "\uf6a9"
                  : Audio.volume < 0.5 ? "\uf027" : "\uf028"
              }
              tooltip: Audio.muted ? "Som (silenciado)" : `Som (${Math.round(Audio.volume * 100)}%)`
              onClicked: systemMenuLoader.item?.toggle("sound")
            }

            // Turn off button
            Button {
              id: powerButton
              height: mainRect.height - 6
              contentItem: Label {
                font.family: Theme.font_awesome
                font.pixelSize: 16
                color: Theme.textStrong
                text: "\uf011"
              }
              tooltip: "Energia e sessão"
              onClicked: systemMenuLoader.item?.toggle("power")
            }
          }
        }
      }
    }
  }
}
