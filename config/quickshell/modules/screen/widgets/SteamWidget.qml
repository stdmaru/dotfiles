pragma ComponentBehavior: Bound

import qs.components.common as Common
import qs.config
import qs.controllers
import Qt5Compat.GraphicalEffects
import Quickshell
import QtQuick

// Continue jogando (painel dos monitores secundários): o jogo da Steam mais
// recente em destaque, com a arte, o logo, o tempo de jogo, as conquistas e o
// botão de jogar, e os três seguintes numa faixa embaixo. Um jogo aberto vira
// "Jogando agora" e o botão leva até a janela dele.
Item {
  id: root

  // Painel à mostra: relê a biblioteca, para o último jogo jogado subir.
  property bool shown: true
  onShownChanged: if (shown) Steam.refresh()

  // Como na Steam: downloads primeiro, depois pelo mais recente entre jogar
  // e instalar (um jogo recém-instalado vem à frente, mesmo nunca jogado).
  function recency(game: var): real {
    return Math.max(game.lastPlayed, game.installedAt ?? 0)
  }

  // Última sessão, ou "nunca jogado".
  function lastSession(game: var): string {
    return (game?.lastPlayed ?? 0) > 0 ? root.since(game.lastPlayed) : "nunca jogado"
  }

  readonly property var recent: Steam.games
    .filter(game => game.installed && root.recency(game) > 0 || game.download)
    .sort((a, b) => (b.download ? 1 : 0) - (a.download ? 1 : 0) || root.recency(b) - root.recency(a))
    .slice(0, 4)
  readonly property var featured: recent[0] ?? null
  readonly property var others: recent.slice(1)

  // appid → endereço da janela aberta do jogo (também dentro do gamescope).
  readonly property var running: Steam.runningGames

  function play(game: var): void {
    const address = root.running[game.appid]
    if (address)
      Steam.focusWindow(address)
    else
      Steam.launch(game.appid)
  }

  // "há 2 dias", "ontem", "há 3 semanas"...
  function since(time: real): string {
    const minutes = Math.max(0, (Date.now() - time) / 60000)
    if (minutes < 60)
      return "agora há pouco"
    if (minutes < 1440)
      return `há ${Math.floor(minutes / 60)} h`
    const days = Math.floor(minutes / 1440)
    if (days === 1)
      return "ontem"
    if (days < 7)
      return `há ${days} dias`
    if (days < 30)
      return days < 14 ? "há 1 semana" : `há ${Math.floor(days / 7)} semanas`
    const months = Math.floor(days / 30)
    return months < 12 ? (months === 1 ? "há 1 mês" : `há ${months} meses`) : "há mais de um ano"
  }

  function hours(minutes: int): string {
    if (minutes < 60)
      return `${minutes} min`
    const value = minutes / 60
    return value < 10 ? `${value.toLocaleString(Qt.locale("pt_BR"), "f", 1)} h` : `${Math.round(value)} h`
  }

  readonly property bool available: Steam.enabled && featured !== null

  visible: available
  height: column.height

  Column {
    id: column
    width: parent.width
    spacing: 10

    // ---- Destaque ----

    Item {
      id: featuredBox

      readonly property var game: root.featured
      readonly property bool isRunning: game ? root.running[game.appid] !== undefined : false
      readonly property real progress: game?.download ? Steam.downloadProgress(game.download) : -1

      width: parent.width
      height: 220

      layer.enabled: true
      layer.effect: DropShadow {
        radius: 24
        samples: 33
        verticalOffset: 6
        color: "#80000000"
      }

      Item {
        id: heroClip
        anchors.fill: parent

        layer.enabled: true
        layer.effect: OpacityMask {
          maskSource: Rectangle {
            width: heroClip.width
            height: heroClip.height
            radius: Theme.radius_m
          }
        }

        Rectangle {
          anchors.fill: parent
          color: Theme.crust
        }

        Image {
          id: heroImage
          anchors.fill: parent
          source: featuredBox.game?.hero || featuredBox.game?.header || ""
          fillMode: Image.PreserveAspectCrop
          sourceSize.width: 1240
          asynchronous: true
          opacity: status === Image.Ready ? 1 : 0
          scale: featuredMouse.containsMouse ? 1.04 : 1
          Behavior on opacity { NumberAnimation { duration: Config.ms(400); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
          Behavior on scale { NumberAnimation { duration: Config.ms(600); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
        }

        // Escurece à esquerda e embaixo, onde ficam o logo e os detalhes.
        Rectangle {
          anchors.fill: parent
          gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.alpha(Theme.crust, 0.88) }
            GradientStop { position: 0.55; color: Theme.alpha(Theme.crust, 0.35) }
            GradientStop { position: 1; color: Theme.alpha(Theme.crust, 0) }
          }
        }

        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: parent.height * 0.6
          gradient: Gradient {
            GradientStop { position: 0; color: Theme.alpha(Theme.crust, 0) }
            GradientStop { position: 1; color: Theme.alpha(Theme.crust, 0.75) }
          }
        }

        // Download em andamento: barra no pé do cartão.
        Rectangle {
          visible: featuredBox.progress >= 0
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: 4
          color: Theme.alpha(Theme.text, 0.15)

          Rectangle {
            width: parent.width * Math.max(0, featuredBox.progress)
            height: parent.height
            color: Theme.blue
            Behavior on width { NumberAnimation { duration: Config.ms(600); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
          }
        }
      }

      // Clique no cartão: página do jogo na Steam.
      MouseArea {
        id: featuredMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: if (featuredBox.game) Steam.showInLibrary(featuredBox.game.appid)
      }

      // Selo do canto: continue jogando, jogando agora ou download.
      Rectangle {
        x: 18
        y: 16
        width: badgeRow.implicitWidth + 18
        height: 22
        radius: height / 2
        color: Theme.alpha(Theme.crust, 0.6)
        border.width: 1
        border.color: Theme.alpha(Theme.text, 0.1)

        Row {
          id: badgeRow
          anchors.centerIn: parent
          spacing: 7

          Rectangle {
            id: badgeDot
            anchors.verticalCenter: parent.verticalCenter
            visible: featuredBox.isRunning
            width: 6
            height: 6
            radius: 3
            color: Theme.green

            // Pulsa a 30 quadros por segundo no relógio compartilhado: uma
            // animação comum andaria a cada quadro do monitor (144 Hz) e
            // redesenharia o painel inteiro.
            Common.FrameClockUser {
              running: badgeDot.visible && root.shown
              halfRate: true
              onRunningChanged: if (!running) badgeDot.opacity = 1
              onTicked: badgeDot.opacity = 0.65 + 0.35 * Math.cos(Date.now() / 1800 * 2 * Math.PI)
            }
          }

          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: featuredBox.isRunning ? "JOGANDO AGORA"
              : featuredBox.game?.download ? "DOWNLOAD"
              : (featuredBox.game?.lastPlayed ?? 0) > 0 ? "CONTINUAR JOGANDO"
              : "COMEÇAR A JOGAR"
            color: featuredBox.isRunning ? Theme.green : Theme.subtext0
            font.family: Theme.font_ui
            font.pixelSize: 9
            font.weight: Font.Bold
            font.letterSpacing: 1.2
          }
        }
      }

      // Abre a biblioteca da Steam.
      Rectangle {
        anchors.right: parent.right
        anchors.rightMargin: 18
        y: 16
        width: steamRow.implicitWidth + 20
        height: 26
        radius: height / 2
        color: Theme.alpha(Theme.crust, steamMouse.pressed ? 0.85 : steamMouse.containsMouse ? 0.75 : 0.6)
        border.width: 1
        border.color: Theme.alpha(Theme.text, steamMouse.containsMouse ? 0.22 : 0.1)
        Behavior on color { ColorAnimation { duration: Config.ms(150) } }

        Row {
          id: steamRow
          anchors.centerIn: parent
          spacing: 7

          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "\uf1b6"
            color: Theme.wallpaperText
            font.family: Theme.font_brands
            font.pixelSize: 13
          }

          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "Abrir Steam"
            color: Theme.wallpaperText
            font.family: Theme.font_ui
            font.pixelSize: 11
            font.weight: Font.DemiBold
          }
        }

        MouseArea {
          id: steamMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Steam.openLibrary()
        }
      }

      // Logo (ou o nome, sem logo) e detalhes.
      Column {
        id: details
        x: 22
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 20
        width: parent.width - x - playButton.width - 40
        spacing: 10

        Item {
          width: Math.min(parent.width, 300)
          height: 96

          Image {
            id: logo
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            width: parent.width
            height: parent.height
            source: featuredBox.game?.logo ?? ""
            fillMode: Image.PreserveAspectFit
            horizontalAlignment: Image.AlignLeft
            verticalAlignment: Image.AlignBottom
            // Decodifica já no tamanho da caixa: o logo (640×360) cabe pela
            // altura e reduzir ~3× na GPU deixa a borda serrilhada. Nada de
            // mipmap nem layer.smooth: já em 1:1, os dois só borram o logo.
            sourceSize: Qt.size(width, height)
            asynchronous: true
            visible: status === Image.Ready

            layer.enabled: true
            layer.effect: DropShadow {
              radius: 12
              samples: 17
              color: "#90000000"
            }
          }

          Text {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            width: details.width
            visible: logo.status !== Image.Ready
            text: featuredBox.game?.name ?? ""
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: Theme.wallpaperText
            font.family: Theme.font_display
            font.pixelSize: 26
          }
        }

        Row {
          spacing: 14

          Meta {
            visible: !featuredBox.game?.download
            glyph: ""
            text: featuredBox.isRunning ? "aberto agora"
              : root.lastSession(featuredBox.game)
          }

          Meta {
            visible: !featuredBox.game?.download && (featuredBox.game?.playtime ?? 0) > 0
            glyph: ""
            text: root.hours(featuredBox.game?.playtime ?? 0)
          }

          Meta {
            visible: featuredBox.game?.download !== null && featuredBox.game?.download !== undefined
            glyph: ""
            text: Steam.downloadText(featuredBox.game?.download ?? null)
          }

          // Conquistas: contagem e uma barrinha de progresso.
          Row {
            readonly property var summary: featuredBox.game?.achievements ?? null
            visible: summary !== null && summary.total > 0 && !featuredBox.game?.download
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: ""
              color: Theme.yellow
              font.family: Theme.font_awesome
              font.pixelSize: 11
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: `${parent.summary?.unlocked ?? 0}/${parent.summary?.total ?? 0}`
              color: Theme.wallpaperSubtext
              font.family: Theme.font_ui
              font.pixelSize: 12
              font.weight: Font.DemiBold
            }

            Rectangle {
              anchors.verticalCenter: parent.verticalCenter
              width: 48
              height: 4
              radius: 2
              color: Theme.alpha(Theme.text, 0.18)

              Rectangle {
                width: Math.max(height, parent.width * (parent.parent.summary?.unlocked ?? 0)
                  / Math.max(1, parent.parent.summary?.total ?? 1))
                height: parent.height
                radius: parent.radius
                color: Theme.yellow
              }
            }
          }
        }
      }

      // Jogar (ou ir até a janela do jogo aberto).
      Rectangle {
        id: playButton
        visible: !featuredBox.game?.download
        anchors.right: parent.right
        anchors.rightMargin: 20
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 20
        width: playRow.implicitWidth + 36
        height: 40
        radius: height / 2
        color: featuredBox.isRunning ? Theme.alpha(Theme.text, playMouse.containsMouse ? 0.22 : 0.14)
          : playMouse.pressed ? Qt.darker(Theme.green, 1.15)
          : playMouse.containsMouse ? Qt.lighter(Theme.green, 1.08) : Theme.green
        scale: playMouse.pressed ? 0.96 : 1
        Behavior on color { ColorAnimation { duration: Config.ms(150) } }
        Behavior on scale { NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

        Row {
          id: playRow
          anchors.centerIn: parent
          spacing: 9

          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: featuredBox.isRunning ? "" : ""
            color: featuredBox.isRunning ? Theme.wallpaperText : Theme.crust
            font.family: Theme.font_awesome
            font.pixelSize: 13
          }

          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: featuredBox.isRunning ? "Ir para o jogo" : "Jogar"
            color: featuredBox.isRunning ? Theme.wallpaperText : Theme.crust
            font.family: Theme.font_ui
            font.pixelSize: 14
            font.weight: Font.Bold
          }
        }

        MouseArea {
          id: playMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.play(featuredBox.game)
        }
      }
    }

    // ---- Recentes ----

    Row {
      id: recentRow
      visible: root.others.length > 0
      width: parent.width
      spacing: 10

      readonly property real tileWidth: (width - spacing * 2) / 3

      Repeater {
        model: root.others

        delegate: RecentTile {}
      }
    }
  }

  component Meta: Row {
    id: meta

    property string glyph
    property string text

    anchors.verticalCenter: parent?.verticalCenter
    spacing: 6

    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: meta.glyph
      color: Theme.wallpaperSubtext
      opacity: 0.8
      font.family: Theme.font_awesome
      font.pixelSize: 11
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: meta.text
      color: Theme.wallpaperSubtext
      font.family: Theme.font_ui
      font.pixelSize: 12
      font.weight: Font.DemiBold
    }
  }

  // Um jogo recente: a capa horizontal da Steam e, embaixo, quando foi
  // jogado. Clicar joga (ou vai até a janela, se aberto).
  component RecentTile: Item {
    id: tile

    required property var modelData
    readonly property bool isRunning: root.running[modelData.appid] !== undefined

    width: recentRow.tileWidth
    height: art.height + 26

    Item {
      id: art
      width: parent.width
      height: Math.round(width * 215 / 460)

      layer.enabled: true
      layer.effect: DropShadow {
        radius: 14
        samples: 21
        verticalOffset: 3
        color: "#70000000"
      }

      Item {
        id: artClip
        anchors.fill: parent

        layer.enabled: true
        layer.effect: OpacityMask {
          maskSource: Rectangle {
            width: artClip.width
            height: artClip.height
            radius: Theme.radius_s
          }
        }

        Rectangle {
          anchors.fill: parent
          color: Theme.crust
        }

        Image {
          anchors.fill: parent
          source: tile.modelData.header || tile.modelData.hero || ""
          fillMode: Image.PreserveAspectCrop
          sourceSize.width: 460
          asynchronous: true
          opacity: status === Image.Ready ? 1 : 0
          scale: tileMouse.containsMouse ? 1.06 : 1
          Behavior on opacity { NumberAnimation { duration: Config.ms(400); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
          Behavior on scale { NumberAnimation { duration: Config.ms(500); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
        }

        // Hover: véu e o botão de jogar no centro.
        Rectangle {
          anchors.fill: parent
          color: Theme.alpha(Theme.crust, tileMouse.containsMouse ? 0.45 : 0)
          Behavior on color { ColorAnimation { duration: Config.ms(200) } }
        }

        Rectangle {
          anchors.centerIn: parent
          width: 40
          height: 40
          radius: 20
          color: tile.isRunning ? Theme.alpha(Theme.text, 0.25) : Theme.green
          opacity: tileMouse.containsMouse ? 1 : 0
          scale: tileMouse.containsMouse ? 1 : 0.7
          Behavior on opacity { NumberAnimation { duration: Config.ms(180); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
          Behavior on scale { NumberAnimation { duration: Config.ms(220); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_pop_curve } }

          Text {
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: tile.isRunning ? 0 : 2
            text: tile.isRunning ? "" : ""
            color: tile.isRunning ? Theme.wallpaperText : Theme.crust
            font.family: Theme.font_awesome
            font.pixelSize: 14
          }
        }

        // Jogo aberto: ponto verde no canto.
        Rectangle {
          visible: tile.isRunning
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: 8
          width: 8
          height: 8
          radius: 4
          color: Theme.green
          border.width: 1.5
          border.color: Theme.crust
        }

        // Download em andamento.
        Rectangle {
          readonly property real progress: Steam.downloadProgress(tile.modelData.download)
          visible: progress >= 0
          anchors.bottom: parent.bottom
          width: parent.width
          height: 3
          color: Theme.alpha(Theme.text, 0.15)

          Rectangle {
            width: parent.width * Math.max(0, parent.progress)
            height: parent.height
            color: Theme.blue
          }
        }
      }
    }

    Text {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: art.bottom
      anchors.topMargin: 8
      elide: Text.ElideRight
      textFormat: Text.StyledText
      text: {
        const game = tile.modelData
        const when = tile.isRunning ? `<font color="${Theme.green}">jogando agora</font>`
          : game.download ? Steam.downloadText(game.download).split(" · ")[0]
          : root.lastSession(game)
        return game.playtime > 0 ? `${when} · ${root.hours(game.playtime)}` : when
      }
      color: Theme.wallpaperText
      font.family: Theme.font_ui
      font.pixelSize: 11
      font.weight: Font.DemiBold

      // Legível sobre partes claras do papel de parede.
      layer.enabled: true
      layer.effect: DropShadow {
        radius: 8
        samples: 17
        spread: 0.2
        color: "#c0000000"
      }
    }

    MouseArea {
      id: tileMouse
      anchors.fill: art
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.play(tile.modelData)
    }
  }
}
