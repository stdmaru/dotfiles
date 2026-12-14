pragma Singleton

import qs.config
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick

// Integração com a Steam: jogos instalados e downloads em andamento (lidos
// dos arquivos locais por scripts/steam-library.py), conquistas, busca na loja
// e atalhos steam:// para jogar e instalar. Desligada nas preferências
// (Comportamento → Lançador), não lê nada nem acessa a rede.
Singleton {
    id: root

    readonly property bool enabled: Config.launcher_steam
    readonly property string script: Quickshell.shellDir + "/scripts/steam-library.py"

    // { appid, name, installed, lastPlayed (ms), installedAt (ms), playtime (min), size, icon,
    //   cover, header, hero, logo,
    //   download: { status, update, done, total, rate (bytes/s da rede) | null } | null,
    //   achievements: { unlocked, total } | null }
    property var games: []
    readonly property var byAppId: {
        const map = {}
        for (const game of root.games)
            map[game.appid] = game
        return map
    }
    readonly property var downloads: games.filter(game => game.download)

    // Ferramentas que a Steam instala junto, que não são jogos.
    readonly property var toolPattern: /^(Proton\b|Steam Linux Runtime|Steamworks Common|SteamVR\b)/i

    // --- Biblioteca -------------------------------------------------------

    function refresh(): void {
        if (root.enabled && !scan.running)
            scan.running = true
    }

    // Manda um steam:// para a Steam aberta. Se ela roda dentro do gamescope,
    // o resultado aparece lá: traz a janela do gamescope à frente.
    function open(url: string): void {
        Quickshell.execDetached(["steam", url])
        if (root.host)
            root.focusWindow(root.host)
    }

    function focusWindow(address: string): void {
        if (Hypr.isMinimized(address))
            Hypr.restoreWindow(address)
        else
            Hypr.focusWindow(address)
    }

    function launch(appid: string): void {
        root.open(`steam://rungameid/${appid}`)
    }

    // Página do jogo na biblioteca da Steam.
    function showInLibrary(appid: string): void {
        root.open(`steam://nav/games/details/${appid}`)
    }

    function openLibrary(): void {
        root.open("steam://open/games")
    }

    function showDownloads(): void {
        root.open("steam://open/downloads")
    }

    // Abre o diálogo de instalação da Steam (ela confere se o jogo é seu e
    // pergunta a biblioteca) e passa a acompanhar o download.
    function install(appid: string): void {
        root.open(`steam://install/${appid}`)
        root.watchTicks = 150   // ~5 min esperando o download aparecer
        poll.restart()
    }

    // Abre a confirmação de desinstalação da Steam (nada é apagado sem ela)
    // e acompanha até o jogo sumir da biblioteca local.
    function uninstall(appid: string): void {
        root.open(`steam://uninstall/${appid}`)
        root.watchTicks = 90    // ~3 min esperando a confirmação
        poll.restart()
    }

    function openStorePage(appid: string): void {
        root.open(`steam://store/${appid}`)
    }

    // "steam_app_1234" (classe das janelas de jogos) → "1234".
    function appIdFromWindow(appId: string): string {
        return appId?.startsWith("steam_app_") ? appId.slice("steam_app_".length) : ""
    }

    function gameForWindow(appId: string): var {
        const id = root.appIdFromWindow(appId)
        return id ? root.byAppId[id] ?? null : null
    }

    // Como gameForWindow, mas também reconhece a janela do gamescope pelo
    // jogo que roda dentro dela.
    function gameForToplevel(toplevel: var): var {
        const byClass = root.gameForWindow(toplevel?.wayland?.appId ?? "")
        if (byClass)
            return byClass
        const address = Hypr.normalizeAddress(toplevel?.address)
        for (const appid in root.nestedGames)
            if (Hypr.normalizeAddress(root.nestedGames[appid]) === address)
                return root.byAppId[appid] ?? null
        return null
    }

    // appid → endereço da janela de cada jogo aberto: as steam_app_* e os
    // que rodam dentro do gamescope.
    readonly property var runningGames: {
        const map = Object.assign({}, root.nestedGames)
        for (const toplevel of Hyprland.toplevels.values) {
            const appid = root.appIdFromWindow(toplevel.wayland?.appId ?? toplevel.lastIpcObject?.class ?? "")
            if (appid)
                map[appid] = toplevel.address
        }
        return map
    }

    // --- Steam dentro do gamescope ------------------------------------------

    // Lá dentro o Hyprland só vê uma janela "gamescope"; o script descobre,
    // pelos processos, se a Steam e quais jogos estão nela.
    // Endereço da janela do gamescope onde a Steam roda ("" fora dele).
    property string host: ""
    // appid → endereço da janela do gamescope em que o jogo roda.
    property var nestedGames: ({})

    readonly property bool hasGamescope: Hyprland.toplevels.values
        .some(toplevel => (toplevel.wayland?.appId ?? "").startsWith("gamescope"))
    onHasGamescopeChanged: {
        if (hasGamescope)
            nestedScan.running = true
        else {
            host = ""
            nestedGames = {}
        }
    }

    Timer {
        interval: 3000
        repeat: true
        running: root.enabled && root.hasGamescope
        onTriggered: nestedScan.running = true
    }

    Process {
        id: nestedScan
        command: ["python3", "-I", root.script, "--running"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text)
                    root.host = data.host ?? ""
                    if (JSON.stringify(data.games ?? {}) !== JSON.stringify(root.nestedGames))
                        root.nestedGames = data.games ?? {}
                } catch (error) {
                    root.host = ""
                    root.nestedGames = {}
                }
            }
        }
    }

    function iconFor(appId: string): string {
        const game = root.gameForWindow(appId)
        return game ? game.icon || game.header : ""
    }

    // --- Formatação -------------------------------------------------------

    // Como a Steam: múltiplos de 1024 com os nomes "KB", "MB", "GB"
    // (9.352.451.312 bytes = "8,7 GB", como na tela de downloads dela).
    function formatBytes(bytes: real): string {
        const locale = Qt.locale("pt_BR")
        if (bytes >= 1024 ** 3)
            return `${(bytes / 1024 ** 3).toLocaleString(locale, "f", 1)} GB`
        if (bytes >= 1024 ** 2)
            return `${Math.round(bytes / 1024 ** 2)} MB`
        return `${Math.round(bytes / 1024)} KB`
    }

    // Velocidade de rede sempre em MB/s (bytes, não bits, na mesma conta de
    // formatBytes): "0,4 MB/s", "18 MB/s".
    function formatRate(bytesPerSecond: real): string {
        const megabytes = bytesPerSecond / 1024 ** 2
        return `${megabytes.toLocaleString(Qt.locale("pt_BR"), "f", megabytes < 10 ? 1 : 0)} MB/s`
    }

    function formatPlaytime(minutes: int): string {
        if (minutes <= 0)
            return "nunca jogado"
        if (minutes < 60)
            return `${minutes}min jogados`
        const hours = minutes / 60
        return hours < 10
            ? `${hours.toLocaleString(Qt.locale("pt_BR"), "f", 1)}h jogadas`
            : `${Math.round(hours)}h jogadas`
    }

    // 0 a 1, ou -1 sem tamanho conhecido.
    function downloadProgress(download: var): real {
        return download && download.total > 0 ? Math.min(1, download.done / download.total) : -1
    }

    function downloadText(download: var): string {
        if (!download)
            return ""
        const verb = download.status === "paused" ? "Pausado"
            : download.status === "queued" ? "Na fila"
            : download.update ? "Atualizando" : "Baixando"
        const progress = root.downloadProgress(download)
        if (progress < 0)
            return verb
        const text = `${verb} · ${Math.floor(progress * 100)}% · ${root.formatBytes(download.done)} de ${root.formatBytes(download.total)}`
        return download.status === "running" && download.rate !== null && download.rate !== undefined
            ? `${text} · ${root.formatRate(download.rate)}` : text
    }

    // --- Acompanhamento de downloads ---------------------------------------

    // Ciclos restantes de verificação depois de pedir uma instalação.
    property int watchTicks: 0
    property var previousDownloads: ({})
    Timer {
        id: poll
        interval: 2000
        repeat: true
        running: root.enabled && (root.downloads.length > 0 || root.watchTicks > 0)
        onTriggered: {
            if (root.watchTicks > 0 && root.downloads.length === 0)
                root.watchTicks--
            root.refresh()
        }
    }

    // A Steam registra no content_log cada download que entra na fila, começa,
    // pausa ou termina: observar o arquivo (inotify, sem lê-lo) faz o widget
    // reagir na hora, inclusive a downloads iniciados pela própria Steam, sem
    // precisar varrer a biblioteca o tempo todo. Durante um download o poll
    // já cobre, e o log muda sem parar: aí as mudanças são ignoradas.
    FileView {
        path: root.enabled ? Quickshell.env("HOME") + "/.steam/steam/logs/content_log.txt" : ""
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: {
            if (root.downloads.length === 0 && !logDebounce.running)
                logDebounce.start()
        }
    }

    Timer {
        id: logDebounce
        interval: 400
        onTriggered: root.refresh()
    }

    // Avisa quando um download termina.
    function checkFinished(games: var): void {
        const current = {}
        for (const game of games) {
            if (game.download)
                current[game.appid] = true
            else if (root.previousDownloads[game.appid] && game.installed)
                Quickshell.execDetached(["notify-send", "-a", "Steam",
                    "-i", game.icon || "steam",
                    game.name, "Download concluído. Pronto para jogar."])
        }
        root.previousDownloads = current
        if (Object.keys(current).length > 0)
            root.watchTicks = 0
    }

    onEnabledChanged: {
        if (enabled)
            refresh()
        else {
            games = []
            storeResults = []
            achievementItems = []
        }
    }
    Component.onCompleted: refresh()

    Process {
        id: scan
        command: ["python3", "-I", root.script]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.enabled)
                    return
                let data
                try {
                    data = JSON.parse(text)
                } catch (error) {
                    console.warn("Steam: leitura da biblioteca falhou", error)
                    return
                }
                const file = path => path ? `file://${path}` : ""
                const games = (data.games ?? []).map(game => Object.assign({}, game, {
                    icon: file(game.icon),
                    cover: file(game.cover),
                    header: file(game.header),
                    hero: file(game.hero),
                    logo: file(game.logo)
                }))
                root.checkFinished(games)
                // Evita refazer a lista do lançador quando nada mudou.
                if (JSON.stringify(games) !== JSON.stringify(root.games))
                    root.games = games
            }
        }
    }

    // --- Conquistas -------------------------------------------------------

    // Conquistas do jogo pedido por loadAchievements: obtidas primeiro (das
    // mais recentes), depois as que faltam. { id, name, description, hidden,
    // icon, unlocked, time }
    property string achievementsAppId: ""
    property var achievementItems: []
    readonly property bool achievementsLoading: achievementScan.running

    function loadAchievements(appid: string): void {
        if (!root.enabled)
            return
        if (root.achievementsAppId !== appid)
            root.achievementItems = []
        root.achievementsAppId = appid
        achievementScan.running = false
        achievementScan.command = ["python3", "-I", root.script, "--achievements", appid]
        achievementScan.running = true
    }

    Process {
        id: achievementScan
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text)
                    if (data.appid === root.achievementsAppId)
                        root.achievementItems = data.items ?? []
                } catch (error) {
                    root.achievementItems = []
                }
            }
        }
    }

    // --- Loja ---------------------------------------------------------------

    // Resultados da busca na loja que estão na sua biblioteca:
    // { appid, name, image, icon }. Só busca
    // quando pedido (prefixo @ no lançador): nada é enviado à Valve à toa.
    property var storeResults: []
    property string storeQuery: ""
    property bool storeLoading: false
    property bool storeFailed: false

    // Resultados da loja à espera da consulta à biblioteca.
    property var pendingStore: []
    property string pendingQuery: ""

    // Deixa só os resultados que estão na biblioteca (os não comprados somem)
    // e põe neles o ícone quadrado em cache; sem ícone, o lançador recorta a
    // arte da loja. A busca só termina depois disso.
    function filterOwned(term: string, items: var): void {
        root.pendingStore = items
        root.pendingQuery = term
        if (items.length === 0) {
            root.storeResults = []
            root.storeLoading = false
            return
        }
        ownedLookup.running = false
        ownedLookup.command = ["python3", "-I", root.script, "--lookup", ...items.map(item => item.appid)]
        ownedLookup.running = true
    }

    Process {
        id: ownedLookup
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.pendingQuery !== root.storeQuery)
                    return
                let owned = {}
                try {
                    owned = JSON.parse(text)
                } catch (error) {
                    console.warn("Steam: consulta da biblioteca falhou", error)
                }
                root.storeResults = root.pendingStore
                    .filter(item => owned[item.appid])
                    .map(item => owned[item.appid].icon
                        ? Object.assign({}, item, { icon: `file://${owned[item.appid].icon}` })
                        : item)
                root.storeLoading = false
            }
        }
    }

    function searchStore(term: string): void {
        term = term.trim()
        root.storeQuery = term
        if (!root.enabled || !term) {
            root.storeResults = []
            root.storeLoading = false
            root.storeFailed = false
            return
        }
        root.storeLoading = true
        root.storeFailed = false
        Utils.fetch({
            url: `https://store.steampowered.com/api/storesearch/?term=${encodeURIComponent(term)}&l=brazilian&cc=BR`,
            success: response => {
                if (term !== root.storeQuery)
                    return
                root.filterOwned(term, (response?.items ?? [])
                    .filter(item => item.type === "app")
                    .map(item => ({
                        appid: String(item.id),
                        name: item.name,
                        image: item.tiny_image ?? "",
                        icon: ""
                    })))
            },
            error: () => {
                if (term !== root.storeQuery)
                    return
                root.storeResults = []
                root.storeLoading = false
                root.storeFailed = true
            }
        })
    }
}
