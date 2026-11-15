import qs.config
import QtQuick

// Glifo de fonte escalado para caber na caixa (largura e altura), centrado
// pelo desenho. Útil para compor ícones em camadas com proporções exatas,
// independentemente das métricas de cada glifo.
Item {
  id: root

  property string text
  property color color: Theme.text
  property string family: Theme.font_nerd
  property int weight: Font.Normal

  // Mede o desenho num tamanho de referência e escala a partir dele.
  readonly property real referenceSize: 100
  readonly property real fit: reference.tightBoundingRect.width > 0
    ? Math.min(width / reference.tightBoundingRect.width,
               height / reference.tightBoundingRect.height)
    : 0

  TextMetrics {
    id: reference
    font.family: root.family
    font.weight: root.weight
    font.pixelSize: root.referenceSize
    text: root.text
  }

  CenteredGlyph {
    anchors.fill: parent
    text: root.text
    color: root.color
    font.family: root.family
    font.weight: root.weight
    font.pixelSize: Math.max(1, root.referenceSize * root.fit)
  }
}
