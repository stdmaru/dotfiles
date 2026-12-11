pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Hyprland
import QtQuick

// Mensagens (Discord e outros apps de conversa) como uma caixa de entrada:
// uma linha por conversa, com o avatar, a última mensagem, a hora e quantas
// chegaram. Só entram os grupos de mensagem da bandeja (mesmo app, remetente
// e conversa; veja Notifications.messageGroupKey); avisos comuns ficam de
// fora. Clicar abre a conversa e a marca como lida; o x só dispensa.
Item {
  id: root

  property ShellScreen targetScreen: null
  // Conversas à mostra; as demais ficam para a bandeja.
  property int maxRows: 4

  // Chaves das conversas exibidas, da mais recente para a mais antiga.
  property var shownKeys: []
  property int unread: 0
  property int conversations: 0

  function refresh(): void {
    const keys = []
    let unread = 0
    let conversations = 0
    for (let i = 0; i < Notifications.tray.count; ++i) {
      const row = Notifications.tray.get(i)
      if (!row.key.startsWith("message|"))
        continue
      conversations++
      unread += row.group.notifications.length
      if (keys.length < root.maxRows)
        keys.push(row.key)
    }
    // Só reatribui quando muda: cada troca redesenha o painel inteiro.
    if (keys.join("\n") !== root.shownKeys.join("\n"))
      root.shownKeys = keys
    root.unread = unread
    root.conversations = conversations
  }

  Component.onCompleted: refresh()

  Connections {
    target: Notifications.tray
    // Depois do ciclo: a linha removida marca a saída (ListView.onRemove)
    // antes de a lista de exibidas mudar, e não some sem animar.
    function onCountChanged(): void { Qt.callLater(root.refresh) }
    function onRowsMoved(): void { Qt.callLater(root.refresh) }
    function onDataChanged(): void { Qt.callLater(root.refresh) }
  }

  // Grupos mudam no lugar (mensagem nova na mesma conversa): uma passada
  // barata a cada segundo mantém as contagens em dia (sem redesenhar nada
  // quando não mudam).
  Timer {
    interval: 1000
    repeat: true
    running: root.visible
    onTriggered: root.refresh()
  }

  // Relógio dos horários relativos ("5 min"): basta a cada 30 s.
  property real now: Date.now()
  Timer {
    interval: 30000
    repeat: true
    running: root.visible
    onTriggered: root.now = Date.now()
  }

  // Abre a conversa: a ação padrão da notificação, senão a janela do app.
  function open(group: var): void {
    const head = group?.head
    if (!head)
      return
    if (!Notifications.activateAction(head, "default")) {
      const app = String(head.desktopEntry || head.appName || "").toLowerCase()
      const window = Hyprland.toplevels.values.find(toplevel => {
        const appClass = String(toplevel.wayland?.appId ?? toplevel.lastIpcObject?.class ?? "").toLowerCase()
        return app && (appClass === app || appClass.includes(app) || app.includes(appClass) && appClass)
      })
      if (window) {
        if (Hypr.isMinimized(window.address))
          Hypr.restoreWindow(window.address)
        else
          Hypr.focusWindow(window.address)
      }
    }
    Notifications.dismissNotificationGroup(group.notifications)
  }

  function stamp(time: real): string {
    const minutes = Math.floor((root.now - time) / 60000)
    if (minutes < 1)
      return "agora"
    if (minutes < 60)
      return `${minutes} min`
    const date = new Date(time)
    const today = new Date()
    if (date.toDateString() === today.toDateString())
      return Qt.formatDateTime(date, "HH:mm")
    const yesterday = new Date(today.getTime() - 86400000)
    if (date.toDateString() === yesterday.toDateString())
      return "ontem"
    return Qt.formatDateTime(date, "dd/MM")
  }

  function plain(text: string): string {
    return String(text ?? "").replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
      .replace(/&amp;/g, "&").replace(/\s+/g, " ").trim()
  }

  height: card.height

  Rectangle {
    id: card

    width: parent.width
    height: header.height + body.height + 12
    radius: Theme.radius_m
    color: Theme.base
    clip: true

    Behavior on height { NumberAnimation { duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

    // ---- Cabeçalho ----

    Item {
      id: header
      width: parent.width
      height: 50

      Row {
        x: 16
        anchors.verticalCenter: parent.verticalCenter
        spacing: 9

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: ""
          color: Theme.blue
          font.family: Theme.font_awesome
          font.weight: Font.Black
          font.pixelSize: 14
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: "Mensagens"
          color: Theme.text
          font.family: Theme.font_ui
          font.pixelSize: 14
          font.weight: Font.DemiBold
        }

        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(height, unreadText.implicitWidth + 12)
          height: 18
          radius: height / 2
          color: Theme.blue
          opacity: root.unread > 0 ? 1 : 0
          scale: root.unread > 0 ? 1 : 0.6
          Behavior on opacity { NumberAnimation { duration: Config.ms(200); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
          Behavior on scale { NumberAnimation { duration: Config.ms(220); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_pop_curve } }

          Text {
            id: unreadText
            anchors.centerIn: parent
            text: root.unread > 99 ? "99+" : root.unread
            color: Theme.crust
            font.family: Theme.font_ui
            font.pixelSize: 10
            font.weight: Font.Bold
          }
        }
      }

      Row {
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        spacing: 4

        HeaderButton {
          glyph: ""
          tip: Notifications.doNotDisturb ? "Não perturbe ligado" : "Não perturbe"
          checked: Notifications.doNotDisturb
          onClicked: Preferences.notifications.doNotDisturb = !Preferences.notifications.doNotDisturb
        }

        HeaderButton {
          glyph: ""
          tip: "Marcar tudo como lido"
          opacity: root.conversations > 0 ? 1 : 0
          enabled: root.conversations > 0
          Behavior on opacity { NumberAnimation { duration: Config.ms(200); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
          onClicked: {
            const groups = []
            for (let i = 0; i < Notifications.tray.count; ++i) {
              const row = Notifications.tray.get(i)
              if (row.key.startsWith("message|"))
                groups.push(...row.group.notifications)
            }
            Notifications.dismissNotificationGroup(groups)
          }
        }
      }

      Rectangle {
        anchors.bottom: parent.bottom
        x: 16
        width: parent.width - 32
        height: 1
        color: Theme.alpha(Theme.text, 0.06)
      }
    }

    // ---- Conversas ----

    Item {
      id: body
      anchors.top: header.bottom
      anchors.topMargin: 6
      width: parent.width
      height: Math.max(list.contentHeight, root.shownKeys.length === 0 ? 64 : 0)
        + (root.conversations > root.shownKeys.length ? more.height : 0)

      // Sem mensagens: entra quando a última linha termina de sair.
      Column {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 14
        spacing: 4
        opacity: root.shownKeys.length === 0 && list.contentHeight < 4 ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: "Nenhuma mensagem nova"
          color: Theme.subtext0
          font.family: Theme.font_ui
          font.pixelSize: 13
        }

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: Notifications.doNotDisturb ? "o não perturbe está ligado" : "você está em dia"
          color: Theme.overlay0
          font.family: Theme.font_ui
          font.pixelSize: 11
        }
      }

      ListView {
        id: list
        width: parent.width
        height: contentHeight
        interactive: false
        model: Notifications.tray

        delegate: Item {
          id: conversation

          required property string key
          required property var group
          required property int index

          readonly property bool listed: root.shownKeys.includes(key)
          // Saindo do modelo: mantém o tamanho que tinha durante a transição.
          property bool removing: false
          property bool wasListed: false
          onListedChanged: if (!removing) wasListed = listed
          Component.onCompleted: wasListed = listed
          ListView.onRemove: removing = true
          readonly property bool shownRow: removing ? wasListed : listed
          readonly property var head: group?.head ?? null
          // Saída pedida (limpar tudo / marcar como lido): desliza antes de
          // o modelo remover a linha.
          readonly property bool leaving: group?.exitRequested || group?.dismissPending

          width: list.width
          height: shownRow ? 62 : 0
          visible: shownRow
          opacity: leaving ? 0 : 1
          Behavior on opacity { NumberAnimation { duration: Config.ms(220); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

          Item {
            anchors.fill: parent
            transform: Translate {
              x: conversation.leaving ? 40 : 0
              Behavior on x { NumberAnimation { duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_exit_curve } }
            }

            Rectangle {
              anchors.fill: parent
              anchors.leftMargin: 6
              anchors.rightMargin: 6
              radius: Theme.radius_s
              color: rowMouse.pressed ? Theme.basePressed : rowMouse.containsMouse ? Theme.baseHover : "transparent"
              Behavior on color { ColorAnimation { duration: Config.ms(150) } }
            }

            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.open(conversation.group)
            }

            // Avatar com o ícone do app no canto.
            Item {
              id: avatar
              x: 16
              anchors.verticalCenter: parent.verticalCenter
              width: 42
              height: 42

              readonly property var sources: [conversation.group?.avatarSource ?? "",
                conversation.head?.image ?? "", conversation.head?.iconSource ?? ""]
                .filter((source, index, list) => source && list.indexOf(source) === index)
              property int attempt: 0
              onSourcesChanged: attempt = 0

              Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Theme.surface0

                Text {
                  anchors.centerIn: parent
                  visible: avatarImage.status !== Image.Ready
                  text: (conversation.head?.summary ?? "?").charAt(0).toUpperCase()
                  color: Theme.subtext0
                  font.family: Theme.font_ui
                  font.pixelSize: 17
                  font.weight: Font.DemiBold
                }
              }

              Image {
                id: avatarImage
                anchors.fill: parent
                source: avatar.sources[avatar.attempt] ?? ""
                sourceSize: Qt.size(84, 84)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: status === Image.Ready
                onStatusChanged: if (status === Image.Error) avatar.attempt += 1

                layer.enabled: true
                layer.effect: OpacityMask {
                  maskSource: Rectangle {
                    width: avatarImage.width
                    height: avatarImage.height
                    radius: width / 2
                  }
                }
              }

              Rectangle {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: -3
                width: 20
                height: 20
                radius: 10
                color: Theme.base

                Image {
                  anchors.centerIn: parent
                  width: 14
                  height: 14
                  source: Utils.getAppIcon(conversation.head?.desktopEntry || conversation.head?.appName || "",
                    "dialog-messages")
                  sourceSize: Qt.size(28, 28)
                  asynchronous: true
                }
              }
            }

            // Nome e última mensagem.
            Column {
              anchors.left: avatar.right
              anchors.leftMargin: 12
              anchors.right: side.left
              anchors.rightMargin: 12
              anchors.verticalCenter: parent.verticalCenter
              spacing: 3

              Text {
                width: parent.width
                text: root.plain(conversation.head?.summary ?? "")
                color: Theme.text
                elide: Text.ElideRight
                font.family: Theme.font_ui
                font.pixelSize: 13
                font.weight: Font.DemiBold
              }

              Text {
                width: parent.width
                text: root.plain(conversation.head?.body ?? "")
                color: Theme.subtext0
                elide: Text.ElideRight
                font.family: Theme.font_ui
                font.pixelSize: 12
              }
            }

            // Hora e contagem; no hover, o x para dispensar.
            Item {
              id: side
              anchors.right: parent.right
              anchors.rightMargin: 16
              anchors.verticalCenter: parent.verticalCenter
              width: 48
              height: 40

              Column {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5
                opacity: rowMouse.containsMouse || dismissMouse.containsMouse ? 0 : 1
                Behavior on opacity { NumberAnimation { duration: Config.ms(150); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

                Text {
                  anchors.right: parent.right
                  text: root.stamp(conversation.head?.createdAt ?? Date.now())
                  color: (conversation.group?.notifications.length ?? 0) > 1 ? Theme.blue : Theme.overlay1
                  font.family: Theme.font_ui
                  font.pixelSize: 11
                }

                Rectangle {
                  anchors.right: parent.right
                  visible: (conversation.group?.notifications.length ?? 0) > 1
                  width: Math.max(height, countText.implicitWidth + 10)
                  height: 18
                  radius: height / 2
                  color: Theme.blue

                  Text {
                    id: countText
                    anchors.centerIn: parent
                    text: conversation.group?.notifications.length ?? 0
                    color: Theme.crust
                    font.family: Theme.font_ui
                    font.pixelSize: 10
                    font.weight: Font.Bold
                  }
                }
              }

              Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 28
                height: 28
                radius: 14
                color: dismissMouse.containsMouse ? Theme.surface1 : Theme.surface0
                opacity: rowMouse.containsMouse || dismissMouse.containsMouse ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Config.ms(150); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

                Text {
                  anchors.centerIn: parent
                  text: ""
                  color: dismissMouse.containsMouse ? Theme.red : Theme.subtext0
                  font.family: Theme.font_awesome
                  font.weight: Font.Black
                  font.pixelSize: 11
                }

                MouseArea {
                  id: dismissMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: Notifications.dismissNotificationGroup(conversation.group.notifications)
                }
              }
            }
          }
        }

        // As linhas de baixo sobem para fechar o espaço.
        displaced: Transition {
          NumberAnimation { properties: "y"; duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
        }
        add: Transition {
          NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
        }
        remove: Transition {
          ParallelAnimation {
            NumberAnimation { property: "opacity"; to: 0; duration: Config.ms(220); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
            NumberAnimation { property: "x"; to: 40; duration: Config.ms(260); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_exit_curve }
          }
        }
      }

      // Mais conversas que linhas: abre a bandeja.
      Item {
        id: more
        anchors.top: list.bottom
        width: parent.width
        height: 34
        visible: root.conversations > root.shownKeys.length

        Text {
          anchors.centerIn: parent
          text: {
            const rest = root.conversations - root.shownKeys.length
            return `+${rest} ${rest === 1 ? "conversa" : "conversas"} · ver todas`
          }
          color: moreMouse.containsMouse ? Theme.text : Theme.overlay1
          font.family: Theme.font_ui
          font.pixelSize: 12
        }

        MouseArea {
          id: moreMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Notifications.toggleTray("notifications", root.targetScreen)
        }
      }
    }
  }

  // Botão redondo do cabeçalho; `checked` acende.
  component HeaderButton: Rectangle {
    id: button

    property string glyph
    property string tip
    property bool checked: false
    signal clicked()

    width: 30
    height: 30
    radius: 15
    color: checked ? Theme.alpha(Theme.mauve, 0.25)
      : buttonMouse.containsMouse ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
    Behavior on color { ColorAnimation { duration: Config.ms(150) } }

    Text {
      anchors.centerIn: parent
      text: button.glyph
      color: button.checked ? Theme.mauve : buttonMouse.containsMouse ? Theme.text : Theme.overlay1
      font.family: Theme.font_awesome
      font.weight: Font.Black
      font.pixelSize: 12
    }

    MouseArea {
      id: buttonMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: button.clicked()
      onContainsMouseChanged: containsMouse ? TooltipManager.show(button, button.tip, root.targetScreen)
        : TooltipManager.hide(button)
    }
  }
}
