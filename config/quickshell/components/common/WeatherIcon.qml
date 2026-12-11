pragma ComponentBehavior: Bound

import qs.config
import QtQuick

// Ícone de clima animado, montado em camadas: sol ou lua, nuvens e o que cai
// delas (gotas, raio, flocos) ou a névoa. `condition` segue o contrato de
// WeatherProvider: clear, partly, cloudy, overcast, drizzle, rain, storm,
// snow ou fog.
//
// Tudo anda num único relógio (`phase`, de 0 a 1 em loop); cada movimento usa
// frequências inteiras dele, então o loop não tem emenda. O relógio vem da
// hora do sistema, então todos os ícones na tela andam em sincronia; ele para
// quando o ícone não está visível ou com `animated` desligado.
Item {
  id: root

  property string condition: "cloudy"
  property bool isDay: true
  property bool animated: true
  // Com cor (alfa > 0), o ícone fica todo nela, como um glifo comum.
  property color tint: "transparent"

  readonly property bool mono: tint.a > 0
  readonly property real s: Math.min(width, height)

  readonly property color sunColor: mono ? tint : Theme.yellow
  readonly property color moonColor: mono ? tint : Theme.lavender
  readonly property color cloudColor: mono ? tint : Theme.blue
  // A nuvem de trás fica translúcida pela opacidade (veja RollingCloud).
  readonly property color backCloudColor: mono ? tint
    : condition === "overcast" ? Theme.overlay1 : Theme.blue
  readonly property real backCloudOpacity: mono || condition !== "overcast" ? 0.5 : 1
  readonly property color dropColor: mono ? tint : Theme.sky
  readonly property color boltColor: mono ? tint : Theme.yellow
  readonly property color flakeColor: mono ? tint : Theme.text
  readonly property color fogColor: mono ? tint : Theme.overlay1

  readonly property bool celestial: condition === "clear" || condition === "partly"
  readonly property bool backCloud: condition === "cloudy" || condition === "overcast"
  // Nuvem no alto, com chuva, neve ou névoa embaixo.
  readonly property bool cloudOnTop: ["drizzle", "rain", "storm", "snow", "fog"].includes(condition)
  // Gotas finas e numerosas; a garoa é mais rala e lenta. Nos ícones
  // pequenos (barra, listas) caem menos gotas, para cada uma ter espaço.
  readonly property bool smallRain: s < 40
  readonly property int dropCount: condition === "rain" ? (smallRain ? 5 : 8)
    : condition === "drizzle" ? (smallRain ? 4 : 6)
    : condition === "storm" ? (smallRain ? 3 : 5) : 0
  // Quedas por volta do relógio (10 s): ~0,8 s por gota na chuva.
  readonly property int dropSpeed: condition === "drizzle" ? 8 : condition === "storm" ? 15 : 13
  // Ordem em que as gotas caem, da esquerda para a direita: intercalada, para
  // a chuva não parecer uma onda, mas com as fases espalhadas por igual
  // (sempre há gotas no alto, no meio e embaixo, num ritmo constante).
  readonly property var dropOrders: ({
    3: [0, 2, 1],
    4: [0, 2, 1, 3],
    5: [0, 3, 1, 4, 2],
    6: [0, 3, 1, 4, 2, 5],
    8: [0, 5, 2, 7, 4, 1, 6, 3]
  })
  // Inclinação da chuva, em graus. As gotas caem ao longo do próprio eixo,
  // sem escorregar de lado. Nos ícones pequenos caem retas e alinhadas aos
  // pixels: um traço inclinado de 1 ou 2 px tremeria a cada quadro.
  readonly property real dropAngle: smallRain ? 0 : 12

  // Duração de uma volta do relógio.
  readonly property int period: 10000
  property real phase: 0

  implicitWidth: 48
  implicitHeight: 48

  // Achatado numa camada: ao esmaecer (a bandeja fechando, por exemplo), a
  // transparência vale para o ícone inteiro, sem as sobreposições das camadas
  // (gomos, nuvem sobre o sol) aparecerem mais escuras.
  layer.enabled: true
  layer.smooth: true

  // A fase sai da hora do sistema: ícones que começaram em momentos
  // diferentes (ou acabaram de aparecer) ficam em sincronia. Avança a 30
  // quadros por segundo, no relógio compartilhado (FrameClock), não a cada
  // quadro do monitor: o movimento é lento, e cada passo redesenha a janela
  // inteira que contém o ícone.
  FrameClockUser {
    running: root.animated && root.visible
    halfRate: true
    onTicked: root.phase = (Date.now() % root.period) / root.period
  }

  // Parado, cada camada fica numa pose de repouso.
  onAnimatedChanged: if (!animated) phase = 0

  function wave(frequency: real, offset: real): real {
    return Math.sin((root.phase * frequency + offset) * 2 * Math.PI)
  }

  // Posição (0..1) de algo que cai em loop, e a opacidade que o faz surgir
  // e sumir nas pontas.
  function fall(frequency: real, offset: real): real {
    return root.animated ? (root.phase * frequency + offset) % 1 : 0.25 + offset * 0.5
  }

  // Avanço dos gomos de uma nuvem (0..1, em loop).
  function roll(frequency: real, offset: real): real {
    return (root.phase * frequency + offset) % 1
  }

  function fade(progress: real): real {
    return progress < 0.15 ? progress / 0.15 : progress > 0.7 ? (1 - progress) / 0.3 : 1
  }

  // Sol ou lua
  Item {
    id: sky
    visible: root.celestial
    readonly property real size: root.s * (root.condition === "clear" ? 0.82 : 0.56)
    width: size
    height: size
    x: root.condition === "clear" ? (root.s - size) / 2 : root.s * 0.42
    y: root.condition === "clear" ? (root.s - size) / 2 : root.s * 0.04

    // Brilho atrás do sol, pulsando devagar.
    Rectangle {
      visible: root.isDay && !root.mono
      anchors.centerIn: parent
      width: parent.width * 0.78
      height: width
      radius: width / 2
      color: Theme.alpha(root.sunColor, 0.22)
      scale: 1 + 0.12 * root.wave(3, 0)
    }

    FittedGlyph {
    family: Theme.font_awesome
    weight: Font.Black
      visible: root.isDay
      anchors.fill: parent
      text: ""
      color: root.sunColor
      // Os oito raios se repetem a cada 45°, então meia volta por ciclo
      // fecha o loop sem salto.
      rotation: root.phase * 180
    }

    FittedGlyph {
    family: Theme.font_awesome
    weight: Font.Black
      visible: !root.isDay
      anchors.fill: parent
      anchors.margins: parent.width * 0.06
      text: ""
      color: root.moonColor
      rotation: -8 + 8 * root.wave(2, 0)
    }

    // Estrelas piscando em céu limpo à noite.
    Repeater {
      model: !root.isDay && root.condition === "clear" ? [[-0.02, 0.06], [0.86, 0.2], [0.74, 0.92]] : []

      delegate: Rectangle {
        required property var modelData
        required property int index
        width: root.s * 0.07
        height: width
        radius: width / 2
        x: sky.width * modelData[0]
        y: sky.height * modelData[1]
        color: root.moonColor
        opacity: 0.35 + 0.65 * (0.5 + 0.5 * root.wave(3, index / 3))
        scale: 0.8 + 0.2 * (0.5 + 0.5 * root.wave(3, index / 3))
      }
    }
  }

  // Nuvens: ficam no lugar e os gomos rolam por cima. A de trás, mais
  // longe, rola mais devagar.
  // Tamanhos e posições inteiros: a camada da nuvem translúcida arredonda a
  // textura para baixo e cortaria a borda numa caixa fracionária.
  RollingCloud {
    visible: root.backCloud
    width: Math.round(root.s * 0.6)
    height: Math.round(width * 0.62)
    x: Math.floor(root.s * 0.38)
    y: Math.round(root.s * 0.13)
    color: root.backCloudColor
    opacity: root.backCloudOpacity
    progress: root.roll(2, 0.4)
  }

  RollingCloud {
    visible: root.condition !== "clear"
    width: Math.round(root.s * (root.cloudOnTop || root.condition === "partly" ? 0.74 : 0.8))
    height: Math.round(width * 0.62)
    x: Math.round(root.cloudOnTop ? (root.s - width) / 2 : root.s * 0.02)
    // Com chuva, neve ou névoa, no alto; senão, embaixo.
    y: Math.round(root.cloudOnTop ? root.s * 0.03 : root.s * (root.condition === "partly" ? 0.4 : 0.38))
    color: root.cloudColor
    progress: root.roll(3, 0)
  }

  // Gotas: traços com a cauda esmaecida, que descem em linha reta na
  // direção em que apontam.
  Repeater {
    model: root.dropCount

    delegate: Rectangle {
      id: drop

      required property int index
      readonly property real progress: root.fall(root.dropSpeed,
        root.dropOrders[root.dropCount][index] / root.dropCount)
      readonly property real angle: root.dropAngle * Math.PI / 180
      // Caminho percorrido ao longo do eixo da gota.
      readonly property real travel: root.s * 0.3
      readonly property real distance: progress * travel
      // Ponto de partida, espalhado sob a nuvem; inclinada, a chuva deriva
      // para a esquerda, então começa um pouco mais à direita.
      readonly property real startX: root.s * (0.24 + index * 0.52 / Math.max(1, root.dropCount - 1))
        + travel * Math.sin(angle) / 2 - width / 2

      // Pequenas, traços de pixel inteiro; um traço fracionário fica
      // borrado e pisca conforme anda.
      width: root.smallRain ? Math.max(1, Math.round(root.s * 0.045)) : root.s * 0.032
      height: root.s * (root.condition === "drizzle" ? (root.smallRain ? 0.12 : 0.09)
        : (root.smallRain ? 0.21 : 0.17))
      radius: width / 2
      rotation: root.dropAngle
      antialiasing: true
      x: root.smallRain ? Math.round(startX) : startX - distance * Math.sin(angle)
      y: root.s * 0.5 + distance * Math.cos(angle)
      opacity: root.fade(progress)

      gradient: Gradient {
        GradientStop { position: 0; color: Theme.alpha(root.dropColor, root.smallRain ? 0.35 : 0.15) }
        GradientStop { position: 0.6; color: root.dropColor }
        GradientStop { position: 1; color: root.dropColor }
      }
    }
  }

  // Raio: dois clarões rápidos a cada quatro segundos.
  FittedGlyph {
    family: Theme.font_awesome
    weight: Font.Black
    visible: root.condition === "storm"
    width: root.s * 0.3
    height: root.s * 0.38
    x: (root.s - width) / 2
    y: root.s * 0.52
    text: ""
    color: root.boltColor
    readonly property real flash: (root.phase * 3) % 1
    opacity: !root.animated || flash < 0.05 || (flash > 0.09 && flash < 0.13) ? 1 : 0.4
  }

  // Flocos
  Repeater {
    model: root.condition === "snow" ? 3 : 0

    delegate: FittedGlyph {
    family: Theme.font_awesome
    weight: Font.Black
      required property int index
      readonly property real progress: root.fall(3, index / 3)
      width: root.s * 0.2
      height: width
      x: root.s * (0.16 + index * 0.25) + root.s * 0.03 * root.wave(6, index / 3)
      y: root.s * (0.6 + progress * 0.24)
      rotation: progress * 180
      opacity: root.fade(progress)
      text: ""
      color: root.flakeColor
    }
  }

  // Névoa: faixas deslizando de um lado para o outro.
  Repeater {
    model: root.condition === "fog" ? [0.56, 0.68, 0.48] : []

    delegate: Rectangle {
      required property var modelData
      required property int index
      width: root.s * modelData
      height: root.s * 0.055
      radius: height / 2
      color: root.fogColor
      opacity: 0.85 - index * 0.15
      x: (root.s - width) / 2 + root.s * 0.07 * root.wave(1, index / 3)
      y: root.s * (0.62 + index * 0.12)
    }
  }
}
