pragma Singleton

import Quickshell
import QtQuick

// Widgets do painel dos monitores secundários. Preferences usa o catálogo no
// esquema (lista ordenada em widgets.order) e o painel
// (modules/screen/SecondaryWidgets.qml) liga cada id ao seu componente em
// modules/screen/widgets. Para criar um widget: o arquivo em
// modules/screen/widgets, uma entrada aqui e o componente no mapa do painel.
Singleton {
    id: root

    readonly property var list: [
        { id: "clock", label: "Relógio e data", glyph: "",
          description: "Hora em destaque, a data e o clima atual." },
        { id: "media", label: "Música", glyph: "",
          description: "Capa, controles e a letra da música tocando. Some sem player ativo." },
        { id: "messages", label: "Mensagens", glyph: "\uf086",
          description: "Conversas do Discord e outros apps de mensagem, como uma caixa de entrada." },
        { id: "steam", label: "Continuar jogando", glyph: "",
          description: "Jogos recentes da Steam, com o último em destaque." },
        { id: "agenda", label: "Calendário e clima", glyph: "",
          description: "O mês e a previsão dos próximos dias." },
        { id: "system", label: "Sistema", glyph: "",
          description: "CPU, RAM, GPU, rede, processos e armazenamento." }
    ]

    readonly property var defaultOrder: ["clock", "media", "steam", "system"]

    function find(id: string): var {
        return root.list.find(widget => widget.id === id) ?? null
    }
}
