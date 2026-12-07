pragma Singleton

import qs.config
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Ponto único para dispatchers do Hyprland, cobrindo a sintaxe Lua e a legada.
Singleton {
    id: root

    // Singletons são criados sob demanda; o shell chama init() para garantir
    // que o tratamento de eventos esteja ativo desde o início.
    function init(): void {}

    function normalizeAddress(address): string {
        return String(address ?? "").replace(/^0x/i, "").toLowerCase()
    }

    function findWindow(address): var {
        const target = normalizeAddress(address)
        if (!target)
            return null
        return Hyprland.toplevels.values.find(win =>
            normalizeAddress(win.address) === target) ?? null
    }

    function windowExists(address: string): bool {
        return findWindow(address) !== null
    }

    function focusMonitor(name: string): void {
        if (!name)
            return
        Hyprland.dispatch(Hyprland.usingLua
            ? `hl.dsp.focus({ monitor = "${name}" })`
            : `focusmonitor ${name}`)
    }

    function focusWorkspace(id: int): void {
        Hyprland.dispatch(Hyprland.usingLua
            ? `hl.dsp.focus({ workspace = ${id} })`
            : `workspace ${id}`)
    }

    function focusWindow(address: string): void {
        const selector = `address:0x${normalizeAddress(address)}`
        Hyprland.dispatch(Hyprland.usingLua
            ? `hl.dsp.focus({ window = "${selector}" })`
            : `focuswindow ${selector}`)
    }

    // ---- Modo flutuante por área de trabalho (config/hypr/floating.lua) ----

    readonly property string floatingStatePath: (Quickshell.env("XDG_STATE_HOME")
        || `${Quickshell.env("HOME")}/.local/state`) + "/hypr/floating-workspaces.json"
    // IDs das áreas de trabalho em modo flutuante.
    property var floatingWorkspaces: []

    function isFloatingWorkspace(id: int): bool {
        return root.floatingWorkspaces.indexOf(id) >= 0
    }

    // Sem id, a área de trabalho em foco.
    function toggleFloatingWorkspace(id: int): void {
        const target = id > 0 ? id : (Hyprland.focusedWorkspace?.id ?? -1)
        if (target < 1 || !Hyprland.usingLua)
            return
        Quickshell.execDetached(["hyprctl", "eval", `FloatingMode.toggle(${target})`])
        floatingRefresh.restart()
    }

    function parseFloatingState(text: string): void {
        try {
            const ids = JSON.parse(text || "{}").workspaces
            root.floatingWorkspaces = Array.isArray(ids) ? ids.map(Number).filter(id => id > 0) : []
        } catch (error) {
            // Lido no meio de uma escrita; a próxima mudança corrige.
        }
    }

    FileView {
        id: floatingState
        path: root.floatingStatePath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseFloatingState(text())
        onLoadFailed: root.floatingWorkspaces = []
    }

    // Garante a leitura logo após um pedido feito pelo shell, mesmo que a
    // observação do arquivo ainda não exista (arquivo criado agora).
    Timer {
        id: floatingRefresh
        interval: 300
        onTriggered: floatingState.reload()
    }

    // ---- Janelas minimizadas (config/hypr/minimize.lua) ----

    readonly property string minimizedStatePath: (Quickshell.env("XDG_STATE_HOME")
        || `${Quickshell.env("HOME")}/.local/state`) + "/hypr/minimized-windows.json"
    // [{ address (normalizado), workspace }] em ordem de minimização.
    property var minimizedWindows: []

    function minimizedEntry(address): var {
        const target = root.normalizeAddress(address)
        return root.minimizedWindows.find(entry => entry.address === target) ?? null
    }

    function isMinimized(address): bool {
        return root.minimizedEntry(address) !== null
    }

    function hasMinimizedOn(workspaceId: int): bool {
        return root.minimizedWindows.some(entry => entry.workspace === workspaceId)
    }

    function minimizeCall(action: string, address: string): void {
        if (!Hyprland.usingLua)
            return
        const target = address ? `"0x${root.normalizeAddress(address)}"` : ""
        Quickshell.execDetached(["hyprctl", "eval", `Minimize.${action}(${target})`])
        minimizedRefresh.restart()
    }

    function minimizeWindow(address: string): void { root.minimizeCall("minimize", address) }
    function restoreWindow(address: string): void { root.minimizeCall("restore", address) }

    function parseMinimizedState(text: string): void {
        try {
            const list = JSON.parse(text || "{}").windows
            root.minimizedWindows = Array.isArray(list)
                ? list.map(entry => ({
                    address: root.normalizeAddress(entry.address),
                    workspace: Number(entry.workspace)
                }))
                : []
        } catch (error) {
            // Lido no meio de uma escrita; a próxima mudança corrige.
        }
    }

    FileView {
        id: minimizedState
        path: root.minimizedStatePath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseMinimizedState(text())
        onLoadFailed: root.minimizedWindows = []
    }

    Timer {
        id: minimizedRefresh
        interval: 300
        onTriggered: minimizedState.reload()
    }

    function exitSession(): void {
        Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.exit()" : "exit")
    }

    // Leva o usuário até a janela: monitor, workspace e por fim o foco.
    function dispatchToWindow(address: string): void {
        const window = findWindow(address)
        if (!window)
            return

        const monitor = window.monitor ?? window.workspace?.monitor
        if (monitor?.name && Hyprland.focusedMonitor?.name !== monitor.name)
            focusMonitor(monitor.name)

        // Focar apenas pelo endereço pode deixar o usuário na workspace
        // antiga; ative a workspace da janela antes.
        if (window.workspace && !window.workspace.focused)
            window.workspace.activate()

        focusWindow(address)
    }

    Connections {
        target: Hyprland
        enabled: Config.focus_urgent_windows

        function onRawEvent(event: HyprlandEvent): void {
            if (event.name === "urgent")
                root.dispatchToWindow(event.data)
        }
    }
}
