pragma ComponentBehavior: Bound

import qs.components.common
import qs.config
import qs.controllers
import qs.modules.notifications
import Qt5Compat.GraphicalEffects
import Quickshell.Hyprland
import QtQuick

// Música tocando, desenhada direto sobre o papel de parede (painel dos
// monitores secundários), sem cartão e centralizada: capa com título e
// artista ao lado, uma barra fina, os controles e a letra logo abaixo. O
// microfone mostra/oculta a letra.
Item {
  id: root

  readonly property var player: Lyrics.player
  readonly property bool lyricsOn: Lyrics.enabled && Preferences.behavior.lyricsVisible
  readonly property bool hasLyrics: lyricsOn && Lyrics.status === "ready"

  // Traz a janela do player: restaura se minimizada e foca; sem janela
  // conhecida, pede ao próprio player (MPRIS raise).
  function openPlayer(): void {
    const player = root.player
    if (!player)
      return
    const names = [player.desktopEntry, player.identity].filter(name => !!name).map(name => name.toLowerCase())
    const window = Hyprland.toplevels.values.find(toplevel => {
      const windowClass = (toplevel.lastIpcObject?.class ?? toplevel.wayland?.appId ?? "").toLowerCase()
      return windowClass && names.some(name => windowClass === name || windowClass.includes(name))
    })
    if (window) {
      if (Hypr.isMinimized(window.address))
        Hypr.restoreWindow(window.address)
      else
        Hypr.focusWindow(window.address)
    } else if (player.canRaise) {
      player.raise()
    }
  }

  function formatTime(seconds): string {
    const total = Math.max(0, Math.floor(seconds ?? 0))
    return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`
  }

  height: header.height + (hasLyrics ? lyrics.height + 14 : 0)
  Behavior on height { NumberAnimation { duration: Config.ms(360); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

  // ---- Capa, faixa e controles ----

  Column {
    id: header
    width: parent.width
    spacing: 0

    // Capa à esquerda, título e artista à direita; o par fica no centro.
    Row {
      id: trackRow
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: 14

      Item {
        id: cover
        width: 84
        height: 84

        // Capa e título abrem o player (a área cobre a linha toda).
        MouseArea {
          id: trackArea
          y: Math.round((parent.height - trackRow.height) / 2)
          width: trackRow.width
          height: trackRow.height
          z: 10
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.openPlayer()
        }

        Rectangle {
          id: coverShadowSource
          anchors.fill: parent
          radius: Theme.radius_s
          color: "#000000"
          visible: false
        }
        DropShadow {
          anchors.fill: parent
          source: coverShadowSource
          radius: 16
          samples: 25
          verticalOffset: 4
          color: "#90000000"
        }

        Rectangle {
          anchors.fill: parent
          radius: Theme.radius_s
          color: Theme.alpha(Theme.base, 0.6)

          Text {
            anchors.centerIn: parent
            text: ""
            font.family: Theme.font_nerd
            font.pixelSize: 24
            color: Theme.overlay1
            visible: art.status !== Image.Ready
          }
        }

        Image {
          id: art
          anchors.fill: parent
          source: AlbumArt.resolve(root.player?.trackArtUrl ?? "")
          fillMode: Image.PreserveAspectCrop
          sourceSize: Qt.size(168, 168)
          asynchronous: true
          opacity: status === Image.Ready ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: Config.ms(300); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
          layer.enabled: true
          layer.effect: OpacityMask {
            maskSource: Rectangle {
              width: art.width
              height: art.height
              radius: Theme.radius_s
            }
          }
        }
      }

      Column {
        id: trackText
        anchors.verticalCenter: parent.verticalCenter
        readonly property real maxWidth: header.width - 84 - trackRow.spacing
        width: Math.min(maxWidth, Math.max(titleText.implicitWidth, subtitleText.implicitWidth))
        spacing: 2

        layer.enabled: true
        layer.effect: DropShadow {
          radius: 14
          samples: 21
          color: "#80000000"
          verticalOffset: 2
        }

        Text {
          id: titleText
          width: parent.width
          elide: Text.ElideRight
          text: root.player?.trackTitle || "Nada tocando"
          color: Theme.wallpaperText
          font.family: Theme.font_display
          font.pixelSize: 22
          font.weight: Font.DemiBold
          font.underline: trackArea.containsMouse
        }

        Text {
          id: subtitleText
          width: parent.width
          elide: Text.ElideRight
          text: [root.player?.trackArtist, root.player?.trackAlbum].filter(part => !!part).join("  ·  ")
          color: Theme.alpha(Theme.wallpaperSubtext, 0.85)
          font.family: Theme.font_ui
          font.pixelSize: 14
        }
      }
    }

    Item { width: 1; height: 14 }

    // Barra e controles, com a mesma sombra do relógio.
    Column {
      id: info
      width: parent.width
      spacing: 2

      layer.enabled: true
      layer.effect: DropShadow {
        radius: 14
        samples: 21
        color: "#80000000"
        verticalOffset: 2
      }


      // Barra fina; clicar ou arrastar leva a música até o ponto.
      Item {
        id: progressRow
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width, 400)
        height: 14

        Text {
          id: elapsed
          anchors.verticalCenter: parent.verticalCenter
          text: root.formatTime(root.player?.position)
          color: Theme.alpha(Theme.wallpaperSubtext, 0.8)
          font.family: Theme.font_ui
          font.pixelSize: 11
        }

        Item {
          id: track
          anchors.left: elapsed.right
          anchors.leftMargin: 10
          anchors.right: total.left
          anchors.rightMargin: 10
          anchors.verticalCenter: parent.verticalCenter
          height: 14

          readonly property real progress: root.player && root.player.length > 0
            ? Math.min(1, root.player.position / root.player.length) : 0

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: seekArea.containsMouse ? 5 : 3
            radius: height / 2
            color: Theme.alpha(Theme.wallpaperText, 0.25)
            Behavior on height { NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

            Rectangle {
              width: parent.width * track.progress
              height: parent.height
              radius: parent.radius
              color: Theme.wallpaperText
            }
          }

          MouseArea {
            id: seekArea
            anchors.fill: parent
            hoverEnabled: true
            enabled: !!root.player?.canSeek
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            function seek(x: real): void {
              root.player.position = Math.max(0, Math.min(1, x / width)) * root.player.length
            }
            onPressed: mouse => seek(mouse.x)
            onPositionChanged: mouse => { if (pressed) seek(mouse.x) }
          }
        }

        Text {
          id: total
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: root.formatTime(root.player?.length)
          color: Theme.alpha(Theme.wallpaperSubtext, 0.8)
          font.family: Theme.font_ui
          font.pixelSize: 11
        }
      }

      Item { width: 1; height: 8 }

      // Anterior, tocar/pausar e próxima no centro; a letra na ponta direita,
      // alinhada com o fim da barra.
      Item {
        anchors.horizontalCenter: parent.horizontalCenter
        width: progressRow.width
        height: 48

        Row {
          anchors.centerIn: parent
          spacing: 22

          GlyphButton {
            anchors.verticalCenter: parent.verticalCenter
            glyph: ""
            size: 22
            enabled: !!root.player?.canGoPrevious
            onClicked: root.player.previous()
          }

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 46
            height: 46
            radius: 23
            color: Theme.wallpaperText
            opacity: root.player?.canTogglePlaying ? 1 : 0.4
            scale: playArea.pressed ? 0.9 : playArea.containsMouse ? 1.08 : 1
            Behavior on scale { NumberAnimation { duration: Config.ms(140); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

            CenteredGlyph {
              anchors.fill: parent
              text: root.player?.isPlaying ? "" : ""
              offsetX: root.player?.isPlaying ? 0 : 2
              font.family: Theme.font_nerd
              font.pixelSize: 20
              color: "#1e1e2e"
            }

            MouseArea {
              id: playArea
              anchors.fill: parent
              enabled: !!root.player?.canTogglePlaying
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.player.togglePlaying()
            }
          }

          GlyphButton {
            anchors.verticalCenter: parent.verticalCenter
            glyph: ""
            size: 22
            enabled: !!root.player?.canGoNext
            onClicked: root.player.next()
          }
        }

        // Letra: aceso quando à mostra; esmaecido se não há letra.
        GlyphButton {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          visible: Lyrics.enabled
          glyph: ""
          size: 16
          active: root.lyricsOn
          dimmed: root.lyricsOn && Lyrics.status !== "ready" && Lyrics.status !== "loading"
          onClicked: Preferences.behavior.lyricsVisible = !Preferences.behavior.lyricsVisible
        }
      }
    }
  }

  // ---- Letra ----

  LyricsView {
    id: lyrics
    y: header.height + 14
    width: parent.width
    height: Lyrics.sync === "plain" ? 240 : idealHeight
    // Visível mesmo antes de chegar a letra, para pedi-la; só aparece pronta.
    visible: root.lyricsOn && !!root.player
    opacity: root.hasLyrics ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Config.ms(300); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
    onWallpaper: true
  }

  Timer {
    interval: 1000
    repeat: true
    // O MPRIS não notifica a posição continuamente.
    running: root.visible && !!root.player?.isPlaying
    onTriggered: root.player?.positionChanged()
  }

  // Ícone solto com sombra, que cresce ao passar o mouse.
  component GlyphButton: Item {
    id: button

    property string glyph: ""
    property int size: 18
    property bool active: false
    property bool dimmed: false
    signal clicked()

    width: size + 14
    height: size + 14
    opacity: !enabled ? 0.35 : dimmed ? 0.5 : 1

    Rectangle {
      anchors.fill: parent
      radius: width / 2
      color: button.active ? Theme.alpha(Theme.wallpaperText, 0.22)
        : buttonArea.containsMouse ? Theme.alpha(Theme.wallpaperText, 0.12) : "transparent"
      Behavior on color { ColorAnimation { duration: Config.ms(140) } }
    }

    CenteredGlyph {
      anchors.fill: parent
      text: button.glyph
      font.family: Theme.font_nerd
      font.pixelSize: button.size
      color: Theme.wallpaperText
      scale: buttonArea.pressed ? 0.88 : 1
      Behavior on scale { NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }
    }

    MouseArea {
      id: buttonArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: button.clicked()
    }
  }
}
