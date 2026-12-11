pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick

// Preferências do usuário, persistidas em userdata/preferences.json.
//
// Cada categoria é um objeto com propriedades reais, então o resto do shell
// simplesmente faz binding nelas (ex.: `Preferences.bar.height`). O esquema em
// `categories` descreve as mesmas chaves para a janela de configurações:
// rótulo, tipo de controle e limites. Os valores padrão são os declarados nos
// objetos abaixo.
//
// Qualquer mudança é gravada no arquivo; editar o arquivo à mão também é
// refletido no shell em tempo real.
Singleton {
    id: root

    readonly property string path: Quickshell.shellDir + "/userdata/preferences.json"
    readonly property int schemaVersion: 2

    readonly property QtObject user: QtObject {
        // Vazio = nome de login ($USER).
        property string displayName: ""
        // Vazio = ícone do AccountsService.
        property string avatar: ""
        property string terminal: "alacritty"
    }

    readonly property QtObject appearance: QtObject {
        // Id de um tema de Themes.qml.
        property string theme: Themes.defaultId
        // Leva o modo claro/escuro do tema aos aplicativos (GTK, Qt/KDE,
        // navegadores); veja scripts/system-theme.sh.
        property bool syncSystem: true
        // Esquemas de cores do KDE usados em cada modo. Vazio = o último
        // usado naquele modo (ou BreezeDark/BreezeLight).
        property string systemSchemeDark: ""
        property string systemSchemeLight: ""
        // Sombra projetada pelas bordas da interface (moldura, barra e
        // painéis) sobre a área das janelas.
        property bool shadows: false
        property int shadowOpacity: 75
        property int shadowSize: 16
        // Velocidade das animações do shell: "slow", "normal" ou "fast"
        // (multiplica as durações; veja Config.ms).
        property string animationSpeed: "normal"
    }

    readonly property QtObject bar: QtObject {
        property int height: 50
        property int cornerRadius: 12
        // Modo moldura: a barra vira a faixa de cima de uma moldura em volta
        // da tela. Desligado, a barra flutua.
        property bool frameEnabled: false
        property int frameThickness: 8
        property int frameCornerRadius: 16
        // Raio das curvas da silhueta dos painéis que brotam da barra.
        property int panelCurve: 30
        // Exibe uma barra reduzida (lançador, workspaces e relógio) nos
        // monitores secundários.
        property bool showOnAllScreens: false
        property bool workspacesShowAll: true
        property int workspacesMax: 7
        // "numbers", "roman" ou "japanese".
        property string workspaceLabels: "japanese"
        // "auto", "NVIDIA", "GENERIC" ou "NONE".
        property string gpuType: "NVIDIA"
    }

    readonly property QtObject behavior: QtObject {
        property string primaryScreen: "DP-2"
        property bool focusUrgentWindows: true
        // Doca de janelas: "hidden" (só ao encostar o cursor na borda de
        // baixo) ou "smart" (sempre visível enquanto nenhuma janela a cobre).
        property string dockMode: "smart"
        // Letras da música tocando (lrclib.net) no cartão de mídia.
        property bool lyrics: true
        // Letra à mostra no cartão de música do painel secundário (botão de
        // microfone no cartão).
        property bool lyricsVisible: true
        // Jogos instalados da Steam na busca do lançador.
        property bool launcherSteam: true
    }

    // Painel de widgets nos monitores secundários (enquanto a workspace deles
    // está vazia): ligado/desligado e os widgets, na ordem de cima para baixo
    // (ids de WidgetCatalog).
    readonly property QtObject widgets: QtObject {
        property bool enabled: true
        property var order: WidgetCatalog.defaultOrder
    }

    readonly property QtObject lock: QtObject {
        property bool blur: true
        // Ao bloquear, cada monitor vai para uma workspace vazia. Desligado, a
        // workspace atual fica atrás do bloqueio, o que exige o desfoque.
        property bool hideWorkspace: true
        // Esconde a barra e a moldura enquanto bloqueado. Só vale com
        // "Ocultar workspace" (sem ela, a interface sempre aparece).
        property bool hideInterface: true
        // Nome e foto do usuário no cartão de login.
        property bool showUser: true
        // Notificações na tela de bloqueio só mostram o aplicativo.
        property bool notificationPrivacy: false

        // Regras entre as opções: sem desfoque, a workspace tem de ser
        // ocultada (os aplicativos ficariam à mostra); com a workspace à
        // mostra, "Ocultar interface" não se aplica. Rodam a cada mudança e
        // depois de ler o arquivo.
        function enforceRules(): void {
            if (!blur)
                hideWorkspace = true
            if (!hideWorkspace)
                hideInterface = false
        }

        onBlurChanged: enforceRules()
        onHideWorkspaceChanged: enforceRules()
    }

    readonly property QtObject notifications: QtObject {
        property bool doNotDisturb: false
        // "center" ou "right".
        property string popupPosition: "center"
        property int popupWidth: 470
    }

    readonly property QtObject weather: QtObject {
        // Id de um serviço de Weather.providers.
        property string provider: "openweathermap"
        property string apiKey: ""
        // "manual" (cidade escolhida na busca) ou "auto" (aproximada pelo IP).
        property string locationMode: "manual"
        // Local em uso. No modo automático é o último detectado.
        property string locationName: ""
        property string locationState: ""
        property string locationCountry: ""
        property real latitude: 0
        property real longitude: 0
        property string language: "pt_br"
    }

    readonly property var groups: ({
        user: root.user,
        appearance: root.appearance,
        bar: root.bar,
        behavior: root.behavior,
        widgets: root.widgets,
        lock: root.lock,
        notifications: root.notifications,
        weather: root.weather
    })

    // Esquema exibido pela janela de configurações. Tipos: "bool", "int",
    // "number", "choice", "text", "theme" (um tema de Themes.qml) e "order"
    // (lista ordenada de valores distintos de `options`; as opções podem
    // trazer `glyph` e `description`). Texto com
    // `secret` é mascarado; seções com `hidden` só existem no arquivo. `enabledWhen` e `visibleWhen` nomeiam uma chave
    // booleana da mesma categoria; `optionsFrom: "screens"` lista os monitores.
    readonly property var categories: [
        {
            id: "user",
            label: "Usuário",
            glyph: "",
            description: "Como você aparece no shell e os aplicativos que ele abre.",
            sections: [
                {
                    title: "Perfil",
                    settings: [
                        { key: "displayName", type: "text", label: "Nome exibido",
                          description: "Mostrado na tela de bloqueio.",
                          placeholder: Quickshell.env("USER") ?? "" },
                        { key: "avatar", type: "text", label: "Foto",
                          description: "Caminho de uma imagem. Vazio usa a foto da conta do sistema.",
                          placeholder: "/var/lib/AccountsService/icons/" + (Quickshell.env("USER") ?? "") }
                    ]
                },
                {
                    title: "Aplicativos",
                    settings: [
                        { key: "terminal", type: "text", label: "Terminal",
                          description: "Comando usado pelo lançador para apps de terminal.",
                          placeholder: "alacritty" }
                    ]
                }
            ]
        },
        {
            id: "appearance",
            label: "Aparência",
            glyph: "\uf53f",
            description: "Cores e sombra do shell: barra, painéis, notificações e tela de bloqueio.",
            sections: [
                {
                    title: "Tema",
                    settings: [
                        { key: "theme", type: "theme", label: "Tema de cores",
                          description: "A troca é animada e vale na hora para todos os monitores." }
                    ]
                },
                {
                    title: "Aplicativos",
                    settings: [
                        { key: "syncSystem", type: "bool", label: "Seguir o tema",
                          description: "Aplicativos GTK e Qt/KDE (Dolphin), Firefox e outros navegadores ficam claros ou escuros junto com o tema." },
                        { key: "systemSchemeDark", type: "text", label: "Esquema escuro",
                          description: "Esquema de cores do KDE para temas escuros. Vazio usa o último escolhido (ou BreezeDark).",
                          placeholder: "Automático", enabledWhen: "syncSystem" },
                        { key: "systemSchemeLight", type: "text", label: "Esquema claro",
                          description: "Esquema de cores do KDE para temas claros. Vazio usa o último escolhido (ou BreezeLight).",
                          placeholder: "Automático", enabledWhen: "syncSystem" }
                    ]
                },
                {
                    title: "Animações",
                    settings: [
                        { key: "animationSpeed", type: "choice", label: "Velocidade",
                          description: "Duração das transições do shell: painéis, menus, botões e widgets.",
                          options: [
                              { value: "slow", label: "Lentas" },
                              { value: "normal", label: "Médias" },
                              { value: "fast", label: "Rápidas" }
                          ] }
                    ]
                },
                {
                    title: "Sombra",
                    settings: [
                        { key: "shadows", type: "bool", label: "Sombra nas bordas",
                          description: "A moldura, a barra e os painéis projetam uma sombra suave sobre as janelas." },
                        { key: "shadowOpacity", type: "int", label: "Intensidade", unit: "%",
                          min: 10, max: 100, step: 5, enabledWhen: "shadows" },
                        { key: "shadowSize", type: "int", label: "Tamanho", unit: "px",
                          description: "Até onde a sombra se espalha.",
                          min: 4, max: 48, step: 2, enabledWhen: "shadows" }
                    ]
                }
            ]
        },
        {
            id: "bar",
            label: "Barra de navegação",
            glyph: "",
            description: "Estilo da barra superior (flutuante ou moldura), workspaces e recursos.",
            sections: [
                {
                    title: "Estilo",
                    settings: [
                        { key: "frameEnabled", type: "bool", label: "Modo moldura",
                          description: "A barra vira a faixa de cima de uma moldura em volta da tela, e as janelas ficam no recorte arredondado do meio. Desligado, a barra flutua." },
                        { key: "frameThickness", type: "int", label: "Espessura da moldura", unit: "px",
                          description: "Laterais e base; o topo é a própria barra.",
                          min: 0, max: 24, step: 1, enabledWhen: "frameEnabled" },
                        { key: "frameCornerRadius", type: "int", label: "Curvatura da moldura", unit: "px",
                          description: "Cantos do recorte onde ficam as janelas.",
                          min: 0, max: 48, step: 1, enabledWhen: "frameEnabled" },
                        { key: "panelCurve", type: "int", label: "Curvatura dos painéis", unit: "px",
                          description: "Curvas da silhueta dos painéis que brotam da barra (menus, lançador, bandeja e notificações): a rampa até a barra, os cantos de baixo e o encaixe na moldura.",
                          min: 8, max: 48, step: 1 }
                    ]
                },
                {
                    title: "Barra",
                    settings: [
                        { key: "showOnAllScreens", type: "bool", label: "Mostrar em todos os monitores",
                          description: "Exibe lançador, workspaces dedicadas e relógio nos monitores secundários." },
                        { key: "height", type: "int", label: "Altura", unit: "px",
                          min: 36, max: 72, step: 2 },
                        { key: "cornerRadius", type: "int", label: "Arredondamento", unit: "px",
                          description: "Cantos da barra flutuante.",
                          min: 0, max: 24, step: 1, enabledWhen: "!frameEnabled" }
                    ]
                },
                {
                    title: "Workspaces",
                    settings: [
                        { key: "workspacesShowAll", type: "bool", label: "Mostrar todas",
                          description: "Exibe também as workspaces vazias." },
                        { key: "workspacesMax", type: "int", label: "Quantidade",
                          description: "Por monitor (1–N no principal, N+1–2N no segundo…).",
                          min: 1, max: 9, step: 1 },
                        { key: "workspaceLabels", type: "choice", label: "Rótulos",
                          options: [
                              { value: "numbers", label: "1 2 3" },
                              { value: "roman", label: "I II III" },
                              { value: "japanese", label: "一 二 三" }
                          ] }
                    ]
                },
                {
                    title: "Recursos do sistema",
                    settings: [
                        { key: "gpuType", type: "choice", label: "Monitorar GPU",
                          options: [
                              { value: "auto", label: "Detectar" },
                              { value: "NVIDIA", label: "NVIDIA" },
                              { value: "GENERIC", label: "AMD/Intel" },
                              { value: "NONE", label: "Nenhuma" }
                          ] }
                    ]
                }
            ]
        },
        {
            id: "behavior",
            label: "Comportamento",
            glyph: "",
            description: "Onde o shell aparece e como ele reage às janelas.",
            sections: [
                {
                    title: "Monitores",
                    settings: [
                        { key: "primaryScreen", type: "choice", optionsFrom: "screens",
                          label: "Monitor principal",
                          description: "Recebe a barra completa, as notificações e o cartão de login." }
                    ]
                },
                {
                    title: "Janelas",
                    settings: [
                        { key: "focusUrgentWindows", type: "bool", label: "Focar janelas urgentes",
                          description: "Vai até a janela que pede atenção (ex.: um link aberto no navegador)." },
                        { key: "dockMode", type: "choice", label: "Doca de janelas",
                          description: "Ícones das janelas da workspace, na borda de baixo. Oculta, aparece ao encostar o cursor na borda; inteligente, fica visível enquanto nenhuma janela a cobre.",
                          options: [
                              { value: "hidden", label: "Sempre oculta" },
                              { value: "smart", label: "Inteligente" }
                          ] }
                    ]
                },
                {
                    title: "Mídia",
                    settings: [
                        { key: "lyrics", type: "bool", label: "Letras das músicas",
                          description: "Letra em estilo karaoke no cartão de música do painel dos monitores secundários (o microfone no cartão mostra e oculta), sincronizada por palavra quando o lrclib.net tem. Envia artista e título da música ao lrclib.net só enquanto a letra está à vista." }
                    ]
                },
                {
                    title: "Letra à mostra",
                    hidden: true,
                    settings: [
                        { key: "lyricsVisible", type: "bool" }
                    ]
                },
                {
                    title: "Lançador",
                    settings: [
                        { key: "launcherSteam", type: "bool", label: "Jogos da Steam",
                          description: "Jogos instalados na busca, com progresso de downloads; ao selecionar um jogo, os detalhes e as conquistas deslizam ao lado. Digite @ para buscar na loja e instalar. A busca com @ e os ícones das conquistas vêm da internet." }
                    ]
                }
            ]
        },
        {
            id: "widgets",
            label: "Widgets",
            glyph: "\uf009",
            description: "Painel sobre o papel de parede dos monitores secundários, visível enquanto a workspace deles está vazia.",
            sections: [
                {
                    title: "Painel",
                    settings: [
                        { key: "enabled", type: "bool", label: "Mostrar o painel",
                          description: "Também pelo botão no canto direito da barra dos monitores secundários. O painel some quando a workspace ganha uma janela." }
                    ]
                },
                {
                    title: "Widgets",
                    settings: [
                        { key: "order", type: "order", label: "Widgets do painel",
                          description: "De cima para baixo. Arraste pela alça ou use as setas para reordenar.",
                          enabledWhen: "enabled",
                          options: WidgetCatalog.list.map(widget => ({
                              value: widget.id, label: widget.label,
                              glyph: widget.glyph, description: widget.description
                          })) }
                    ]
                }
            ]
        },
        {
            id: "lock",
            label: "Tela de bloqueio",
            glyph: "",
            description: "O que fica visível enquanto a sessão está bloqueada.",
            sections: [
                {
                    title: "Fundo",
                    settings: [
                        { key: "blur", type: "bool", label: "Desfocar o fundo",
                          description: "Desfoca o que fica atrás do bloqueio." },
                        { key: "hideWorkspace", type: "bool", label: "Ocultar workspace",
                          description: "Ao bloquear, cada monitor vai para uma workspace vazia. Desligado, os aplicativos da workspace atual ficam atrás do bloqueio, desfocados.",
                          enabledWhen: "blur" },
                        { key: "hideInterface", type: "bool", label: "Ocultar interface",
                          description: "Some com a barra e a moldura enquanto a sessão está bloqueada.",
                          enabledWhen: "hideWorkspace" }
                    ]
                },
                {
                    title: "Login",
                    settings: [
                        { key: "showUser", type: "bool", label: "Exibir usuário",
                          description: "Mostra o nome e a foto do usuário no cartão de login." }
                    ]
                },
                {
                    title: "Notificações",
                    settings: [
                        { key: "notificationPrivacy", type: "bool", label: "Ocultar conteúdo",
                          description: "Mostra só o aplicativo de cada notificação, sem título nem texto." }
                    ]
                }
            ]
        },
        {
            id: "notifications",
            label: "Notificações",
            glyph: "",
            description: "Avisos que aparecem sobre a área de trabalho.",
            sections: [
                {
                    title: "Avisos",
                    settings: [
                        { key: "doNotDisturb", type: "bool", label: "Não perturbe",
                          description: "Guarda as notificações no painel sem exibir popups." }
                    ]
                },
                {
                    title: "Popups",
                    settings: [
                        { key: "popupPosition", type: "choice", label: "Posição",
                          description: "Os popups descem da barra no centro ou encaixados no canto direito.",
                          options: [
                              { value: "center", label: "Centro" },
                              { value: "right", label: "Direita" }
                          ] },
                        { key: "popupWidth", type: "int", label: "Largura", unit: "px",
                          min: 320, max: 760, step: 10 }
                    ]
                }
            ]
        },
        {
            id: "weather",
            label: "Clima",
            glyph: "\uf0c2",
            description: "Serviço e local da previsão. Para buscar uma cidade, use o assistente na bandeja do clima.",
            sections: [
                {
                    title: "Serviço",
                    settings: [
                        // Espelha Weather.providers (config não importa controllers).
                        { key: "provider", type: "choice", label: "Serviço de clima",
                          options: [
                              { value: "openweathermap", label: "OpenWeatherMap" }
                          ] },
                        { key: "apiKey", type: "text", secret: true, label: "Chave da API",
                          description: "Fica só em userdata/preferences.json, fora do git.",
                          placeholder: "Não definida" }
                    ]
                },
                {
                    title: "Local",
                    settings: [
                        { key: "locationMode", type: "choice", label: "Localização",
                          description: "Automática usa a posição aproximada do seu IP (ipinfo.io).",
                          options: [
                              { value: "manual", label: "Cidade" },
                              { value: "auto", label: "Automática" }
                          ] }
                    ]
                },
                {
                    title: "Local escolhido",
                    hidden: true,
                    settings: [
                        { key: "locationName", type: "text" },
                        { key: "locationState", type: "text" },
                        { key: "locationCountry", type: "text" },
                        { key: "latitude", type: "number", min: -90, max: 90 },
                        { key: "longitude", type: "number", min: -180, max: 180 },
                        { key: "language", type: "text" }
                    ]
                }
            ]
        }
    ]

    // Valores declarados acima, capturados antes do primeiro carregamento.
    property var defaults: ({})
    // Chaves do arquivo que este esquema não conhece; são preservadas.
    property var unknownKeys: ({})
    property bool applying: false

    function settingsOf(categoryId: string): var {
        const category = root.categories.find(c => c.id === categoryId)
        const settings = []
        for (const section of category?.sections ?? [])
            settings.push(...section.settings)
        return settings
    }

    function defaultOf(categoryId: string, key: string): var {
        return root.defaults[categoryId]?.[key]
    }

    function set(categoryId: string, key: string, value: var): void {
        const group = root.groups[categoryId]
        const setting = root.settingsOf(categoryId).find(s => s.key === key)
        if (!group || !setting)
            return
        group[key] = root.coerce(setting, value, group[key])
    }

    function reset(categoryId: string, key: string): void {
        root.set(categoryId, key, root.defaultOf(categoryId, key))
    }

    function resetCategory(categoryId: string): void {
        for (const setting of root.settingsOf(categoryId))
            root.reset(categoryId, setting.key)
    }

    function isDefault(categoryId: string, key: string): bool {
        return root.same(root.groups[categoryId]?.[key], root.defaultOf(categoryId, key))
    }

    // Igualdade de valores, inclusive listas (tipo "order").
    function same(a: var, b: var): bool {
        return Array.isArray(a) || Array.isArray(b)
            ? JSON.stringify(a) === JSON.stringify(b)
            : a === b
    }

    // Converte um valor vindo do arquivo ou da interface para o tipo da
    // chave; valores inválidos mantêm `fallback`.
    function coerce(setting: var, value: var, fallback: var): var {
        switch (setting.type) {
        case "bool":
            return typeof value === "boolean" ? value : fallback
        case "int": {
            const number = Number(value)
            if (value === null || value === "" || !Number.isFinite(number))
                return fallback
            return Math.max(setting.min, Math.min(setting.max, Math.round(number)))
        }
        case "number": {
            const number = Number(value)
            if (value === null || value === "" || typeof value === "boolean" || !Number.isFinite(number))
                return fallback
            return Math.max(setting.min ?? -Infinity, Math.min(setting.max ?? Infinity, number))
        }
        case "choice":
            if (typeof value !== "string")
                return fallback
            if (setting.options && !setting.options.some(o => o.value === value))
                return fallback
            return value
        case "theme":
            return typeof value === "string" && Themes.exists(value) ? value : fallback
        case "order": {
            if (!Array.isArray(value))
                return fallback
            const known = setting.options.map(option => option.value)
            // Só valores conhecidos, sem repetição; sempre uma lista nova.
            return value.filter((item, index) =>
                known.includes(item) && value.indexOf(item) === index)
        }
        default:
            return typeof value === "string" ? value : fallback
        }
    }

    // Formato 1 (gravado pelo controller de notificações): chaves soltas.
    function migrate(data: var): var {
        if ((data.schemaVersion ?? 1) >= 2)
            return data

        const legacyNotifications = data.notifications ?? ({})
        const migrated = {
            lock: {
                emptyWorkspace: data.empty_workspace_on_lock,
                blur: data.blur_on_lock,
                notificationPrivacy: legacyNotifications.notifications_lockscreen_full_privacy
            },
            notifications: {
                doNotDisturb: legacyNotifications.doNotDisturb ?? data.doNotDisturb
            }
        }
        for (const key of Object.keys(data)) {
            if (!["schemaVersion", "notifications", "doNotDisturb",
                  "blur_on_lock", "empty_workspace_on_lock"].includes(key))
                migrated[key] = data[key]
        }
        return migrated
    }

    function apply(contents: string): void {
        let data = {}
        let rewrite = false
        if (contents.trim()) {
            try {
                data = JSON.parse(contents)
            } catch (error) {
                console.warn("preferences.json inválido; mantendo os valores atuais:", error)
                return
            }
        } else {
            rewrite = true
        }
        if (!data || typeof data !== "object" || Array.isArray(data))
            data = {}
        if ((data.schemaVersion ?? 1) < root.schemaVersion)
            rewrite = true
        data = root.migrate(data)

        // Nomes antigos da opção de workspace: "emptyWorkspace" (mesmo
        // sentido) e "showWorkspace" (sentido inverso).
        const lockData = data.lock
        if (lockData && typeof lockData === "object" && lockData.hideWorkspace === undefined) {
            if (typeof lockData.emptyWorkspace === "boolean")
                lockData.hideWorkspace = lockData.emptyWorkspace
            else if (typeof lockData.showWorkspace === "boolean")
                lockData.hideWorkspace = !lockData.showWorkspace
            // Grava já com o nome novo.
            rewrite = true
        }

        // "behavior.secondaryWidgets" virou "widgets.enabled".
        const behaviorData = data.behavior
        if (behaviorData && typeof behaviorData === "object"
                && typeof behaviorData.secondaryWidgets === "boolean"
                && data.widgets?.enabled === undefined) {
            data.widgets = Object.assign({}, data.widgets ?? {}, { enabled: behaviorData.secondaryWidgets })
            rewrite = true
        }

        // Tema renomeado: "amethyst" passou a se chamar "onyx".
        if (data.appearance?.theme === "amethyst") {
            data.appearance.theme = "onyx"
            rewrite = true
        }

        const unknown = {}
        for (const key of Object.keys(data)) {
            if (key !== "schemaVersion" && !(key in root.groups))
                unknown[key] = data[key]
        }
        root.unknownKeys = unknown

        root.applying = true
        for (const category of root.categories) {
            const stored = data[category.id] ?? ({})
            const group = root.groups[category.id]
            for (const setting of root.settingsOf(category.id)) {
                const value = stored[setting.key]
                // Chave ausente volta ao padrão.
                group[setting.key] = value === undefined
                    ? root.defaultOf(category.id, setting.key)
                    : root.coerce(setting, value, group[setting.key])
            }
        }
        // Valores lidos do arquivo podem violar as regras entre opções.
        root.lock.enforceRules()
        root.applying = false

        // Regrava se algo lido foi corrigido (tipo, limite ou regra).
        for (const category of root.categories) {
            const stored = data[category.id] ?? ({})
            for (const setting of root.settingsOf(category.id)) {
                if (!root.same(stored[setting.key], root.groups[category.id][setting.key]))
                    rewrite = true
            }
        }

        if (rewrite)
            saveTimer.restart()
    }

    function save(): void {
        const data = Object.assign({}, root.unknownKeys, { schemaVersion: root.schemaVersion })
        for (const category of root.categories) {
            const values = {}
            for (const setting of root.settingsOf(category.id))
                values[setting.key] = root.groups[category.id][setting.key]
            data[category.id] = values
        }
        file.setText(JSON.stringify(data, null, 2) + "\n")
    }

    FileView {
        id: file
        path: root.path
        blockLoading: true
        watchChanges: true
        atomicWrites: true
        printErrors: false

        onLoaded: root.apply(file.text())
        onFileChanged: file.reload()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                root.apply("")
            else
                console.warn("Não foi possível ler preferences.json:", FileViewError.toString(error))
        }
        onSaveFailed: error => console.warn("Não foi possível gravar preferences.json:", FileViewError.toString(error))
    }

    Timer {
        id: saveTimer
        interval: 250
        onTriggered: root.save()
    }

    function scheduleSave(): void {
        if (!root.applying)
            saveTimer.restart()
    }

    Component.onCompleted: {
        const defaults = {}
        for (const category of root.categories) {
            const group = root.groups[category.id]
            defaults[category.id] = {}
            for (const setting of root.settingsOf(category.id)) {
                defaults[category.id][setting.key] = group[setting.key]
                group[setting.key + "Changed"].connect(root.scheduleSave)
            }
        }
        root.defaults = defaults
        // Com blockLoading, text() já devolve o conteúdo do disco.
        root.apply(file.text())
    }
}
