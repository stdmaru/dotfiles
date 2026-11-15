import QtQuick

// Ícone de fonte centralizado pelo desenho, não pela caixa da linha: a
// altura de linha das fontes de ícone (ascendente/descendente) desloca o
// glifo, e cada glifo tem margens próprias. `offsetX`/`offsetY` ajustam o
// centro ótico (o triângulo de "play", por exemplo, pede um leve deslocamento
// para a direita).
Item {
  id: root

  property alias text: label.text
  property alias font: label.font
  property alias color: label.color
  property real offsetX: 0
  property real offsetY: 0

  implicitWidth: metrics.tightBoundingRect.width
  implicitHeight: metrics.tightBoundingRect.height

  TextMetrics {
    id: metrics
    font: label.font
    text: label.text
  }

  Text {
    id: label
    x: Math.round((root.width - metrics.tightBoundingRect.width) / 2
      - metrics.tightBoundingRect.x + root.offsetX)
    y: Math.round((root.height - metrics.tightBoundingRect.height) / 2
      - metrics.tightBoundingRect.y - label.baselineOffset + root.offsetY)
  }
}
