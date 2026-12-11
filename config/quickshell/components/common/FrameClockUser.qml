import qs.controllers
import QtQuick

// Liga o FrameClock enquanto `running` e repassa os pulsos: `ticked` a 60 Hz
// ou, com `halfRate`, a 30 Hz. Cuida da contagem de usuários do relógio,
// inclusive quando o item é destruído ainda rodando.
QtObject {
    id: root

    property bool running: false
    property bool halfRate: false
    signal ticked()

    property bool acquired: false

    function sync(): void {
        if (root.running && !root.acquired) {
            FrameClock.acquire()
            root.acquired = true
            // Primeiro quadro na hora, sem esperar o próximo pulso.
            root.ticked()
        } else if (!root.running && root.acquired) {
            FrameClock.release()
            root.acquired = false
        }
    }

    onRunningChanged: sync()
    Component.onCompleted: sync()
    Component.onDestruction: {
        if (root.acquired)
            FrameClock.release()
    }

    property Connections connection: Connections {
        target: FrameClock
        enabled: root.acquired
        function onTick(): void {
            if (!root.halfRate || FrameClock.frame % 2 === 0)
                root.ticked()
        }
    }
}
