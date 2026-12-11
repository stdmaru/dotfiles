pragma ComponentBehavior: Bound

import qs.components.common as Common
import qs.config
import qs.controllers
import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Controls
import QtQuick.Effects

// Letra da música tocando (controllers/Lyrics.qml), no formato "cantando
// agora": o verso anterior pequeno em cima, o atual grande no centro e o
// próximo embaixo; a cada verso o trio desliza para cima. Com sincronização
// por palavra, cada palavra se preenche enquanto é cantada; só por linha, o
// verso inteiro acende. Na introdução e nas pausas longas, três pontos
// acendem até o próximo verso. Sem sincronização, a letra rola à mão.
// Fundo: a capa do álbum desfocada, como no cartão de música.
Rectangle {
  id: root

  // Pede a letra só enquanto está à vista.
  readonly property bool active: visible && Lyrics.enabled
  onActiveChanged: active ? Lyrics.acquire() : Lyrics.release()
  Component.onCompleted: if (active) Lyrics.acquire()
  Component.onDestruction: if (active) Lyrics.release()

  // Dentro do cartão de música: sem fundo próprio (usa o do cartão).
  property bool embedded: false
  // Direto sobre o papel de parede: sem fundo, texto claro com sombra e
  // fonte maior.
  property bool onWallpaper: false
  // Versos centralizados (sobre o papel de parede).
  readonly property bool centered: onWallpaper
  readonly property color ink: onWallpaper ? Theme.wallpaperText : Theme.text
  readonly property int sideSize: onWallpaper ? 16 : 13
  readonly property int centerSize: onWallpaper ? 26 : width < 380 ? 16 : 19
  // Versos vizinhos mostrados acima e abaixo do atual.
  readonly property int context: 2
  // Altura que cabe os vizinhos, o atual em até duas linhas e os espaços.
  readonly property real idealHeight: Math.ceil(sideMetrics.height * context * 2
    + centerMetrics.height * 2 + 8 * context * 2 + 24)

  FontMetrics { id: sideMetrics; font.family: Theme.font_ui; font.pixelSize: root.sideSize; font.weight: Font.DemiBold }
  FontMetrics { id: centerMetrics; font.family: Theme.font_ui; font.pixelSize: root.centerSize; font.weight: Font.Bold }

  readonly property var player: Lyrics.player
  readonly property bool synced: Lyrics.status === "ready" && Lyrics.sync !== "plain"
  readonly property bool plain: Lyrics.status === "ready" && Lyrics.sync === "plain"

  // Posição da música. Cada leitura redesenha a janela inteira que contém a
  // letra, então só é lida a cada quadro quando algo anima com o tempo: o
  // preenchimento das palavras (letra sincronizada por palavra) e os pontos
  // de uma pausa. No resto, um timer acorda exatamente no próximo limite (o
  // fim do verso ou o início da próxima parada).
  property real time: 0
  function readTime(): void {
    if (root.player)
      root.time = root.player.position
  }
  readonly property bool playing: root.active && root.synced && (root.player?.isPlaying ?? false)
  readonly property bool continuous: Lyrics.sync === "word" || root.centerStop?.kind === "gap"

  // 60 leituras por segundo bastam para o preenchimento andar liso (a
  // cada quadro de um monitor de 144 Hz custava 2,4 vezes mais). No relógio
  // compartilhado, caem no mesmo quadro que os ícones animados.
  Common.FrameClockUser {
    running: root.playing && root.continuous
    onTicked: root.readTime()
  }

  Timer {
    id: boundaryTimer
    onTriggered: {
      root.readTime()
      root.scheduleBoundary()
    }
  }

  function scheduleBoundary(): void {
    if (!root.playing || root.continuous) {
      boundaryTimer.stop()
      return
    }
    const stop = root.centerStop
    const next = root.stops[root.stopIndex + 1]
    let target = next ? next.start : Infinity
    if (stop && stop.start > root.time)
      target = Math.min(target, stop.start)
    if (stop && stop.kind === "line" && stop.end > root.time)
      target = Math.min(target, stop.end)
    if (!isFinite(target)) {
      boundaryTimer.stop()
      return
    }
    const rate = root.player?.rate || 1
    boundaryTimer.interval = Math.max(16, Math.ceil((target - root.time) / rate * 1000) + 10)
    boundaryTimer.restart()
  }

  function resync(): void {
    root.readTime()
    root.scheduleBoundary()
  }
  onPlayingChanged: resync()
  onContinuousChanged: resync()
  onStopsChanged: resync()

  // Avançar ou voltar a música muda a posição fora do ritmo previsto.
  Connections {
    target: root.player
    enabled: root.playing
    function onPositionChanged(): void { root.resync() }
  }
  Timer {
    running: root.active && root.synced && !(root.player?.isPlaying ?? false)
    interval: 500
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      root.player?.positionChanged()
      root.readTime()
    }
  }

  // ---- Linha do tempo: versos e pausas ----

  // Paradas na ordem da música: { kind: "line", line } ou { kind: "gap" }
  // (introdução e pausas de 4 s ou mais), com início e fim.
  readonly property var stops: {
    if (!root.synced)
      return []
    const result = []
    let previousEnd = 0
    for (const line of Lyrics.lines) {
      if (line.start - previousEnd >= 4)
        result.push({ kind: "gap", start: previousEnd, end: line.start })
      result.push({ kind: "line", line, start: line.start, end: line.end })
      previousEnd = line.end
    }
    return result
  }
  readonly property int stopIndex: {
    let low = 0
    let high = root.stops.length - 1
    let found = 0
    while (low <= high) {
      const mid = (low + high) >> 1
      if (root.stops[mid].start <= root.time) {
        found = mid
        low = mid + 1
      } else {
        high = mid - 1
      }
    }
    return found
  }
  // Até `count` versos a partir de `from`, andando `step` (as pausas só
  // aparecem no centro). Sempre `count` posições; null onde não há verso.
  function linesNear(from: int, step: int, count: int): var {
    const found = []
    for (let i = from; i >= 0 && i < root.stops.length && found.length < count; i += step) {
      if (root.stops[i].kind === "line")
        found.push(root.stops[i].line)
    }
    while (found.length < count)
      found.push(null)
    return found
  }
  readonly property var centerStop: root.stops[root.stopIndex] ?? null
  // Do mais distante para o mais próximo do atual.
  readonly property var previousLines: linesNear(root.stopIndex - 1, -1, root.context).reverse()
  readonly property var nextLines: linesNear(root.stopIndex + 1, 1, root.context)

  // A cada parada nova o trio entra deslizando de baixo.
  onStopIndexChanged: {
    slide.restart()
    centerFade.restart()
  }

  radius: embedded || onWallpaper ? 0 : Theme.radius_m
  color: embedded || onWallpaper ? "transparent" : Theme.base
  clip: true

  // ---- Fundo: capa desfocada ----

  readonly property string artUrl: AlbumArt.resolve(root.player?.trackArtUrl ?? "")

  Item {
    id: backdrop
    anchors.fill: parent
    enabled: !root.embedded && !root.onWallpaper
    opacity: enabled && art.status === Image.Ready ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: Config.ms(400); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

    layer.enabled: true
    layer.effect: OpacityMask {
      maskSource: Rectangle {
        width: backdrop.width
        height: backdrop.height
        radius: root.radius
      }
    }

    // Maior que o cartão: o desfoque clareia as bordas e elas ficam de fora.
    Item {
      id: artSource
      x: -40
      y: -40
      width: parent.width + 80
      height: parent.height + 80
      visible: false
      layer.enabled: true

      Image {
        id: art
        anchors.fill: parent
        source: backdrop.enabled ? root.artUrl : ""
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(160, 160)
        asynchronous: true
      }
    }

    MultiEffect {
      x: artSource.x
      y: artSource.y
      width: artSource.width
      height: artSource.height
      source: artSource
      autoPaddingEnabled: false
      blurEnabled: true
      blur: 1
      blurMax: 64
      saturation: 0.25
    }

    // Véu para o texto ficar legível sobre qualquer capa.
    Rectangle {
      anchors.fill: parent
      color: Theme.base
      opacity: 0.68
    }
  }

  // ---- Estados sem letra ----

  Text {
    anchors.centerIn: parent
    width: parent.width - 40
    visible: Lyrics.status !== "ready"
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.WordWrap
    text: Lyrics.status === "loading" ? "Buscando a letra…"
      : Lyrics.status === "instrumental" ? "♪  Instrumental  ♪"
      : Lyrics.status === "notfound" ? "Letra não encontrada"
      : Lyrics.status === "error" ? "Não foi possível buscar a letra"
      : "Nada tocando"
    font.family: Theme.font_ui
    font.pixelSize: root.sideSize
    color: root.onWallpaper ? Theme.alpha(Theme.wallpaperSubtext, 0.7) : Theme.overlay1
  }

  // ---- Sincronizada: anterior, atual e próximo ----

  Item {
    id: stage
    anchors.fill: parent
    anchors.leftMargin: root.onWallpaper ? 0 : 18
    anchors.rightMargin: root.onWallpaper ? 0 : 18
    anchors.topMargin: 12
    anchors.bottomMargin: 12
    visible: root.synced

    // Sobre o papel de parede, a mesma sombra do relógio.
    layer.enabled: root.onWallpaper
    layer.effect: DropShadow {
      radius: 16
      samples: 25
      color: "#80000000"
      verticalOffset: 2
    }

    Column {
      id: trio
      width: parent.width
      anchors.verticalCenter: parent.verticalCenter
      spacing: 8

      transform: Translate { id: shift }
      NumberAnimation {
        id: slide
        target: shift
        property: "y"
        from: 26
        to: 0
        duration: Config.ms(420)
        easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
      }

      Repeater {
        model: root.previousLines

        // Verso vizinho, mais apagado quanto mais longe do atual. Clicar
        // leva a música até ele.
        Text {
          required property var modelData
          required property int index
          width: trio.width
          horizontalAlignment: root.centered ? Text.AlignHCenter : Text.AlignLeft
          text: modelData?.text ?? ""
          opacity: index === root.context - 1 ? 0.45 : 0.22
          elide: Text.ElideRight
          color: root.ink
          font.family: Theme.font_ui
          font.pixelSize: root.sideSize
          font.weight: Font.DemiBold

          MouseArea {
            anchors.fill: parent
            enabled: !!parent.modelData && (root.player?.canSeek ?? false)
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
              root.player.position = parent.modelData.start
              root.time = parent.modelData.start
            }
          }
        }
      }

      // Centro: o verso atual ou os pontos de uma pausa.
      Item {
        id: center
        width: parent.width
        height: Math.max(centerFlow.height, 28)

        readonly property bool gap: root.centerStop?.kind === "gap"
        readonly property var line: center.gap ? null : root.centerStop?.line ?? null
        readonly property bool singing: center.line !== null && root.time < center.line.end
        // Só por linha: o verso vira palavras com o tempo da linha, para
        // poder quebrar.
        readonly property var words: !center.line ? []
          : center.line.words ?? center.line.text.split(/ +/).map((text, index, all) => ({
              text: index < all.length - 1 ? text + " " : text,
              start: center.line.start,
              end: center.line.end
            }))
        // Palavras distribuídas em linhas; centralizado, as linhas ficam
        // equilibradas (o menor limite que mantém a mesma quantidade).
        readonly property var rows: {
          const words = center.words
          if (!words.length)
            return []
          const space = centerMetrics.advanceWidth(" ")
          const widths = words.map(word => centerMetrics.advanceWidth(word.text.replace(/\s+$/, ""))
            + (/\s$/.test(word.text) ? space : 0))
          function wrap(limit) {
            const rows = [[]]
            let x = 0
            words.forEach((word, index) => {
              if (x > 0 && x + widths[index] > limit) {
                rows.push([])
                x = 0
              }
              rows[rows.length - 1].push(word)
              x += widths[index]
            })
            return rows
          }
          let rows = wrap(center.width)
          if (root.centered && rows.length > 1) {
            const total = widths.reduce((sum, width) => sum + width, 0)
            for (let limit = total / rows.length; limit < center.width; limit += 8) {
              const balanced = wrap(limit)
              if (balanced.length === rows.length) {
                rows = balanced
                break
              }
            }
          }
          return rows
        }

        NumberAnimation on opacity {
          id: centerFade
          running: false
          from: 0.25
          to: 1
          duration: Config.ms(380)
          easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
        }

        Column {
          id: centerFlow
          width: parent.width
          visible: !center.gap

          Repeater {
            model: center.rows

            Row {
              id: wordRow
              required property var modelData
              x: root.centered ? Math.round((centerFlow.width - width) / 2) : 0

          Repeater {
            model: wordRow.modelData

            // Palavra: o texto apagado embaixo e o aceso por cima, cortado
            // na fração já cantada.
            Item {
              id: word

              required property var modelData
              readonly property string text: word.modelData.text.replace(/\s+$/, "")
              readonly property bool spaced: /\s$/.test(word.modelData.text)
              readonly property real fill: {
                if (!center.singing)
                  return 1
                if (Lyrics.sync !== "word")
                  return 1
                const span = Math.max(0.05, word.modelData.end - word.modelData.start)
                return Math.max(0, Math.min(1, (root.time - word.modelData.start) / span))
              }

              width: base.implicitWidth + (word.spaced ? spaceMetrics.advanceWidth : 0)
              height: base.implicitHeight

              Text {
                id: base
                text: word.text
                font: centerFont.font
                color: Theme.alpha(root.ink, root.onWallpaper ? 0.38 : 0.3)
              }

              Item {
                width: base.implicitWidth * word.fill
                height: base.height
                clip: true

                Text {
                  text: word.text
                  font: centerFont.font
                  // Já cantado (verso terminou, pausa curta): aceso, mas
                  // sem o brilho total.
                  color: root.onWallpaper ? (center.singing ? Theme.wallpaperText : Theme.alpha(Theme.wallpaperText, 0.75))
                    : center.singing ? Theme.textStrong : Theme.subtext0
                }
              }
            }
          }
            }
          }
        }

        // Pausa: três pontos que acendem até o próximo verso.
        Row {
          id: dots
          anchors.verticalCenter: parent.verticalCenter
          x: root.centered ? Math.round((parent.width - width) / 2) : 0
          visible: center.gap
          spacing: 10

          readonly property real progress: center.gap
            ? Math.max(0, Math.min(1, (root.time - root.centerStop.start)
                / Math.max(0.1, root.centerStop.end - root.centerStop.start)))
            : 0

          Repeater {
            model: 3

            Rectangle {
              id: dot
              required property int index
              readonly property real lit: Math.max(0, Math.min(1, dots.progress * 3 - dot.index))
              width: 9
              height: 9
              radius: 4.5
              color: root.onWallpaper ? Theme.wallpaperText : Theme.textStrong
              opacity: 0.22 + 0.78 * dot.lit
              scale: 0.8 + 0.35 * dot.lit
            }
          }
        }
      }

      Repeater {
        model: root.nextLines

        // Verso vizinho, mais apagado quanto mais longe do atual. Clicar
        // leva a música até ele.
        Text {
          required property var modelData
          required property int index
          width: trio.width
          horizontalAlignment: root.centered ? Text.AlignHCenter : Text.AlignLeft
          text: modelData?.text ?? ""
          opacity: index === 0 ? 0.6 : 0.3
          elide: Text.ElideRight
          color: root.ink
          font.family: Theme.font_ui
          font.pixelSize: root.sideSize
          font.weight: Font.DemiBold

          MouseArea {
            anchors.fill: parent
            enabled: !!parent.modelData && (root.player?.canSeek ?? false)
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
              root.player.position = parent.modelData.start
              root.time = parent.modelData.start
            }
          }
        }
      }
    }

    // Menor em cartões estreitos (bandeja), para o verso caber em duas linhas.
    Text { id: centerFont; visible: false; font.family: Theme.font_ui; font.pixelSize: root.centerSize; font.weight: Font.Bold }
    TextMetrics { id: spaceMetrics; font: centerFont.font; text: " " }

  }

  // ---- Sem sincronização: a letra inteira, rolando à mão ----

  ListView {
    anchors.fill: parent
    anchors.margins: 14
    visible: root.plain
    clip: true
    spacing: 4
    model: root.plain ? Lyrics.lines : []
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

    delegate: Text {
      required property var modelData
      width: ListView.view.width
      text: modelData.text
      wrapMode: Text.WordWrap
      color: root.ink
      font.family: Theme.font_ui
      font.pixelSize: root.sideSize
    }
  }
}
