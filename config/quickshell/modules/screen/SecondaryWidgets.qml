pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.modules.screen.widgets
import Quickshell
import Quickshell.Hyprland
import QtQuick

// Painel dos monitores secundários: os widgets escolhidos nas preferências
// (Widgets → widgets.order), de cima para baixo, sobre o papel de parede.
// Fica na camada da área de trabalho (atrás das janelas) e se recolhe
// assim que a workspace ganha uma janela.
//
// Cada widget é um arquivo em modules/screen/widgets, ligado ao seu id de
// WidgetCatalog pelo mapa `components` abaixo. Um widget pode expor
// `available` (falso = não ocupa espaço, ex.: música sem player) e
// `entryShift` (deslocamento da entrada; o padrão sobe de baixo).
Item {
  id: root

  required property ShellScreen targetScreen
  // Preferência do painel (botão na barra dos secundários); desligado, o
  // painel se recolhe como quando a workspace ganha uma janela.
  property bool allowed: true

  readonly property var hyprMonitor: Hyprland.monitors.values.find(m => m.name === targetScreen?.name) ?? null
  readonly property int workspaceId: hyprMonitor?.activeWorkspace?.id ?? -1
  // Workspace vazia (minimizadas não contam): o painel aparece.
  readonly property bool empty: !Hyprland.toplevels.values.some(toplevel =>
    toplevel.workspace?.id === root.workspaceId && !Hypr.isMinimized(toplevel.address))
  readonly property bool shown: allowed && empty && !Session.locked

  // 0 = recolhido, 1 = à mostra. Cada bloco entra um pouco depois do anterior.
  property real reveal: shown ? 1 : 0
  Behavior on reveal {
    NumberAnimation {
      duration: root.shown ? 700 : 320
      easing.type: Easing.BezierSpline; easing.bezierCurve: root.shown ? Config.motion_standard_curve : Config.motion_exit_curve
    }
  }
  function stage(index: int): real {
    const delay = index * 0.08
    return Math.max(0, Math.min(1, (root.reveal - delay) / (1 - delay * 2)))
  }

  readonly property var components: ({
    clock: clockWidget,
    media: mediaWidget,
    messages: messagesWidget,
    steam: steamWidget,
    agenda: agendaWidget,
    system: systemWidget
  })

  visible: reveal > 0.001

  Column {
    id: column

    readonly property real topOffset: Config.bar_bottom + Math.round(root.height * 0.06)
    // Widgets demais para a tela: a coluna encolhe por inteiro (a partir do
    // topo) em vez de passar da borda de baixo.
    readonly property real available: root.height - topOffset - 32
    readonly property real fit: height > 0 ? Math.min(1, available / height) : 1

    width: Math.min(620, root.width - 96)
    anchors.horizontalCenter: parent.horizontalCenter
    y: topOffset
    spacing: 14
    transformOrigin: Item.Top
    scale: fit
    Behavior on scale { NumberAnimation { duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

    Repeater {
      model: Config.secondary_widget_order.filter(id => root.components[id] !== undefined)

      delegate: Item {
        id: slot

        required property string modelData
        required property int index

        readonly property real stageValue: root.stage(index)
        readonly property bool available: loader.item?.available ?? true

        width: column.width
        height: available ? loader.height : 0
        // Só o próprio slot some: o widget nunca fica invisível por herança,
        // então `available` dele continua valendo.
        visible: available && loader.status === Loader.Ready
        opacity: stageValue

        // Cada widget vira uma textura só, refeita apenas quando ele muda. O
        // Qt redesenha a janela inteira a cada quadro, e o custo (no driver)
        // cresce com os comandos de desenho da cena toda: sem as camadas, um
        // ícone animado reenviava a cada quadro também a lista de processos,
        // os gráficos e as artes do Steam. Renderizada já no tamanho final da
        // coluna (que encolhe para caber), o texto continua nítido.
        layer.enabled: true
        layer.smooth: true
        layer.textureSize: Qt.size(Math.ceil(width * column.fit), Math.ceil(height * column.fit))
        transform: Translate { y: (1 - slot.stageValue) * (loader.item?.entryShift ?? 28) }

        Loader {
          id: loader
          width: parent.width
          sourceComponent: root.components[slot.modelData]
        }
      }
    }
  }

  Component {
    id: clockWidget
    ClockWidget {
      shown: root.shown
      targetScreen: root.targetScreen
    }
  }

  Component {
    id: mediaWidget
    MediaWidget {}
  }

  Component {
    id: messagesWidget
    MessagesWidget {
      targetScreen: root.targetScreen
    }
  }

  Component {
    id: steamWidget
    SteamWidget {
      shown: root.shown
    }
  }

  Component {
    id: agendaWidget
    AgendaWidget {
      targetScreen: root.targetScreen
    }
  }

  Component {
    id: systemWidget
    SystemWidget {
      shown: root.shown
    }
  }
}
