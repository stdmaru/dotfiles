import qs.components.common
import qs.config
import QtQuick

// Um item de SystemResources: ícone, valor com largura fixa (a barra não
// treme quando o número muda) e, opcionalmente, a temperatura.
Row {
    id: stat

    property string icon
    property string iconFont: Theme.font_awesome
    property int iconSize: 15
    property string value
    property string widest
    property real temperature: NaN
    // Texto secundário no lugar da temperatura (ex.: GiB usados); vazio em
    // detailWidest, ocupa só a própria largura.
    property string detail: ""
    property string detailWidest: "99°C"

    property color textColor: Theme.barText
    property int fontSize: 14

    anchors.verticalCenter: parent.verticalCenter
    spacing: 4

    CenteredGlyph {
        anchors.verticalCenter: parent.verticalCenter
        width: 20
        height: 20
        text: stat.icon
        font.family: stat.iconFont
        font.weight: Font.Black
        font.pixelSize: stat.iconSize
        color: stat.textColor
    }

    Label {
        // Alinhado à direita: o valor fica colado na temperatura.
        width: widestMetrics.advanceWidth
        horizontalAlignment: Text.AlignRight
        font.pixelSize: stat.fontSize
        color: stat.textColor
        text: stat.value

        TextMetrics {
            id: widestMetrics
            font.family: Theme.font_display
            font.weight: Font.Bold
            font.pixelSize: stat.fontSize
            text: stat.widest
        }
    }

    Label {
        readonly property bool isTemperature: !isNaN(stat.temperature)
        visible: isTemperature || stat.detail !== ""
        width: Math.max(implicitWidth, tempMetrics.advanceWidth)
        horizontalAlignment: Text.AlignLeft
        font.pixelSize: stat.fontSize - 1
        // Apagada no normal; amarela a partir de 75°, vermelha de 90°.
        color: !isTemperature ? Theme.overlay1
            : stat.temperature >= 90 ? Theme.red
            : stat.temperature >= 75 ? Theme.yellow : Theme.overlay1
        text: isTemperature ? `${Math.round(stat.temperature)}${Config.temperature_metric}` : stat.detail

        Behavior on color { ColorAnimation { duration: Config.ui_color_ms } }

        TextMetrics {
            id: tempMetrics
            font.family: Theme.font_display
            font.weight: Font.Bold
            font.pixelSize: stat.fontSize - 1
            text: stat.detailWidest
        }
    }
}
