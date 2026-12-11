pragma Singleton

import Quickshell
import QtQuick

// Relógio compartilhado das animações contínuas (ícones de clima, letra
// sincronizada, pulsos): 60 pulsos por segundo enquanto alguém o usa.
//
// Cada atualização dessas redesenha a janela inteira, e o que pesa é a
// entrega de cada quadro ao monitor (~1 ms de CPU no driver), não o desenho.
// Com timers próprios, fora de fase, um ícone a 30 Hz e a letra a 60 Hz
// davam até 90 quadros por segundo; aqui caem todos no mesmo quadro.
//
// Uso: `FrameClock.acquire()` ao começar e `release()` ao parar (veja
// FrameClockUser), e reagir a `tick` — `frame` par para quem anda a 30 Hz.
Singleton {
    id: root

    property int users: 0
    property int frame: 0
    property real now: Date.now()

    signal tick()

    function acquire(): void {
        root.users++
    }

    function release(): void {
        root.users = Math.max(0, root.users - 1)
    }

    Timer {
        interval: 16
        repeat: true
        running: root.users > 0
        onTriggered: {
            root.now = Date.now()
            root.frame++
            root.tick()
        }
    }
}
