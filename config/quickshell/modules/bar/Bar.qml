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
  // Lado dos botões quadrados do menu do sistema (rede, Bluetooth, som,
  // energia) e da seta da bandeja: compactos, centrados na altura da barra.
  readonly property int menuButtonSize: 28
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
      duration: Config.ms(360)
      easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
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
           rightControlsLoader.item.bluetoothButton,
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
              iconSource: {
                const game = Steam.enabled ? Steam.gameForToplevel(Hyprland.activeToplevel) : null
                return game?.icon || game?.header
                    || Utils.getAppIcon(Hyprland.activeToplevel?.wayland?.appId ?? "", "application-x-executable")
              }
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
                  // Falhou (sem internet ou erro do serviço): nuvem desligada.
                  text: Weather.failed ? "\udb80\udd64" : "\ue347"
                }

                Label {
                  font.family: Theme.font_display
                  font.pixelSize: btn.fontSize
                  color: btn.active ? Theme.textStrong : Theme.barText
                  text: Weather.hasData ? `${Weather.tempCurrent}${Config.temperature_metric}`
                    : Weather.failed ? "--" : "\uf141"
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
            onClicked: Preferences.widgets.enabled = !Preferences.widgets.enabled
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
            readonly property alias bluetoothButton: bluetoothButton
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
            MenuButton {
              anchors.verticalCenter: parent.verticalCenter
              size: root.menuButtonSize
              glyph: root.systemTrayCollapsed ? "\udb80\udd41" : "\udb80\udd42"
              glyphColor: Theme.subtext0
              tooltip: root.systemTrayCollapsed ? "Expandir ícones da bandeja" : "Recolher ícones da bandeja"
              onClicked: root.systemTrayCollapsed = !root.systemTrayCollapsed
            }

            // Botões do menu do sistema, no estilo dos demais botões da barra;
            // o destaque desliza até o botão da página aberta.
            Rectangle {
              id: menuButtons
              readonly property string openPage: systemMenuLoader.item?.isOpen
                ? systemMenuLoader.item.menuType : ""
              readonly property Item openButton: openPage === "network" ? networkButton
                : openPage === "bluetooth" ? bluetoothButton
                : openPage === "sound" ? soundButton
                : openPage === "power" ? powerButton : null

              anchors.verticalCenter: parent.verticalCenter
              width: menuButtonRow.implicitWidth
              height: root.menuButtonSize
              color: "transparent"

              // Ao abrir o menu o destaque surge já no botão; só desliza ao
              // trocar de página com o menu aberto.
              onOpenButtonChanged: {
                if (!openButton)
                  return
                highlight.slide = highlight.opacity > 0.5
                highlight.x = menuButtonRow.x + openButton.x
                highlight.slide = true
              }

              Rectangle {
                id: highlight
                property bool slide: true
                width: root.menuButtonSize
                height: root.menuButtonSize
                radius: Config.bar_button_radius
                color: Theme.surface1
                opacity: menuButtons.openButton ? 1 : 0
                scale: menuButtons.openButton ? 1 : 0.85
                Behavior on x {
                  enabled: highlight.slide
                  NumberAnimation { duration: Config.ms(300); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                }
                Behavior on opacity { NumberAnimation { duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
                Behavior on scale { NumberAnimation { duration: Config.ms(220); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
              }

              Row {
                id: menuButtonRow
                spacing: 2

                // Network button
                MenuButton {
                  id: networkButton
                  size: root.menuButtonSize
                  selected: menuButtons.openButton === networkButton
                  glyph: !Network.online ? "\udb80\ude02"
                    : Network.connectionKind === "Wi-Fi" ? "\udb81\udda9" : "\udb80\ude00"
                  glyphColor: !Network.online ? Theme.overlay1
                    : Network.connectivity === "portal" ? Theme.yellow
                    : Network.connectivity === "limited" || Network.connectivity === "none" ? Theme.red
                    : Theme.textStrong
                  tooltip: !Network.online ? "Rede (desconectado)"
                    : `Rede (${Network.activeConnection} · ${Network.connectivityLabel.toLowerCase()})`
                  onClicked: systemMenuLoader.item?.toggle("network")

                  // Ponto no canto quando a rede está conectada mas sem
                  // internet (vermelho) ou pedindo login (amarelo).
                  Rectangle {
                    readonly property bool problem: Network.online && Network.connectivity !== "full"
                      && Network.connectivity !== "unknown"
                    visible: problem
                    x: parent.width - width - 3
                    y: parent.height - height - 4
                    width: 7
                    height: 7
                    radius: 3.5
                    color: Network.connectivity === "portal" ? Theme.yellow : Theme.red
                    border.width: 1.5
                    border.color: Theme.crust
                  }
                }

                // Bluetooth button
                MenuButton {
                  id: bluetoothButton
                  size: root.menuButtonSize
                  selected: menuButtons.openButton === bluetoothButton
                  glyph: !BluetoothManager.enabled ? "\udb80\udcb2"
                    : BluetoothManager.connected.length > 0 ? "\udb80\udcb1" : "\udb80\udcaf"
                  glyphColor: BluetoothManager.enabled ? Theme.textStrong : Theme.overlay1
                  tooltip: !BluetoothManager.available ? "Bluetooth (sem adaptador)"
                    : !BluetoothManager.enabled ? "Bluetooth (desligado)"
                    : BluetoothManager.connected.length > 0
                      ? `Bluetooth (${BluetoothManager.connected.map(d => BluetoothManager.nameOf(d)).join(", ")})`
                      : "Bluetooth (ligado)"
                  onClicked: systemMenuLoader.item?.toggle("bluetooth")
                }

                // Sound button
                MenuButton {
                  id: soundButton
                  size: root.menuButtonSize
                  selected: menuButtons.openButton === soundButton
                  glyph: Audio.muted || Audio.volume <= 0 ? "\udb81\udd81"
                    : Audio.volume < 0.34 ? "\udb81\udd7f"
                    : Audio.volume < 0.67 ? "\udb81\udd80" : "\udb81\udd7e"
                  tooltip: Audio.muted ? "Som (silenciado)" : `Som (${Math.round(Audio.volume * 100)}%)`
                  onClicked: systemMenuLoader.item?.toggle("sound")

                  // Rolar sobre o ícone ajusta o volume: 5% por passo da roda;
                  // touchpads acumulam o deslocamento até completar um passo.
                  WheelHandler {
                    property real pending: 0
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: event => {
                      pending += event.angleDelta.y
                      const steps = Math.trunc(pending / 120)
                      if (steps === 0)
                        return
                      pending -= steps * 120
                      Audio.setVolume(Math.round((Audio.volume + steps * 0.05) * 20) / 20)
                    }
                  }
                }

                // Turn off button
                MenuButton {
                  id: powerButton
                  size: root.menuButtonSize
                  selected: menuButtons.openButton === powerButton
                  glyph: "\udb81\udc25"
                  tooltip: "Energia e sessão"
                  onClicked: systemMenuLoader.item?.toggle("power")
                }
              }
            }
          }
        }
      }
    }
  }
}
