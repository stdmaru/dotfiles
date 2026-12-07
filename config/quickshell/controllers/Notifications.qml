pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import Quickshell.Io
import QtQuick
import qs.config

Singleton {
    id: root

    // Linhas { modelData: NotificationEntry }, da mais nova para a mais antiga.
    readonly property ListModel all: ListModel {}
    readonly property ListModel popups: ListModel {}
    // Linhas { key, group: NotificationGroup } exibidas no painel.
    readonly property ListModel tray: ListModel {}
    // Linhas { modelData: NotificationEntry } cuja imagem ainda precisa ser
    // copiada para o histórico (veja NotificationImageCapture).
    readonly property ListModel imageCaptures: ListModel {}
    // Objetos removidos continuam vivos por este intervalo para que os
    // delegates terminem suas animações de saída sem ler dados nulos.
    readonly property int destroyDelayMs: 2000

    readonly property string userdataDir: Quickshell.shellDir + "/userdata"
    readonly property string cacheDir: userdataDir + "/.cache"
    readonly property string historyPath: cacheDir + "/notifications.json"
    readonly property string tempImagePrefix: "/tmp/quickshell-notification-image-"
    readonly property int historyLimit: 200

    // Preferências (userdata/preferences.json, via Preferences).
    readonly property bool doNotDisturb: Preferences.notifications.doNotDisturb
    property bool popupSuppressed: false
    readonly property bool popupsAllowed: !doNotDisturb && !popupSuppressed
    readonly property bool lockScreenFullPrivacy: Preferences.lock.notificationPrivacy
    readonly property bool blurOnLock: Preferences.lock.blur
    readonly property bool emptyWorkspaceOnLock: Preferences.lock.hideWorkspace
    readonly property bool hideInterfaceOnLock: Preferences.lock.hideInterface
    property bool trayOpen: false
    // Página da bandeja: "notifications" ou "weather".
    property string trayPage: "notifications"
    // Monitor onde a bandeja está aberta (ou abrindo).
    property ShellScreen trayScreen: null
    property bool persistenceStarted: false
    property bool persistenceAvailable: false
    property bool historyLoaded: false
    property bool persistenceReady: false
    property var restoredNotifications: []
    property var pendingImageEncodes: []
    property var activeImageEncode: null
    property var pendingImageCleanup: []
    property int imagePersistenceVersion: 0
    property var historyWriteVersions: []
    property var pendingTempRemovals: []
    // Notificações atualizadas pelo app, aplicadas juntas no próximo ciclo.
    property var pendingSourceUpdates: []
    // Notificações fechadas pelo app, removidas depois da animação de saída.
    property var pendingAppCloses: []
    property int nextUid: 1

    // Abre a bandeja na página e no monitor pedidos; se já está aberta na
    // mesma página e no mesmo monitor, fecha; em outra página ou outro monitor,
    // troca mantendo o estado único.
    function toggleTray(page: string, targetScreen): void {
        let screen = targetScreen
            ?? Screens.byName(Hyprland.focusedMonitor?.name ?? "")
            ?? Screens.primary
        if (!screen)
            return
        // Sem barra nos monitores secundários, a bandeja só abre no principal.
        if (!Screens.isPrimary(screen) && !Config.bar_show_on_all_screens)
            screen = Screens.primary
        if (trayOpen && trayPage === page && trayScreen === screen) {
            trayOpen = false
            return
        }
        trayScreen = screen
        trayPage = page
        trayOpen = true
    }

    // Não perturbe e o bloqueio escondem os popups sem tirar nada do histórico.
    onPopupsAllowedChanged: {
        if (!popupsAllowed)
            clearPopups()
    }

    component NotificationEntry: QtObject {
        id: notificationObject

        // Identidade estável no shell; o id do D-Bus recomeça a cada sessão.
        property string uid
        property int id
        // Imagem exibida: a URL original até ser copiada, depois um data URL.
        property string image
        // Imagem como o app mandou, para notar quando ela muda.
        property string sourceImage
        property string imageBase64: ""
        property string imageMimeType: "image/png"
        // Ícone do app, quando a notificação não traz imagem (ou ela falha).
        property string iconSource
        readonly property string avatar: image || iconSource
        property string summary
        property string body
        property string appName
        property string appIcon
        property string desktopEntry
        property int urgency
        property bool hasActionIcons
        property bool hasInlineReply
        property bool popupHovered: false
        // Muda quando o app atualiza a notificação já exibida num popup, para
        // o cartão recomeçar a contagem até sumir.
        property int popupToken: 0
        property string inlineReplyPlaceholder
        property bool lastGeneration
        // Só aparece como popup; não entra na bandeja nem no histórico.
        property bool isTransient
        // Os rótulos das ações ficam como dados simples para que o histórico
        // continue íntegro mesmo depois que o serviço destruir a origem.
        property var actions: []
        property bool resident
        property var hints
        property real expireTimeout
        property double createdAt
        property var sourceNotification

        function remove(): void {
            root.dismissNotification(this)
        }

        readonly property Connections sourceConnections: Connections {
            target: notificationObject.sourceNotification

            function onClosed(reason): void {
                notificationObject.sourceNotification = null
                // Fechada pelo próprio app (a mensagem foi lida ou respondida
                // lá): sai do histórico. Expirada ou dispensada aqui, fica.
                if (reason === NotificationCloseReason.CloseRequested)
                    root.closedByApp(notificationObject)
            }

            // Uma notificação substituída (mesmo id) chega como mudança das
            // propriedades da origem, não como notificação nova.
            function onSummaryChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onBodyChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onImageChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onAppIconChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onAppNameChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onDesktopEntryChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onUrgencyChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onActionsChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onHintsChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onExpireTimeoutChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onHasInlineReplyChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onInlineReplyPlaceholderChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onResidentChanged(): void { root.scheduleSourceUpdate(notificationObject) }
            function onTransientChanged(): void { root.scheduleSourceUpdate(notificationObject) }
        }
    }

    // Uma linha do painel: uma notificação comum ou várias mensagens do mesmo
    // remetente. As propriedades mudam no lugar, preservando o delegate.
    component NotificationGroup: QtObject {
        property string key
        property var notifications: []
        readonly property var head: notifications.length > 0 ? notifications[0] : null
        property string avatarSource
        property string displayBody
        // O cartão já iniciou a animação de saída por descarte do usuário.
        property bool dismissPending: false
        // "Limpar" pediu que todos os cartões saiam juntos.
        property bool exitRequested: false
        // O app fechou a notificação; o cartão só anima a saída, e o
        // controlador a remove em seguida.
        property bool closeRequested: false
    }

    NotificationServer {
        id: server

        // Num reload do shell as notificações ativas voltam (lastGeneration)
        // e reencontram a entrada do histórico: ações, resposta e o
        // fechamento pelo app continuam funcionando.
        keepOnReload: true
        actionsSupported: true
        inlineReplySupported: true
        bodyHyperlinksSupported: true
        bodyImagesSupported: true
        bodyMarkupSupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: n => root.receive(n)
    }

    Process {
        id: prepareUserdata
        // Cria a pasta do histórico e apaga capturas temporárias que tenham
        // sobrado de execuções anteriores.
        command: [
            "sh",
            "-c",
            "mkdir -p -- \"$1\" && rm -f -- \"$1\"/notification-image-*.png \"$2\"*.png",
            "sh",
            root.cacheDir,
            root.tempImagePrefix
        ]
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0) {
                console.warn("Could not create notification userdata directory")
                root.historyLoaded = true
                root.finishPersistenceLoad()
                return
            }

            root.persistenceAvailable = true
            historyFile.path = root.historyPath
        }
    }

    FileView {
        id: historyFile
        path: ""
        printErrors: false
        atomicWrites: true

        onLoaded: root.loadHistory(historyFile.text())
        onLoadFailed: root.loadHistory("")
        onSaveFailed: error => root.onHistorySaveFailed(error)
        onSaved: root.onHistorySaved()
    }

    Timer {
        id: historySaveTimer
        interval: 400
        repeat: false
        onTriggered: root.saveHistory()
    }

    Timer {
        id: appCloseTimer
        // Espera os cartões animarem a saída antes de tirar as entradas.
        interval: Config.notification_panel_ms + 120
        repeat: false
        onTriggered: root.finishAppCloses()
    }

    Process {
        id: imageEncoder
        command: []

        stdout: StdioCollector {
            id: imageEncoderOutput
        }

        onExited: (exitCode, exitStatus) => {
            root.finishImageEncode(exitCode, imageEncoderOutput.text.trim())
        }
    }

    Process {
        id: tempImageCleaner
        command: []
        onExited: root.startTempImageCleanup()
    }

    function indexOf(model, notification) {
        for (let i = 0; i < model.count; ++i) {
            if (model.get(i).modelData === notification)
                return i
        }
        return -1
    }

    // ---- Chegada e atualização ----------------------------------------

    function receive(n): void {
        // Transitória sem como aparecer: não fica guardada em lugar nenhum.
        if (n.transient && !root.popupsAllowed)
            return

        n.tracked = true

        if (n.lastGeneration && root.adoptLastGeneration(n))
            return

        const notification = notificationModel.createObject(root, {
            uid: root.makeUid(),
            createdAt: Date.now(),
            lastGeneration: n.lastGeneration,
            sourceNotification: n,
        })
        root.applySource(notification, n)

        root.all.insert(0, { modelData: notification })
        root.trimHistory()
        root.refreshTray(true)
        if (root.persistenceReady && !n.lastGeneration && root.popupsAllowed)
            root.popups.insert(0, { modelData: notification })
        root.requestImageCapture(notification)
        if (root.persistenceReady)
            historySaveTimer.restart()
    }

    function makeUid(): string {
        return `${Date.now().toString(36)}-${(root.nextUid++).toString(36)}`
    }

    // Copia os dados da origem para a entrada. Devolve se a imagem mudou.
    function applySource(notification, n): bool {
        notification.id = n.id
        notification.summary = n.summary
        notification.body = n.body
        notification.appName = n.appName
        notification.appIcon = n.appIcon
        notification.desktopEntry = n.desktopEntry
        notification.urgency = n.urgency
        notification.hasActionIcons = n.hasActionIcons
        notification.hasInlineReply = n.hasInlineReply
        notification.inlineReplyPlaceholder = n.inlineReplyPlaceholder
        notification.resident = n.resident
        notification.isTransient = n.transient
        notification.hints = n.hints
        notification.expireTimeout = n.expireTimeout
        notification.actions = Array.from(n.actions, action => ({
            identifier: action.identifier,
            text: root.actionLabel(action),
        }))
        notification.iconSource = root.fallbackIcon(notification.appIcon, notification.desktopEntry, notification.appName)

        // Sem imagem, um app_icon que é arquivo (e não nome de ícone do tema)
        // costuma ser a foto do remetente: vale como imagem.
        const image = root.resolveImage(n.image)
            || (root.isIconName(n.appIcon) ? "" : root.resolveImage(n.appIcon))
        if (image === notification.sourceImage && (notification.image || !image))
            return false

        notification.sourceImage = image
        notification.image = image
        notification.imageBase64 = ""
        notification.imageMimeType = "image/png"
        return true
    }

    function actionLabel(action): string {
        const text = String(action.text ?? "").trim()
        if (text && text !== action.identifier)
            return text
        return action.identifier === "default" ? "Abrir" : (text || action.identifier)
    }

    // Uma notificação que voltou depois de um reload reencontra a entrada que
    // já está no histórico, em vez de aparecer duplicada.
    function adoptLastGeneration(n): bool {
        for (let i = 0; i < root.all.count; ++i) {
            const notification = root.all.get(i).modelData
            if (root.sameNotification(notification, n)) {
                root.adopt(notification, n)
                return true
            }
        }
        return false
    }

    function sameNotification(notification, n): bool {
        return !notification.sourceNotification
            && notification.id === n.id
            && notification.appName === n.appName
            && notification.summary === n.summary
            && notification.body === n.body
    }

    function adopt(notification, n): void {
        notification.sourceNotification = n
        notification.lastGeneration = true
        // A imagem já copiada continua valendo.
        const image = notification.image
        const imageBase64 = notification.imageBase64
        const imageMimeType = notification.imageMimeType
        root.applySource(notification, n)
        if (imageBase64) {
            notification.image = image
            notification.imageBase64 = imageBase64
            notification.imageMimeType = imageMimeType
        } else {
            root.requestImageCapture(notification)
        }
        root.refreshTray(false)
    }

    function scheduleSourceUpdate(notification): void {
        if (root.pendingSourceUpdates.indexOf(notification) < 0)
            root.pendingSourceUpdates.push(notification)
        Qt.callLater(root.flushSourceUpdates)
    }

    // O app substituiu a notificação: ela recebe os dados novos, sobe para o
    // topo e volta a aparecer, como uma notificação recém-chegada.
    function flushSourceUpdates(): void {
        const updates = root.pendingSourceUpdates.splice(0)
        let changed = false
        for (const notification of updates) {
            const source = notification.sourceNotification
            const row = root.indexOf(root.all, notification)
            if (!source || row < 0)
                continue

            const imageChanged = root.applySource(notification, source)
            notification.createdAt = Date.now()
            if (row > 0)
                root.all.move(row, 0, 1)
            if (imageChanged)
                root.requestImageCapture(notification)

            if (root.persistenceReady && root.popupsAllowed) {
                const popupRow = root.indexOf(root.popups, notification)
                if (popupRow < 0)
                    root.popups.insert(0, { modelData: notification })
                else
                    notification.popupToken += 1
            }
            changed = true
        }

        if (changed) {
            root.refreshTray(true)
            if (root.persistenceReady)
                historySaveTimer.restart()
        }
    }

    // ---- Imagens --------------------------------------------------------

    function isIconName(value): bool {
        const text = String(value ?? "").trim()
        return text.length > 0 && !text.startsWith("/") && !text.startsWith("~/")
            && !/^[a-z][a-z0-9+.-]*:/i.test(text)
    }

    // Converte o que o app mandou (URL, caminho ou nome de ícone) numa fonte
    // que o Image carrega.
    function resolveImage(value): string {
        let text = String(value ?? "").trim()
        if (!text)
            return ""
        // O Quickshell entrega o hint image-path como image://icon/<valor>.
        // Quando o valor é um arquivo, ele vira um arquivo de fato, para ser
        // copiado antes que o app o apague.
        if (text.startsWith("image://icon/")) {
            const inner = text.slice("image://icon/".length)
            if (inner.startsWith("/") || inner.startsWith("file://"))
                text = inner
        }
        if (/^[a-z][a-z0-9+.-]*:/i.test(text))
            return text
        let path = text
        if (path.startsWith("~/"))
            path = Quickshell.env("HOME") + path.slice(1)
        if (path.startsWith("/"))
            return "file://" + path.split("/").map(part => encodeURIComponent(part)).join("/")
        return Quickshell.iconPath(text, true)
    }

    // Ícone do app: o app_icon por nome, senão o do arquivo .desktop.
    function fallbackIcon(appIcon, desktopEntry, appName): string {
        if (root.isIconName(appIcon)) {
            const icon = Quickshell.iconPath(String(appIcon).trim(), true)
            if (icon)
                return icon
        }
        for (const name of [desktopEntry, appName]) {
            const id = String(name ?? "").trim()
            if (!id)
                continue
            const entryIcon = DesktopEntries.heuristicLookup(id)?.icon ?? ""
            const icon = entryIcon ? Quickshell.iconPath(entryIcon, true) : ""
            if (icon)
                return icon
        }
        return ""
    }

    // Só precisam ser copiadas as imagens que podem sumir: as do serviço de
    // notificações (somem com a notificação ou num reinício do shell),
    // arquivos temporários e endereços remotos. Ícones do tema e arquivos do
    // sistema ficam onde estão.
    function needsCapture(image): bool {
        if (!image || image.startsWith("data:"))
            return false
        if (image.startsWith("image://"))
            return image.startsWith("image://qsimage/")
        if (image.startsWith("file:///usr/") || image.startsWith("file:///nix/")
                || image.startsWith("file:///run/current-system/"))
            return false
        return true
    }

    function requestImageCapture(notification): void {
        if (!notification || notification.imageBase64 || !root.needsCapture(notification.image))
            return
        if (root.indexOf(root.imageCaptures, notification) >= 0)
            return
        root.imageCaptures.append({ modelData: notification })
    }

    function dropImageCapture(notification): void {
        const row = root.indexOf(root.imageCaptures, notification)
        if (row >= 0)
            root.imageCaptures.remove(row)
    }

    // A imagem não carregou (arquivo apagado, serviço já sem ela): o cartão
    // passa a mostrar o ícone do app.
    function imageCaptureFailed(notification): void {
        root.dropImageCapture(notification)
        if (!notification || notification.imageBase64 || root.indexOf(root.all, notification) < 0)
            return
        notification.image = ""
        root.refreshTray(false)
        if (root.persistenceReady)
            historySaveTimer.restart()
    }

    function captureNotificationImage(notification, filePath): void {
        root.dropImageCapture(notification)
        if (!filePath)
            return

        if (!notification || notification.imageBase64 || root.indexOf(root.all, notification) < 0) {
            root.queueTempImageRemoval(filePath)
            return
        }

        if (root.activeImageEncode?.notification === notification
                || root.pendingImageEncodes.some(job => job.notification === notification)) {
            root.queueTempImageRemoval(filePath)
            return
        }

        root.pendingImageEncodes.push({
            notification: notification,
            filePath: filePath,
            image: notification.image
        })
        root.startNextImageEncode()
    }

    function queueTempImageRemoval(filePath): void {
        if (!filePath)
            return
        root.pendingTempRemovals.push(filePath)
        root.startTempImageCleanup()
    }

    function startNextImageEncode(): void {
        if (imageEncoder.running || root.activeImageEncode || root.pendingImageEncodes.length === 0)
            return

        root.activeImageEncode = root.pendingImageEncodes.shift()
        imageEncoder.command = [
            "base64",
            "-w0",
            "--",
            root.activeImageEncode.filePath
        ]
        imageEncoder.running = true
    }

    function finishImageEncode(exitCode, imageBase64): void {
        const job = root.activeImageEncode
        root.activeImageEncode = null
        // Descarta o resultado se a imagem mudou enquanto era copiada.
        if (exitCode === 0 && imageBase64 && job
                && root.indexOf(root.all, job.notification) >= 0
                && job.notification.image === job.image) {
            const notification = job.notification
            notification.imageBase64 = imageBase64
            notification.imageMimeType = "image/png"
            notification.image = `data:image/png;base64,${imageBase64}`
            root.imagePersistenceVersion += 1
            root.refreshTray(false)
            root.pendingImageCleanup.push({
                filePath: job.filePath,
                version: root.imagePersistenceVersion
            })
            if (persistenceReady)
                historySaveTimer.restart()
        } else {
            if (exitCode !== 0)
                console.warn("Could not encode notification image as base64")
            if (job)
                root.queueTempImageRemoval(job.filePath)
        }

        root.startNextImageEncode()
    }

    // ---- Histórico em disco -----------------------------------------------

    function loadHistory(contents): void {
        let records = []
        if (contents.trim()) {
            try {
                const data = JSON.parse(contents)
                records = Array.isArray(data) ? data : data.notifications
                if (!Array.isArray(records))
                    records = []
            } catch (error) {
                console.warn("Invalid notification history JSON; starting with an empty history:", error)
            }
        }

        root.restoredNotifications = records.slice(0, root.historyLimit).map(record => {
            if (!record || typeof record !== "object")
                return null

            const savedHints = record.hints ?? ({})
            const imageBase64 = String(record.imageBase64 ?? "")
            const imageMimeType = String(record.imageMimeType ?? "image/png")
            const savedImage = String(record.image ?? "")
            const hints = {
                category: String(savedHints.category ?? ""),
                sender: String(savedHints.sender ?? ""),
                "sender-name": String(savedHints["sender-name"] ?? ""),
                account: String(savedHints.account ?? ""),
                "conversation-id": String(savedHints["conversation-id"] ?? ""),
                "chat-id": String(savedHints["chat-id"] ?? "")
            }
            const appIcon = String(record.appIcon ?? "")
            const desktopEntry = String(record.desktopEntry ?? "")
            const appName = String(record.appName ?? "")
            // Imagens do serviço não sobrevivem a um reinício do shell.
            const image = imageBase64
                ? `data:${imageMimeType};base64,${imageBase64}`
                : (savedImage.startsWith("image://qsimage/") ? "" : savedImage)
            return notificationModel.createObject(root, {
                uid: root.makeUid(),
                id: Number(record.id) || 0,
                image: image,
                sourceImage: imageBase64 ? "" : image,
                imageBase64: imageBase64,
                imageMimeType: imageMimeType,
                iconSource: root.fallbackIcon(appIcon, desktopEntry, appName),
                summary: String(record.summary ?? ""),
                body: String(record.body ?? ""),
                appName: appName,
                appIcon: appIcon,
                desktopEntry: desktopEntry,
                urgency: Number(record.urgency) || 0,
                hasActionIcons: false,
                hasInlineReply: false,
                inlineReplyPlaceholder: "",
                lastGeneration: false,
                isTransient: false,
                actions: [],
                resident: false,
                hints: hints,
                expireTimeout: 0,
                createdAt: Number(record.createdAt) || Date.now(),
                sourceNotification: null
            })
        }).filter(notification => notification !== null)

        root.historyLoaded = true
        root.finishPersistenceLoad()
    }

    function finishPersistenceLoad(): void {
        if (root.persistenceReady || !root.historyLoaded)
            return

        const live = []
        for (let i = 0; i < root.all.count; ++i)
            live.push(root.all.get(i).modelData)

        // Notificações que voltaram de um reload antes do histórico carregar
        // ficam com a data e a imagem já guardadas, sem duplicar a entrada.
        const notifications = live.slice()
        for (const restored of root.restoredNotifications) {
            const match = live.find(notification => notification.lastGeneration
                && notification.id === restored.id
                && notification.appName === restored.appName
                && notification.summary === restored.summary
                && notification.body === restored.body)
            if (match) {
                match.createdAt = restored.createdAt
                if (restored.imageBase64 && !match.imageBase64) {
                    root.dropImageCapture(match)
                    match.image = restored.image
                    match.imageBase64 = restored.imageBase64
                    match.imageMimeType = restored.imageMimeType
                }
                restored.destroy()
                continue
            }
            notifications.push(restored)
        }
        notifications.sort((left, right) => right.createdAt - left.createdAt)

        root.all.clear()
        for (const notification of notifications)
            root.all.append({ modelData: notification })

        root.refreshTray(true)
        root.popups.clear()
        if (root.popupsAllowed) {
            // As que chegaram enquanto o histórico carregava aparecem agora;
            // as que só voltaram de um reload, não.
            for (let i = root.all.count - 1; i >= 0; --i) {
                const notification = root.all.get(i).modelData
                if (notification.sourceNotification && !notification.lastGeneration)
                    root.popups.insert(0, { modelData: notification })
            }
        }
        for (const notification of notifications)
            root.requestImageCapture(notification)

        root.restoredNotifications = []
        root.persistenceReady = true
        historySaveTimer.restart()
    }

    function notificationSnapshot(notification): var {
        const hints = notification.hints ?? ({})
        return {
            id: notification.id,
            // The data URL can be reconstructed from imageBase64 on load; do
            // not duplicate the PNG payload in the JSON record.
            image: notification.imageBase64 ? "" : notification.image,
            imageBase64: notification.imageBase64,
            imageMimeType: notification.imageMimeType,
            summary: notification.summary,
            body: notification.body,
            appName: notification.appName,
            appIcon: notification.appIcon,
            desktopEntry: notification.desktopEntry,
            urgency: notification.urgency,
            createdAt: notification.createdAt,
            hints: {
                category: String(hints.category ?? ""),
                sender: String(hints.sender ?? ""),
                "sender-name": String(hints["sender-name"] ?? ""),
                account: String(hints.account ?? ""),
                "conversation-id": String(hints["conversation-id"] ?? ""),
                "chat-id": String(hints["chat-id"] ?? "")
            }
        }
    }

    function saveHistory(): void {
        if (!root.persistenceReady || !root.persistenceAvailable)
            return

        const records = []
        for (let i = 0; i < root.all.count && records.length < root.historyLimit; ++i) {
            const notification = root.all.get(i).modelData
            if (!notification.isTransient)
                records.push(root.notificationSnapshot(notification))
        }
        root.historyWriteVersions.push(root.imagePersistenceVersion)
        historyFile.setText(JSON.stringify({ schemaVersion: 1, notifications: records }, null, 2))
    }

    function onHistorySaved(): void {
        historySaveTimer.interval = 400
        const savedImageVersion = root.historyWriteVersions.length > 0
            ? root.historyWriteVersions.shift()
            : 0
        const remaining = []
        for (const image of root.pendingImageCleanup) {
            if (image.version <= savedImageVersion)
                root.pendingTempRemovals.push(image.filePath)
            else
                remaining.push(image)
        }
        root.pendingImageCleanup = remaining
        root.startTempImageCleanup()

        if (root.pendingImageCleanup.length > 0)
            historySaveTimer.restart()
    }

    function onHistorySaveFailed(error): void {
        console.warn("Could not save notification history:", error)
        if (root.historyWriteVersions.length > 0)
            root.historyWriteVersions.shift()
        // Keep temporary images until a later successful write can prove the
        // corresponding base64 payload reached the history file.
        historySaveTimer.interval = 3000
        historySaveTimer.restart()
    }

    function startTempImageCleanup(): void {
        if (tempImageCleaner.running || root.pendingTempRemovals.length === 0)
            return

        const paths = root.pendingTempRemovals.splice(0)
        const command = ["rm", "-f", "--"]
        for (const path of paths)
            command.push(path)
        tempImageCleaner.command = command
        tempImageCleaner.running = true
    }

    // Mantém o histórico no limite: as mais antigas saem.
    function trimHistory(): void {
        let kept = 0
        for (let i = 0; i < root.all.count; ++i) {
            const notification = root.all.get(i).modelData
            if (notification.isTransient)
                continue
            if (++kept > root.historyLimit) {
                root.detach(notification, true)
                --i
            }
        }
    }

    // ---- Bandeja ------------------------------------------------------------

    function messageGroupKey(notification) {
        const hints = notification.hints ?? ({})
        const category = String(hints.category ?? "").trim().toLowerCase()
        const hasMessageCategory = category.startsWith("im.")
            || category === "message"
            || category === "messages"
        // Some messaging clients omit category and conversation hints. In
        // that case use the repeated sender + app identity requested by the
        // user. An explicit non-message category is kept as an ordinary row.
        if (category && !hasMessageCategory)
            return ""

        const sender = [hints.sender, hints["sender-name"], notification.summary]
            .map(value => String(value ?? "").trim())
            .find(value => value.length > 0)?.toLowerCase() ?? ""
        const app = String(notification.desktopEntry || notification.appName || "").trim().toLowerCase()
        if (!sender || !app)
            return ""

        const origin = [hints.account, hints["conversation-id"], hints["chat-id"]]
            .map(value => String(value ?? "").trim())
            .find(value => value.length > 0)?.toLowerCase() ?? ""
        return `message|${app}|${sender}|${origin}`
    }

    function refreshTray(allowReorder: bool): void {
        const entries = []
        const byKey = new Map()

        // Notificações comuns ficam em linhas individuais; só mensagens do
        // mesmo app, remetente e conversa são agrupadas. As transitórias só
        // existem como popup.
        for (let i = 0; i < all.count; ++i) {
            const notification = all.get(i).modelData
            if (notification.isTransient)
                continue
            const key = messageGroupKey(notification)
            let entry = key ? byKey.get(key) : null
            if (!entry) {
                entry = {
                    key: key || `notification:${notification.uid}`,
                    avatarSource: notification.image || "",
                    notifications: [],
                    bodyParts: []
                }
                entries.push(entry)
                if (key)
                    byKey.set(key, entry)
            }
            if (!entry.avatarSource && notification.image)
                entry.avatarSource = notification.image
            entry.notifications.push(notification)
            if (notification.body)
                entry.bodyParts.unshift(notification.body)
        }

        // Sincroniza as linhas por chave em vez de reconstruir o modelo:
        // delegates estáveis preservam as animações em andamento.
        const nextKeys = new Set(entries.map(entry => entry.key))
        for (let row = tray.count - 1; row >= 0; --row) {
            const current = tray.get(row)
            if (nextKeys.has(current.key))
                continue
            const group = current.group
            tray.remove(row)
            group.destroy(root.destroyDelayMs)
        }

        for (let target = 0; target < entries.length; ++target) {
            const entry = entries[target]
            const displayBody = entry.bodyParts.join("\n")
            let row = -1
            for (let i = 0; i < tray.count; ++i) {
                if (tray.get(i).key === entry.key) {
                    row = i
                    break
                }
            }

            if (row < 0) {
                tray.insert(Math.min(target, tray.count), {
                    key: entry.key,
                    group: groupComponent.createObject(root, {
                        key: entry.key,
                        notifications: entry.notifications,
                        avatarSource: entry.avatarSource,
                        displayBody: displayBody
                    })
                })
                continue
            }

            const group = tray.get(row).group
            if (!sameNotifications(group.notifications, entry.notifications))
                group.notifications = entry.notifications
            if (group.avatarSource !== entry.avatarSource)
                group.avatarSource = entry.avatarSource
            if (group.displayBody !== displayBody)
                group.displayBody = displayBody
            if (allowReorder && row !== target)
                tray.move(row, target, 1)
        }
    }

    function sameNotifications(left, right): bool {
        if (!left || left.length !== right.length)
            return false
        for (let i = 0; i < right.length; ++i) {
            if (left[i] !== right[i])
                return false
        }
        return true
    }

    function groupOf(notification) {
        for (let i = 0; i < tray.count; ++i) {
            const group = tray.get(i).group
            if (group.notifications.indexOf(notification) >= 0)
                return group
        }
        return null
    }

    // ---- Popups e remoção ---------------------------------------------------

    function clearPopups(): void {
        const transients = []
        for (let i = 0; i < popups.count; ++i) {
            const notification = popups.get(i).modelData
            if (notification.isTransient)
                transients.push(notification)
        }
        popups.clear()
        for (const notification of transients)
            detach(notification, false)
    }

    function dismissPopup(notification) {
        const index = indexOf(root.popups, notification)
        if (index >= 0)
            root.popups.remove(index)
        // Uma transitória deixa de existir quando o popup some.
        if (notification?.isTransient && indexOf(root.all, notification) >= 0)
            detach(notification, false)
    }

    function expirePopup(notification): bool {
        // The view can race with the timer event by a frame. Treat the model's
        // hover state as the source of truth before removing the popup row.
        if (!notification || notification.popupHovered)
            return false

        root.dismissPopup(notification)
        return true
    }

    // Tira a notificação dos modelos e agenda a destruição do objeto.
    function detach(notification, dismissRemote: bool): bool {
        const popupIndex = indexOf(root.popups, notification)
        if (popupIndex >= 0)
            root.popups.remove(popupIndex)
        root.dropImageCapture(notification)

        const index = indexOf(root.all, notification)
        if (index < 0)
            return false

        root.all.remove(index)
        const source = notification.sourceNotification
        notification.sourceNotification = null
        if (dismissRemote && source)
            source.dismiss()
        notification.destroy(root.destroyDelayMs)
        return true
    }

    // O app fechou a notificação. O popup sai na hora; na bandeja, o cartão
    // anima a saída (se o grupo não tiver outras mensagens) e a entrada sai
    // logo depois.
    function closedByApp(notification): void {
        if (indexOf(root.all, notification) < 0)
            return

        const popupIndex = indexOf(root.popups, notification)
        if (popupIndex >= 0)
            root.popups.remove(popupIndex)

        const group = groupOf(notification)
        if (group && group.notifications.length === 1 && root.trayOpen) {
            group.closeRequested = true
            if (root.pendingAppCloses.indexOf(notification) < 0)
                root.pendingAppCloses.push(notification)
            appCloseTimer.restart()
            return
        }

        if (detach(notification, false)) {
            root.refreshTray(false)
            if (persistenceReady)
                historySaveTimer.restart()
        }
    }

    function finishAppCloses(): void {
        const notifications = root.pendingAppCloses.splice(0)
        let changed = false
        for (const notification of notifications) {
            if (detach(notification, false))
                changed = true
        }
        if (changed) {
            root.refreshTray(false)
            if (persistenceReady)
                historySaveTimer.restart()
        }
    }

    function dismissNotification(notification): void {
        dismissNotificationGroup([notification])
    }

    function dismissNotificationGroup(notifications): void {
        let changed = false
        for (const notification of Array.from(notifications ?? [])) {
            if (notification && detach(notification, true))
                changed = true
        }

        if (changed) {
            root.refreshTray(false)
            if (persistenceReady)
                historySaveTimer.restart()
        }
    }

    function clearAll(): void {
        clearPopups()
        if (all.count === 0)
            return

        // Pede que cada cartão visível anime a saída primeiro; o histórico só
        // é removido depois que os delegates terminam.
        for (let i = 0; i < tray.count; ++i)
            tray.get(i).group.exitRequested = true
        clearAllTimer.restart()
    }

    function finishClearAll(): void {
        const notifications = []
        for (let i = 0; i < all.count; ++i)
            notifications.push(all.get(i).modelData)
        const groups = []
        for (let i = 0; i < tray.count; ++i)
            groups.push(tray.get(i).group)

        // Limpa os modelos e dispensa as notificações remotas para que o
        // servidor não mantenha entradas ativas obsoletas.
        popups.clear()
        all.clear()
        tray.clear()
        imageCaptures.clear()
        root.pendingAppCloses = []
        for (const group of groups)
            group.destroy(root.destroyDelayMs)
        for (const notification of notifications) {
            const source = notification.sourceNotification
            notification.sourceNotification = null
            if (source)
                source.dismiss()
            notification.destroy(root.destroyDelayMs)
        }
        if (persistenceReady)
            historySaveTimer.restart()
    }

    Timer {
        id: clearAllTimer
        interval: Config.notification_panel_ms + 120
        repeat: false
        onTriggered: root.finishClearAll()
    }

    // ---- Ações --------------------------------------------------------------

    function activateAction(notification, identifier): bool {
        const source = notification?.sourceNotification
        if (!source)
            return false

        const action = Array.from(source.actions).find(candidate => candidate.identifier === identifier)
        if (!action)
            return false

        action.invoke()
        return true
    }

    function sendInlineReply(notification, replyText): bool {
        const source = notification?.sourceNotification
        if (!source || !notification.hasInlineReply || !replyText.trim())
            return false

        source.sendInlineReply(replyText)
        return true
    }

    function init(): void {
        if (persistenceStarted)
            return
        persistenceStarted = true
        prepareUserdata.running = true
    }

    Component {
        id: notificationModel
        NotificationEntry {}
    }

    Component {
        id: groupComponent
        NotificationGroup {}
    }
}
