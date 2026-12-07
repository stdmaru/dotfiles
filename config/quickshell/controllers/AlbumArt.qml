pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

// Capas de música (MPRIS) baixadas para um cache local.
//
// Players como o Spotify informam a capa como endereço https. Carregada
// direto por um Image, ela às vezes falha ("Conexão encerrada", na pilha de
// rede do Qt) e a imagem fica vazia até a próxima faixa, pois o Image não
// tenta de novo. Aqui o download é feito pelo curl, com novas tentativas, e
// a capa é usada a partir do arquivo local.
Singleton {
    id: root

    readonly property string cacheDir: Quickshell.shellDir + "/userdata/.cache/art"
    readonly property int maxAttempts: 4

    // endereço remoto → "file://…" já baixado
    property var ready: ({})
    // endereço remoto → tentativas que falharam
    property var attempts: ({})
    property var queue: []
    // Muda a cada capa pronta, para quem chamou resolve() reavaliar.
    property int version: 0

    // Endereço utilizável da capa: local (file://, data:) volta como veio;
    // remoto volta como arquivo do cache quando pronto, ou "" enquanto baixa
    // (ou se não deu para baixar).
    function resolve(url: string): string {
        void root.version
        if (!url)
            return ""
        if (!/^https?:\/\//i.test(url))
            return url
        const local = root.ready[url]
        if (local)
            return local
        // Sem sucesso com o curl: deixa o Image tentar direto.
        if ((root.attempts[url] ?? 0) >= root.maxAttempts)
            return url
        Qt.callLater(root.request, url)
        return ""
    }

    function request(url: string): void {
        if (root.ready[url] || root.queue.includes(url) || downloader.current === url)
            return
        if ((root.attempts[url] ?? 0) >= root.maxAttempts)
            return
        root.queue = root.queue.concat([url])
        root.next()
    }

    // Nome do arquivo: hash do endereço (cyrb53).
    function fileFor(url: string): string {
        let h1 = 0xdeadbeef, h2 = 0x41c6ce57
        for (let i = 0; i < url.length; i++) {
            const ch = url.charCodeAt(i)
            h1 = Math.imul(h1 ^ ch, 2654435761)
            h2 = Math.imul(h2 ^ ch, 1597334677)
        }
        h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909)
        h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909)
        const hash = (h2 >>> 0).toString(16).padStart(8, "0") + (h1 >>> 0).toString(16).padStart(8, "0")
        return `${root.cacheDir}/${hash}`
    }

    function next(): void {
        if (downloader.running || root.queue.length === 0)
            return
        const url = root.queue[0]
        root.queue = root.queue.slice(1)
        downloader.current = url
        downloader.file = root.fileFor(url)
        downloader.command = ["sh", "-c",
            'f="$1"; [ -s "$f" ] && exit 0; mkdir -p "$(dirname "$f")" || exit 1; '
            + 'curl -sfL --retry 2 --retry-delay 1 --max-time 15 -o "$f.part" "$2" && mv -f "$f.part" "$f"; '
            + 'status=$?; rm -f "$f.part"; exit $status',
            "sh", downloader.file, url]
        downloader.running = true
    }

    Process {
        id: downloader

        property string current: ""
        property string file: ""

        onExited: code => {
            const url = downloader.current
            downloader.current = ""
            if (code === 0) {
                const ready = Object.assign({}, root.ready)
                ready[url] = `file://${downloader.file}`
                root.ready = ready
                root.version++
            } else {
                const attempts = Object.assign({}, root.attempts)
                attempts[url] = (attempts[url] ?? 0) + 1
                root.attempts = attempts
                if (attempts[url] < root.maxAttempts) {
                    retry.url = url
                    retry.restart()
                }
            }
            root.next()
        }
    }

    Timer {
        id: retry
        property string url: ""
        interval: 3000
        onTriggered: root.request(url)
    }

    // Capas com mais de uma semana saem do cache.
    Component.onCompleted: Quickshell.execDetached(["find", root.cacheDir, "-type", "f",
                                                    "-mtime", "+7", "-delete"])
}
