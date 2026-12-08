// Base code credits to Soramanew

pragma Singleton

import qs.config
import Quickshell
import Quickshell.Io
import QtQuick

Singleton {
    id: root

    // CPU
    property real cpuPerc
    property real cpuTemp
    property real lastCpuIdle
    property real lastCpuTotal
    // GPU
    readonly property string gpuType: Config.gpu_type || autoGpuType
    property string autoGpuType: "NONE"
    property real gpuPerc
    property real gpuTemp
    // RAM
    property real memUsed
    property real memTotal
    readonly property real memPerc: memTotal > 0 ? memUsed / memTotal : 0
    // VRAM (MiB) e consumo (W); só NVIDIA.
    property real vramUsed
    property real vramTotal
    property real gpuPower: NaN

    // Painel do sistema (botão de CPU/RAM/GPU na barra).
    property bool panelOpen: false
    // Outros que mostram processos e discos (cartão dos monitores
    // secundários); cada um soma 1 enquanto está à mostra.
    property int detailUsers: 0
    readonly property bool detailActive: panelOpen || detailUsers > 0

    // Últimas amostras (0 a 1), da mais antiga para a mais nova.
    readonly property int historyLength: 40
    property var cpuHistory: []
    property var memHistory: []
    property var gpuHistory: []

    // Rede: bytes por segundo somados das interfaces físicas, com histórico
    // em bytes por segundo (sem escala).
    property real netRx
    property real netTx
    property var netRxHistory: []
    property var netTxHistory: []
    property real lastNetRx: -1
    property real lastNetTx: -1
    property real lastNetTime: 0

    // Identificação da máquina, lida uma vez.
    property string hostname: ""
    property string kernel: ""
    property string cpuModel: ""
    property string gpuModel: ""
    property int cpuCores: 1
    property real uptimeSec: 0
    property var loadAvg: [0, 0, 0]

    // Só atualizados com o painel aberto ou o cartão dos secundários à
    // mostra: processos que mais usam CPU (agrupados pelo nome) e sistemas
    // de arquivos montados.
    property var topProcesses: []   // { name, cpu (0-1 do total), mem (MiB), count }
    // Ordem dos processos: "cpu" ou "mem".
    property string processSort: "cpu"
    // Todos os grupos da última leitura; trocar a ordem não espera o top.
    property var processGroups: []
    // Os 20 primeiros na ordem atual (o cartão dos secundários mostra quantos
    // couberem); topProcesses são os 5 do painel.
    property var sortedProcesses: []
    property var disks: []          // { mount, size, used } em bytes

    onProcessSortChanged: sortProcesses()

    function sortProcesses(): void {
        const byMem = processSort === "mem"
        sortedProcesses = processGroups.slice()
            .sort((a, b) => byMem ? b.mem - a.mem || b.cpu - a.cpu : b.cpu - a.cpu || b.mem - a.mem)
            .slice(0, 20)
        topProcesses = sortedProcesses.slice(0, 5)
    }

    function pushHistory(list: var, value: real): var {
        const next = list.slice(-(historyLength - 1))
        next.push(Math.max(0, Math.min(1, value)))
        return next
    }

    function pushRaw(list: var, value: real): var {
        const next = list.slice(-(historyLength - 1))
        next.push(Math.max(0, value))
        return next
    }

    function formatRate(bytesPerSec: real): string {
        if (bytesPerSec < 1024)
            return `${Math.round(bytesPerSec)} B/s`
        return `${formatBytes(bytesPerSec)}/s`
    }

    function formatBytes(bytes: real): string {
        const kib = formatKib(bytes / 1024)
        return `${kib.value.toFixed(kib.value >= 100 ? 0 : 1)} ${kib.unit}`
    }

    function formatUptime(seconds: real): string {
        const days = Math.floor(seconds / 86400)
        const hours = Math.floor(seconds % 86400 / 3600)
        const minutes = Math.floor(seconds % 3600 / 60)
        if (days > 0)
            return `${days}d ${hours}h`
        if (hours > 0)
            return `${hours}h ${minutes}min`
        return `${minutes}min`
    }

    function formatKib(kib: real): var {
        const units = ["KiB", "MiB", "GiB", "TiB"];
        let value = kib;
        let unit = 0;
        while (value >= 1024 && unit < units.length - 1) {
            value /= 1024;
            unit++;
        }
        return { value: value, unit: units[unit] };
    }

    Timer {
        running: true
        interval: 3_000
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            stat.reload();
            meminfo.reload();
            gpuUsage.running = true;
            sensors.running = true;
            loadavg.reload();
            uptime.reload();
            netdev.reload();
        }
    }

    // A amostra entra no histórico depois que as leituras do ciclo chegam.
    Timer {
        running: true
        interval: 3_000
        repeat: true
        onTriggered: {
            root.cpuHistory = root.pushHistory(root.cpuHistory, root.cpuPerc);
            root.memHistory = root.pushHistory(root.memHistory, root.memPerc);
            if (root.gpuType !== "NONE")
                root.gpuHistory = root.pushHistory(root.gpuHistory, root.gpuPerc);
            root.netRxHistory = root.pushRaw(root.netRxHistory, root.netRx);
            root.netTxHistory = root.pushRaw(root.netTxHistory, root.netTx);
        }
    }

    Timer {
        running: root.detailActive
        interval: 3_000
        repeat: true
        triggeredOnStart: true
        onTriggered: processes.running = true
    }

    Timer {
        running: root.detailActive
        interval: 30_000
        repeat: true
        triggeredOnStart: true
        onTriggered: diskUsage.running = true
    }

    FileView { id: loadavg; path: "/proc/loadavg"
        onLoaded: root.loadAvg = text().split(" ").slice(0, 3).map(Number) }
    FileView { id: uptime; path: "/proc/uptime"
        onLoaded: root.uptimeSec = parseFloat(text().split(" ")[0]) || 0 }
    // Ignora loopback, pontes e túneis (o tráfego deles já passa pela placa).
    FileView {
        id: netdev
        path: "/proc/net/dev"
        onLoaded: {
            let rx = 0;
            let tx = 0;
            for (const line of text().split("\n").slice(2)) {
                const match = line.match(/^\s*([^:\s]+):\s*(.*)$/);
                if (!match || /^(lo|veth|docker|br-|virbr|vnet|tun|tap|netbird|tailscale|wg)/.test(match[1]))
                    continue;
                const cols = match[2].trim().split(/\s+/).map(Number);
                rx += cols[0] || 0;
                tx += cols[8] || 0;
            }
            const now = Date.now();
            if (root.lastNetRx >= 0 && now > root.lastNetTime) {
                const seconds = (now - root.lastNetTime) / 1000;
                root.netRx = Math.max(0, rx - root.lastNetRx) / seconds;
                root.netTx = Math.max(0, tx - root.lastNetTx) / seconds;
            }
            root.lastNetRx = rx;
            root.lastNetTx = tx;
            root.lastNetTime = now;
        }
    }
    FileView { path: "/proc/sys/kernel/hostname"; onLoaded: root.hostname = text().trim() }
    FileView { path: "/proc/sys/kernel/osrelease"; onLoaded: root.kernel = text().trim() }
    FileView {
        path: "/proc/cpuinfo"
        onLoaded: {
            const data = text();
            root.cpuModel = (data.match(/model name\s*:\s*(.+)/)?.[1] ?? "")
                .replace(/\(R\)|\(TM\)|CPU|Processor|\d+-Core/g, "").replace(/@.*$/, "")
                .replace(/\s+/g, " ").trim();
            root.cpuCores = (data.match(/^processor\s*:/gm) ?? [1]).length;
        }
    }

    Process {
        running: root.gpuType === "NVIDIA"
        command: ["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"]
        stdout: StdioCollector {
            onStreamFinished: root.gpuModel = text.trim().split("\n")[0]
                .replace(/^NVIDIA /, "").replace(/^GeForce /, "")
        }
    }

    // Segunda leitura do top: a primeira mede desde o boot.
    Process {
        id: processes
        command: ["top", "-b", "-n", "2", "-d", "0.5", "-o", "%CPU", "-e", "m", "-w", "512"]
        environment: ({ LANG: "C", LC_ALL: "C" })
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.split("\n");
                let headers = 0;
                const groups = new Map();
                const mib = value => {
                    const number = parseFloat(value);
                    const suffix = value.slice(-1);
                    return suffix === "g" ? number * 1024 : suffix === "t" ? number * 1048576 : number;
                };
                for (const line of lines) {
                    if (/^\s*PID\s/.test(line)) {
                        headers++;
                        continue;
                    }
                    if (headers < 2)
                        continue;
                    const cols = line.trim().split(/\s+/);
                    if (cols.length < 12)
                        continue;
                    const name = cols.slice(11).join(" ");
                    if (name === "top")
                        continue;
                    const group = groups.get(name) ?? { name: name, cpu: 0, mem: 0, count: 0 };
                    group.cpu += (parseFloat(cols[8]) || 0) / 100 / Math.max(1, root.cpuCores);
                    group.mem += mib(cols[5]);
                    group.count++;
                    groups.set(name, group);
                }
                root.processGroups = [...groups.values()];
                root.sortProcesses();
            }
        }
    }

    Process {
        id: diskUsage
        command: ["df", "-B1", "--output=target,size,used", "-x", "tmpfs", "-x", "devtmpfs",
            "-x", "efivarfs", "-x", "overlay", "-x", "squashfs"]
        environment: ({ LANG: "C", LC_ALL: "C" })
        stdout: StdioCollector {
            onStreamFinished: {
                root.disks = text.trim().split("\n").slice(1)
                    .map(line => line.trim().split(/\s+/))
                    .filter(cols => cols.length >= 3 && !/^\/(boot|efi)/.test(cols[0]))
                    .map(cols => ({ mount: cols[0], size: Number(cols[1]), used: Number(cols[2]) }))
                    .filter(disk => disk.size > 0);
            }
        }
    }

    FileView {
        id: stat

        path: "/proc/stat"
        onLoaded: {
            const data = text().match(/^cpu\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)/);
            if (data) {
                const stats = data.slice(1).map(n => parseInt(n, 10));
                const total = stats.reduce((a, b) => a + b, 0);
                const idle = stats[3] + (stats[4] ?? 0);

                const totalDiff = total - root.lastCpuTotal;
                const idleDiff = idle - root.lastCpuIdle;
                root.cpuPerc = totalDiff > 0 ? (1 - idleDiff / totalDiff) : 0;

                root.lastCpuTotal = total;
                root.lastCpuIdle = idle;
            }
        }
    }

    FileView {
        id: meminfo

        path: "/proc/meminfo"
        onLoaded: {
            const data = text();
            const total = parseInt(data.match(/MemTotal: *(\d+)/)?.[1] ?? "0", 10);
            const available = parseInt(data.match(/MemAvailable: *(\d+)/)?.[1] ?? "0", 10);
            if (total > 0) {
                root.memTotal = total;
                root.memUsed = Math.max(0, total - available);
            }
        }
    }

    Process {
        id: gpuTypeCheck

        running: !Config.gpu_type
        command: ["sh", "-c", "if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then echo NVIDIA; elif ls /sys/class/drm/card*/device/gpu_busy_percent 2>/dev/null | grep -q .; then echo GENERIC; else echo NONE; fi"]
        stdout: StdioCollector {
            onStreamFinished: root.autoGpuType = text.trim()
        }
    }

    Process {
        id: gpuUsage

        command: root.gpuType === "GENERIC" ? ["sh", "-c", "cat /sys/class/drm/card*/device/gpu_busy_percent"] : root.gpuType === "NVIDIA" ? ["nvidia-smi", "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw", "--format=csv,noheader,nounits"] : ["echo"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.gpuType === "GENERIC") {
                    const percs = text.trim().split("\n")
                        .map(d => parseInt(d, 10)).filter(d => !isNaN(d));
                    const sum = percs.reduce((acc, d) => acc + d, 0);
                    root.gpuPerc = percs.length > 0 ? sum / percs.length / 100 : 0;
                } else if (root.gpuType === "NVIDIA") {
                    // Com mais de uma GPU, usa a primeira linha.
                    const [usage, temp, memUsed, memTotal, power] = text.trim().split("\n")[0].split(",");
                    root.gpuPerc = (parseInt(usage, 10) || 0) / 100;
                    root.gpuTemp = parseInt(temp, 10) || 0;
                    root.vramUsed = parseFloat(memUsed) || 0;
                    root.vramTotal = parseFloat(memTotal) || 0;
                    root.gpuPower = parseFloat(power);
                } else {
                    root.gpuPerc = 0;
                    root.gpuTemp = 0;
                }
            }
        }
    }

    Process {
        id: sensors
        command: ["sensors"]
        environment: ({
            LANG: "C.UTF-8",
            LC_ALL: "C.UTF-8"
        })
        stdout: StdioCollector {
            onStreamFinished: {
                let cpuTemp = text.match(/(?:Package id [0-9]+|Tdie):\s+((\+|-)[0-9.]+)(°| )C/);
                if (!cpuTemp)
                    // If AMD Tdie pattern failed, try fallback on Tctl
                    cpuTemp = text.match(/Tctl:\s+((\+|-)[0-9.]+)(°| )C/);

                if (cpuTemp)
                    root.cpuTemp = parseFloat(cpuTemp[1]);

                if (root.gpuType !== "GENERIC")
                    return;

                let eligible = false;
                let sum = 0;
                let count = 0;

                for (const line of text.trim().split("\n")) {
                    if (line === "Adapter: PCI adapter")
                        eligible = true;
                    else if (line === "")
                        eligible = false;
                    else if (eligible) {
                        let match = line.match(/^(temp[0-9]+|GPU core|edge)+:\s+\+([0-9]+\.[0-9]+)(°| )C/);
                        if (!match)
                            // Fall back to junction/mem if GPU doesn't have edge temp (for AMD GPUs)
                            match = line.match(/^(junction|mem)+:\s+\+([0-9]+\.[0-9]+)(°| )C/);

                        if (match) {
                            sum += parseFloat(match[2]);
                            count++;
                        }
                    }
                }

                root.gpuTemp = count > 0 ? sum / count : 0;
            }
        }
    }
}