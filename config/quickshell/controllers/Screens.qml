pragma Singleton

import qs.config
import Quickshell

// Resolve a ordem dos monitores, qual é o principal e a faixa dedicada de
// workspaces de cada um (1..N no principal, N+1..2N no segundo, etc.).
Singleton {
    id: root

    readonly property string primaryName: {
        const names = Quickshell.screens.map(screen => screen.name)
        return names.includes(Config.primary_screen)
            ? Config.primary_screen
            : (names[0] ?? "")
    }

    readonly property ShellScreen primary:
        Quickshell.screens.find(screen => screen.name === root.primaryName) ?? null

    // Monitor principal primeiro; demais em ordem alfabética pelo nome para
    // manter as faixas de workspaces estáveis entre reconexões.
    readonly property var ordered: {
        const screens = Quickshell.screens
        if (!screens || screens.length === 0)
            return []
        const list = []
        const primary = root.primary
        if (primary)
            list.push(primary)
        const others = screens
            .filter(screen => !primary || screen.name !== primary.name)
            .sort((a, b) => a.name.localeCompare(b.name))
        return list.concat(others)
    }

    function isPrimary(screen): bool {
        return !!screen && screen.name === root.primaryName
    }

    function byName(name: string): ShellScreen {
        return Quickshell.screens.find(screen => screen.name === name) ?? null
    }

    function indexOf(screenOrName): int {
        const name = typeof screenOrName === "string"
            ? screenOrName
            : (screenOrName?.name ?? "")
        if (!name)
            return -1
        return root.ordered.findIndex(screen => screen.name === name)
    }

    // Faixa dedicada de workspaces do monitor: { start, end, count, index }.
    function workspaceRange(screenOrName): var {
        const index = Math.max(0, root.indexOf(screenOrName))
        const count = Config.workspaces_max
        const start = index * count + 1
        return {
            start: start,
            end: start + count - 1,
            count: count,
            index: index
        }
    }

    // Primeira workspace dedicada do monitor (usada como destino padrão).
    function homeWorkspace(screenOrName): int {
        return root.workspaceRange(screenOrName).start
    }

    // Rótulo de uma workspace. Estilos com mapa próprio (romano, japonês)
    // repetem os glifos 1..N em cada monitor; o numérico exibe o ID real.
    function workspaceLabel(id: int): string {
        const labels = Config.workspaces_labels
        if (labels && Object.keys(labels).length > 0 && id >= 1) {
            const slot = ((id - 1) % Config.workspaces_max) + 1
            if (labels[slot] !== undefined)
                return labels[slot]
        }
        return String(id)
    }

    // Monitor que contém o ponto (coordenadas globais do compositor).
    function at(x: real, y: real): ShellScreen {
        return Quickshell.screens.find(screen =>
            x >= screen.x && x < screen.x + screen.width
            && y >= screen.y && y < screen.y + screen.height
        ) ?? null
    }
}
