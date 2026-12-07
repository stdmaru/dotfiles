pragma Singleton

import qs.config
import Quickshell
import Quickshell.Services.Mpris
import QtQuick

// Letras da música tocando, do lrclib.net. Cada resultado traz uma de três
// sincronizações: por palavra (lyricsfile com `words`), por linha (início e
// fim de cada verso) ou nenhuma (só o texto). Só consulta a rede enquanto
// alguma letra está à vista (LyricsView chama acquire/release) e guarda o
// que já baixou durante a sessão.
Singleton {
    id: root

    readonly property bool enabled: Config.lyrics_enabled

    // Mesmo critério do cartão de música: o player tocando, senão o primeiro
    // com faixa.
    readonly property var player: {
        const players = Mpris.players.values
        const playing = players.find(candidate => candidate.isPlaying)
        return playing ?? players.find(candidate => candidate.trackTitle) ?? players[0] ?? null
    }
    readonly property string title: player?.trackTitle ?? ""
    readonly property string artist: player?.trackArtist ?? ""
    readonly property string album: player?.trackAlbum ?? ""
    readonly property real duration: player?.lengthSupported ? player.length : 0
    readonly property string trackKey: title ? `${artist}\u0001${title}\u0001${Math.round(duration)}` : ""

    // "idle", "loading", "ready", "notfound", "instrumental" ou "error".
    property string status: "idle"
    // "word", "line" ou "plain".
    property string sync: "plain"
    // { text, start, end (segundos), words: [{ text, start, end }] | null }
    property var lines: []
    property string loadedKey: ""
    property var cache: ({})

    // Quantas visualizações de letra estão à vista agora.
    property int viewers: 0
    function acquire(): void { root.viewers++ }
    function release(): void { root.viewers = Math.max(0, root.viewers - 1) }

    onTrackKeyChanged: root.update()
    onViewersChanged: root.update()
    onEnabledChanged: root.update()

    function update(): void {
        if (!root.enabled || !root.trackKey) {
            root.apply({ status: "idle", sync: "plain", lines: [] })
            root.loadedKey = ""
            return
        }
        if (root.loadedKey === root.trackKey)
            return
        const cached = root.cache[root.trackKey]
        if (cached) {
            root.loadedKey = root.trackKey
            root.apply(cached)
            return
        }
        if (root.viewers > 0)
            root.fetch(root.trackKey, root.artist, root.title, root.album, root.duration)
    }

    function apply(result: var): void {
        root.sync = result.sync
        root.lines = result.lines
        root.status = result.status
    }

    function store(key: string, result: var): void {
        if (result.status !== "error") {
            const cache = root.cache
            cache[key] = result
            root.cache = cache
        }
        if (key === root.trackKey) {
            root.loadedKey = key
            root.apply(result)
        }
    }

    // ---- Busca -----------------------------------------------------------

    // Tira do título o que costuma não estar no lrclib: "(feat. …)",
    // "- Remastered 2011", "[Official Video]"…
    function cleanTitle(text: string): string {
        return text
            .replace(/\s*[\(\[][^\)\]]*(feat\.?|ft\.|official|video|audio|lyrics?|remaster|live|visualizer)[^\)\]]*[\)\]]/gi, "")
            .replace(/\s+-\s+(\d{4}\s+)?remaster(ed)?.*$/i, "")
            .trim()
    }

    function fetch(key: string, artist: string, title: string, album: string, duration: real): void {
        root.loadedKey = key
        root.apply({ status: "loading", sync: "plain", lines: [] })
        const firstArtist = artist.split(/,|&| feat\.? /i)[0].trim()
        const attempts = [
            `track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}`,
            `track_name=${encodeURIComponent(root.cleanTitle(title))}&artist_name=${encodeURIComponent(firstArtist)}`,
            `q=${encodeURIComponent(`${firstArtist} ${root.cleanTitle(title)}`)}`
        ].filter((query, index, all) => all.indexOf(query) === index)
        root.tryNext(key, attempts, album, duration)
    }

    function tryNext(key: string, attempts: var, album: string, duration: real): void {
        if (attempts.length === 0) {
            root.store(key, { status: "notfound", sync: "plain", lines: [] })
            return
        }
        Utils.fetch({
            url: `https://lrclib.net/api/search?${attempts[0]}`,
            headers: { "Lrclib-Client": "quickshell-lyrics" },
            success: response => {
                if (key !== root.trackKey && key !== root.loadedKey)
                    return
                const best = root.pick(Array.isArray(response) ? response : [], album, duration)
                if (best)
                    root.store(key, root.parse(best))
                else
                    root.tryNext(key, attempts.slice(1), album, duration)
            },
            error: (response, httpStatus) => {
                if (key === root.loadedKey)
                    root.store(key, { status: "error", sync: "plain", lines: [] })
            }
        })
    }

    // Melhor candidato: duração compatível (±4 s quando o player informa),
    // depois sincronização por palavra > por linha > só texto, depois o
    // álbum igual e a duração mais próxima.
    function pick(results: var, album: string, duration: real): var {
        const score = item => {
            const words = item.hasWordSync && item.lyricsfile ? 3 : 0
            const synced = item.syncedLyrics || item.lyricsfile ? 2 : 0
            const plain = item.plainLyrics ? 1 : 0
            const instrumental = item.instrumental ? 0.5 : 0
            const sameAlbum = album && item.albumName?.toLowerCase() === album.toLowerCase() ? 0.3 : 0
            const distance = duration > 0 ? Math.abs((item.duration ?? 0) - duration) : 0
            return Math.max(words, synced, plain, instrumental) + sameAlbum - distance / 100
        }
        const candidates = results.filter(item =>
            duration <= 0 || !item.duration || Math.abs(item.duration - duration) <= 4)
        if (candidates.length === 0)
            return null
        return candidates.reduce((best, item) => score(item) > score(best) ? item : best)
    }

    // ---- Formatos ----------------------------------------------------------

    function parse(item: var): var {
        if (item.lyricsfile) {
            const lines = root.parseLyricsfile(item.lyricsfile)
            if (lines.length > 0) {
                const hasWords = lines.some(line => line.words)
                return { status: "ready", sync: hasWords ? "word" : "line", lines }
            }
        }
        if (item.syncedLyrics) {
            const lines = root.parseLrc(item.syncedLyrics)
            if (lines.length > 0) {
                const hasWords = lines.some(line => line.words)
                return { status: "ready", sync: hasWords ? "word" : "line", lines }
            }
        }
        if (item.plainLyrics) {
            return {
                status: "ready",
                sync: "plain",
                lines: item.plainLyrics.split("\n").map(text => ({ text, start: -1, end: -1, words: null }))
            }
        }
        if (item.instrumental)
            return { status: "instrumental", sync: "plain", lines: [] }
        return { status: "notfound", sync: "plain", lines: [] }
    }

    // Valor escalar do YAML do lrclib: 'aspas simples' ('' = '), "aspas
    // duplas" (com escapes) ou texto puro.
    function scalar(raw: string): string {
        const value = raw.trim()
        if (value.startsWith("'") && value.endsWith("'") && value.length >= 2)
            return value.slice(1, -1).replace(/''/g, "'")
        if (value.startsWith("\"") && value.endsWith("\"") && value.length >= 2) {
            try { return JSON.parse(value) } catch (error) { return value.slice(1, -1) }
        }
        return value
    }

    // Lê o lyricsfile (YAML) do lrclib: lines → text, start_ms, end_ms e,
    // quando há, words → text, start_ms (end_ms). Escrito para esse formato,
    // incluindo textos longos quebrados em várias linhas.
    function parseLyricsfile(source: string): var {
        const lines = []
        let line = null
        let word = null
        let inLines = false
        let pending = null   // { target, key, raw, indent } de um texto em várias linhas

        const finishPending = () => {
            if (pending) {
                pending.target[pending.key] = root.scalar(pending.raw)
                pending = null
            }
        }
        const unclosed = raw => {
            const value = raw.trim()
            if (value.startsWith("'"))
                return (value.match(/'/g) ?? []).length % 2 === 1
            if (value.startsWith("\""))
                return !/[^\\]"$/.test(value) || value.length === 1
            return false
        }

        for (const rawLine of source.split("\n")) {
            const indent = rawLine.match(/^ */)[0].length
            const text = rawLine.trim()
            if (pending) {
                // Continuação: mais indentada que a chave e não é outra chave.
                const isKey = /^(- )?[a-z_]+:( |$)/.test(text)
                if (text && indent > pending.indent && (!isKey || unclosed(pending.raw))) {
                    pending.raw += " " + text
                    continue
                }
                finishPending()
            }
            if (!text)
                continue
            if (indent === 0) {
                if (!text.startsWith("- "))
                    inLines = text === "lines:"
                if (text.startsWith("- text:") && inLines) {
                    line = { text: "", start: 0, end: 0, words: null }
                    lines.push(line)
                    word = null
                    pending = { target: line, key: "text", raw: text.slice(7), indent: 0 }
                    if (!unclosed(pending.raw) && pending.raw.trim()) finishPending()
                }
                continue
            }
            if (!inLines && !line)
                continue
            if (!line)
                continue
            if (text.startsWith("- text:") && indent >= 2) {
                word = { text: "", start: 0, end: -1 }
                line.words = line.words ?? []
                line.words.push(word)
                pending = { target: word, key: "text", raw: text.slice(7), indent }
                if (!unclosed(pending.raw) && pending.raw.trim()) finishPending()
                continue
            }
            const match = text.match(/^([a-z_]+):\s*(.*)$/)
            if (!match)
                continue
            const target = word && indent >= 4 ? word : line
            if (match[1] === "start_ms")
                target.start = Number(match[2]) / 1000
            else if (match[1] === "end_ms")
                target.end = Number(match[2]) / 1000
            else if (match[1] === "text") {
                pending = { target, key: "text", raw: match[2], indent }
                if (!unclosed(pending.raw) && pending.raw.trim()) finishPending()
            } else if (match[1] === "words")
                word = null
        }
        finishPending()
        return root.finishLines(lines)
    }

    // LRC: "[mm:ss.xx] verso", com LRC estendido "<mm:ss.xx>palavra" quando
    // há sincronização por palavra.
    function parseLrc(source: string): var {
        const toSeconds = (minutes, seconds) => Number(minutes) * 60 + Number(seconds)
        // String.matchAll não existe no motor do Qt.
        const all = (text, pattern) => {
            const found = []
            let match
            while ((match = pattern.exec(text)) !== null)
                found.push(match)
            return found
        }
        const lines = []
        for (const raw of source.split("\n")) {
            const tags = all(raw, /\[(\d+):(\d+(?:\.\d+)?)\]/g)
            if (tags.length === 0)
                continue
            const body = raw.replace(/\[\d+:\d+(?:\.\d+)?\]/g, "")
            let words = null
            const wordTags = all(body, /<(\d+):(\d+(?:\.\d+)?)>([^<]*)/g)
            if (wordTags.length > 0) {
                words = wordTags
                    .map(tag => ({ text: tag[3], start: toSeconds(tag[1], tag[2]), end: -1 }))
                    .filter(item => item.text.length > 0)
            }
            const text = body.replace(/<\d+:\d+(?:\.\d+)?>/g, "").trim()
            for (const tag of tags)
                lines.push({ text, start: toSeconds(tag[1], tag[2]), end: -1, words })
        }
        lines.sort((a, b) => a.start - b.start)
        return root.finishLines(lines)
    }

    // Completa os fins: verso termina onde o próximo começa (ou 5 s depois,
    // no último); palavra termina na seguinte (ou no fim do verso). Versos
    // vazios do LRC marcam pausas e saem da lista.
    function finishLines(lines: var): var {
        const result = lines.filter(line => line.text.trim().length > 0 || (line.words?.length ?? 0) > 0)
        for (let i = 0; i < result.length; i++) {
            const line = result[i]
            const next = lines.find(candidate => candidate.start > line.start)
            if (!(line.end > line.start))
                line.end = next ? next.start : line.start + 5
            if (line.words) {
                for (let j = 0; j < line.words.length; j++) {
                    const word = line.words[j]
                    if (!(word.end > word.start))
                        word.end = j + 1 < line.words.length ? line.words[j + 1].start : line.end
                }
            }
        }
        return result
    }

    // Índice do verso em `time` (o último que já começou), ou -1 antes do
    // primeiro.
    function lineAt(time: real): int {
        let low = 0
        let high = root.lines.length - 1
        let found = -1
        while (low <= high) {
            const mid = (low + high) >> 1
            if (root.lines[mid].start <= time) {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }
}
