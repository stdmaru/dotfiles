pragma ComponentBehavior: Bound

import qs.config
import QtQuick

// Nuvem que "rola" no lugar, como a esteira de um trator: uma base arredondada
// e gomos que nascem numa ponta, crescem no meio e afundam na outra. O
// contorno fica quase constante enquanto os gomos correm por cima.
//
// `progress` (0..1, em loop) move os gomos; quem desenha decide a velocidade.
// A caixa tem proporção de nuvem: a altura vale ~0,62 da largura.
Item {
  id: root

  property color color: Theme.blue
  property real progress: 0
  // Quantos gomos estão na esteira ao mesmo tempo.
  property int puffs: 3

  implicitWidth: 48
  implicitHeight: 30

  // Com opacidade, a nuvem é achatada numa camada antes de ficar translúcida;
  // senão os círculos sobrepostos apareceriam mais escuros.
  layer.enabled: opacity < 1
  layer.smooth: true

  Rectangle {
    id: base
    x: 0
    width: root.width
    height: root.height * 0.5
    y: root.height - height
    radius: height / 2
    color: root.color
  }

  Repeater {
    model: root.puffs

    delegate: Rectangle {
      required property int index
      // Posição do gomo na esteira, da esquerda (0) para a direita (1).
      readonly property real along: (root.progress + index / root.puffs) % 1
      // Cresce até o meio e encolhe até sumir na base nas pontas.
      readonly property real size: Math.pow(Math.sin(Math.PI * along), 0.8)
      readonly property real diameter: root.height * (0.16 + 0.72 * size)

      width: diameter
      height: diameter
      radius: diameter / 2
      color: root.color
      x: root.width * (0.1 + 0.8 * along) - diameter / 2
      // O fundo do gomo afunda na base, para o contorno não ter vãos; o
      // maior encosta no topo da caixa sem passar (a camada recortaria).
      y: root.height * 0.72 - diameter * 0.8
    }
  }
}
