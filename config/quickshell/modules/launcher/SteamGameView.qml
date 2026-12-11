pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import QtQuick
import QtQuick.Controls

// Detalhes de um jogo da Steam dentro do lançador: arte, tempo de jogo,
// download em andamento e conquistas (as obtidas primeiro).
Item {
  id: root

  // Jogo de Steam.games (atualizado a cada leitura da biblioteca).
  required property var game
  // Botão de voltar sobre a arte (desligado no painel lateral).
  property bool showBack: false
  signal back()
  signal play()
  signal library()
  signal uninstall()

  readonly property var achievements: Steam.achievementsAppId === game?.appid ? Steam.achievementItems : []
  readonly property int unlockedCount: achievements.filter(item => item.unlocked).length
  readonly property var download: game?.download ?? null
  readonly property real progress: Steam.downloadProgress(download)

  onGameChanged: {
    if (game && Steam.achievementsAppId !== game.appid)
      Steam.loadAchievements(game.appid)
  }
  Component.onCompleted: {
    if (game)
      Steam.loadAchievements(game.appid)
  }

  // Arte de fundo com o nome por cima.
  Rectangle {
    id: banner
    width: parent.width
    height: 150
    radius: Theme.radius_m
    color: Theme.surface0
    clip: true

    Image {
      anchors.fill: parent
      source: root.game?.hero || root.game?.header || ""
      // A arte vem em 1920×620; decodifica só o necessário para o quadro.
      sourceSize.height: height * 2
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      smooth: true
    }

    Rectangle {
      anchors.fill: parent
      gradient: Gradient {
        GradientStop { position: 0.3; color: "transparent" }
        GradientStop { position: 1.0; color: Theme.alpha("#000000", 0.8) }
      }
    }

    // Voltar.
    Rectangle {
      visible: root.showBack
      x: 10
      y: 10
      width: 30
      height: 30
      radius: 15
      color: backMouse.containsMouse ? Theme.alpha("#000000", 0.7) : Theme.alpha("#000000", 0.45)

      Text {
        anchors.centerIn: parent
        text: ""
        color: "#ffffff"
        font.family: Theme.font_awesome
        font.weight: Font.Black
        font.pixelSize: 12
      }

      MouseArea {
        id: backMouse
        anchors.fill: parent
        hoverEnabled: true
        onClicked: root.back()
      }
    }

    Column {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.margins: 14
      spacing: 2

      Text {
        width: parent.width
        text: root.game?.name ?? ""
        color: "#ffffff"
        font.family: Theme.font_ui
        font.pixelSize: 18
        font.weight: Font.Bold
        elide: Text.ElideRight
      }

      Text {
        width: parent.width
        text: {
          const game = root.game
          if (!game) return ""
          const parts = [Steam.formatPlaytime(game.playtime)]
          if (game.lastPlayed > 0)
            parts.push(`última vez ${Utils.formatRelativeTime(Date.now() - game.lastPlayed)}`)
          if (game.size > 0)
            parts.push(Steam.formatBytes(game.size))
          return parts.join("  ·  ")
        }
        color: "#e6e9f5"
        font.family: Theme.font_ui
        font.pixelSize: 11
        elide: Text.ElideRight
      }
    }
  }

  // Download em andamento.
  Column {
    id: downloadBox
    anchors.top: banner.bottom
    anchors.topMargin: visible ? 10 : 0
    width: parent.width
    height: visible ? implicitHeight : 0
    visible: root.download !== null
    spacing: 6

    Text {
      width: parent.width
      text: Steam.downloadText(root.download)
      color: Theme.text
      font.family: Theme.font_ui
      font.pixelSize: 12
      font.weight: Font.DemiBold
      elide: Text.ElideRight
    }

    ProgressTrack {
      width: parent.width
      value: root.progress
      paused: root.download?.status !== "running"
    }
  }

  // Ações.
  Row {
    id: actions
    // Acima da lista, para a dica dos botões não ficar coberta.
    z: 1
    anchors.top: downloadBox.bottom
    anchors.topMargin: 10
    width: parent.width
    spacing: 8

    ActionButton {
      width: (parent.width - parent.spacing * 2 - 34) / 2
      primary: true
      glyph: root.game?.installed ? "" : ""
      label: root.game?.installed ? "Jogar" : "Ver downloads"
      onClicked: root.play()
    }

    ActionButton {
      width: (parent.width - parent.spacing * 2 - 34) / 2
      glyph: ""
      label: "Abrir na Steam"
      onClicked: root.library()
    }

    // Desinstalar (a Steam pede confirmação).
    ActionButton {
      width: 34
      danger: true
      glyph: ""
      tooltip: root.download && !root.game?.installed ? "Cancelar download e desinstalar" : "Desinstalar"
      onClicked: root.uninstall()
    }
  }

  // Conquistas.
  Item {
    id: achievementsHeader
    anchors.top: actions.bottom
    anchors.topMargin: 14
    width: parent.width
    height: 34

    Text {
      id: achievementsTitle
      text: "Conquistas"
      color: Theme.text
      font.family: Theme.font_ui
      font.pixelSize: 13
      font.weight: Font.DemiBold
    }

    Text {
      anchors.right: parent.right
      anchors.baseline: achievementsTitle.baseline
      visible: root.achievements.length > 0
      text: `${root.unlockedCount} de ${root.achievements.length}`
      color: Theme.overlay1
      font.family: Theme.font_ui
      font.pixelSize: 11
    }

    ProgressTrack {
      anchors.bottom: parent.bottom
      anchors.bottomMargin: 6
      width: parent.width
      visible: root.achievements.length > 0
      value: root.achievements.length > 0 ? root.unlockedCount / root.achievements.length : 0
    }
  }

  Text {
    anchors.top: achievementsHeader.bottom
    anchors.topMargin: 20
    anchors.horizontalCenter: parent.horizontalCenter
    visible: root.achievements.length === 0
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.WordWrap
    text: Steam.achievementsLoading ? "Carregando…"
      : "Este jogo não tem conquistas, ou a Steam ainda não as baixou (abra o jogo uma vez pela Steam)."
    color: Theme.overlay1
    font.family: Theme.font_ui
    font.pixelSize: 12
  }

  ListView {
    id: achievementList
    anchors.top: achievementsHeader.bottom
    anchors.bottom: parent.bottom
    width: parent.width
    clip: true
    spacing: 2
    model: root.achievements
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

    delegate: Item {
      id: achievement
      required property int index
      required property string name
      required property string description
      required property string icon
      required property bool hidden
      required property bool unlocked
      required property real time
      // Oculta e ainda não obtida: sem spoiler.
      readonly property bool secret: hidden && !unlocked
      // Título do grupo no primeiro item de cada um (obtidas / faltando).
      readonly property bool firstOfGroup: index === 0
        || root.achievements[index - 1]?.unlocked !== unlocked
      width: achievementList.width
      height: 48 + (firstOfGroup ? 24 : 0)

      Text {
        visible: achievement.firstOfGroup
        width: parent.width
        height: 24
        verticalAlignment: Text.AlignVCenter
        text: achievement.unlocked ? "Obtidas" : "Faltando"
        color: Theme.overlay0
        font.family: Theme.font_ui
        font.pixelSize: 10
        font.weight: Font.DemiBold
        font.capitalization: Font.AllUppercase
      }

      Row {
        anchors.fill: parent
        anchors.topMargin: achievement.firstOfGroup ? 24 : 0
        anchors.leftMargin: 4
        anchors.rightMargin: 10
        spacing: 10

        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: 36
          height: 36
          radius: Theme.radius_s
          color: Theme.surface0
          clip: true

          Image {
            anchors.fill: parent
            visible: !achievement.secret
            source: achievement.icon
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            opacity: achievement.unlocked ? 1 : 0.55
          }

          Text {
            anchors.centerIn: parent
            visible: achievement.secret
            text: ""
            color: Theme.overlay0
            font.family: Theme.font_awesome
            font.weight: Font.Black
            font.pixelSize: 13
          }
        }

        Column {
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width - 36 - parent.spacing
          spacing: 1

          Text {
            width: parent.width
            text: achievement.secret ? "Conquista oculta" : achievement.name
            color: achievement.unlocked ? Theme.text : Theme.subtext0
            font.family: Theme.font_ui
            font.pixelSize: 12
            font.weight: Font.DemiBold
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            text: achievement.unlocked && achievement.time > 0
              ? `${achievement.description}  ·  ${new Date(achievement.time).toLocaleDateString(Qt.locale("pt_BR"), Locale.ShortFormat)}`
              : achievement.secret ? "Os detalhes aparecem quando você a obtiver."
              : achievement.description
            color: Theme.overlay1
            font.family: Theme.font_ui
            font.pixelSize: 11
            elide: Text.ElideRight
          }
        }
      }
    }
  }

  component ProgressTrack: Rectangle {
    property real value: 0
    property bool paused: false
    height: 4
    radius: 2
    color: Theme.surface1

    Rectangle {
      width: parent.width * Math.max(0, Math.min(1, parent.value))
      height: parent.height
      radius: parent.radius
      color: parent.paused ? Theme.overlay1 : Theme.blue
      Behavior on width { NumberAnimation { duration: Config.ms(300); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
    }
  }

  component ActionButton: Rectangle {
    id: button
    property bool primary: false
    // Ação destrutiva: vermelho ao passar o mouse.
    property bool danger: false
    property string tooltip: ""
    property string glyph: ""
    property string label: ""
    signal clicked()
    height: 34
    radius: Theme.radius_s
    color: primary ? (buttonMouse.containsMouse ? Qt.lighter(Theme.blue, 1.1) : Theme.blue)
      : danger && buttonMouse.containsMouse ? Theme.alpha(Theme.red, 0.18)
      : (buttonMouse.containsMouse ? Theme.surface1 : Theme.surface0)

    Row {
      anchors.centerIn: parent
      spacing: 8

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: button.glyph
        color: button.primary ? Theme.crust
          : button.danger && buttonMouse.containsMouse ? Theme.red : Theme.text
        font.family: Theme.font_awesome
        font.weight: Font.Black
        font.pixelSize: 11
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: button.label.length > 0
        text: button.label
        color: button.primary ? Theme.crust : Theme.text
        font.family: Theme.font_ui
        font.pixelSize: 12
        font.weight: Font.DemiBold
      }
    }

    MouseArea {
      id: buttonMouse
      anchors.fill: parent
      hoverEnabled: true
      onClicked: button.clicked()
    }

    // Dica própria: a do shell fica atrás do lançador (mesma camada).
    Rectangle {
      visible: button.tooltip.length > 0
      opacity: buttonMouse.containsMouse ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
      anchors.right: parent.right
      anchors.top: parent.bottom
      anchors.topMargin: 6
      width: tipText.implicitWidth + 16
      height: 24
      radius: Theme.radius_s
      color: Theme.surface1
      z: 10

      Text {
        id: tipText
        anchors.centerIn: parent
        text: button.tooltip
        color: Theme.text
        font.family: Theme.font_ui
        font.pixelSize: 11
      }
    }
  }
}
