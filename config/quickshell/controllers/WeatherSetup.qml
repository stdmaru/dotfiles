pragma Singleton

import qs.config
import qs.controllers
import Quickshell
import QtQuick

// Assistente de configuração do clima, em diálogos encadeados:
//   1. Serviço: qual provedor e, se ele exigir, a chave (validada na API).
//   2. Localização: buscar uma cidade ou detectar pelo IP.
//   3. Confirmação: escolher entre os resultados da busca, ou conferir o
//      local detectado, e salvar.
// Nada é gravado até o último passo; "Voltar" preserva o que foi digitado.
Singleton {
    id: root

    readonly property string glyph: ""

    // Com um serviço já configurado, o assistente começa na localização; o
    // serviço só é trocado pelo botão "Alterar".
    function open(): void {
        const prefs = Preferences.weather
        const draft = {
            provider: Weather.provider.key,
            apiKey: prefs.apiKey,
            mode: prefs.locationMode,
            query: prefs.locationMode === "manual" ? prefs.locationName : "",
            results: [],
            place: "0",
            detected: null,
            // Abriu direto na localização: "Voltar" lá vira "Cancelar".
            startedAtLocation: Weather.hasApiKey
        }
        if (draft.startedAtLocation)
            root.showLocation(draft)
        else
            root.showService(draft)
    }

    function showService(draft: var): void {
        const provider = Weather.providerById(draft.provider) ?? Weather.provider
        Dialogs.showForm({
            title: "Serviço de clima",
            icon: root.glyph,
            message: "Escolha de onde vêm a previsão e a condição atual.",
            fields: [
                {
                    key: "provider",
                    type: "choice",
                    value: draft.provider,
                    options: Weather.providers.map(p => ({
                        value: p.key, label: p.name, description: p.description
                    }))
                },
                {
                    key: "apiKey",
                    type: "password",
                    label: "Chave da API",
                    placeholder: "Cole a chave aqui",
                    value: draft.apiKey,
                    description: `${provider.apiKeyHint} <a href="${provider.apiKeyUrl}">Criar uma chave</a>`,
                    visibleWhen: { key: "provider",
                                   values: Weather.providers.filter(p => p.needsApiKey).map(p => p.key) }
                }
            ],
            options: [
                { text: "Cancelar", value: "cancel", role: "normal" },
                { text: "Continuar", value: "next", role: "primary" }
            ],
            validate: (value, values, done) => {
                const chosen = Weather.providerById(values.provider)
                if (!chosen?.needsApiKey) {
                    done("")
                    return
                }
                chosen.validateKey(values.apiKey.trim(), (ok, error) => done(ok ? "" : error))
            },
            accept: (value, values) => {
                if (value !== "next")
                    return
                draft.provider = values.provider
                draft.apiKey = values.apiKey.trim()
                root.showLocation(draft)
            }
        })
    }

    function showLocation(draft: var): void {
        const provider = Weather.providerById(draft.provider)
        Dialogs.showForm({
            title: "Localização",
            icon: "\uf041",
            message: "De onde você quer ver o clima?",
            fields: [
                {
                    key: "provider",
                    type: "summary",
                    label: "Serviço",
                    glyph: root.glyph,
                    value: provider.name,
                    placeholder: provider.needsApiKey ? "Chave da API definida" : "",
                    action: { text: "Alterar", value: "provider" }
                },
                {
                    key: "mode",
                    type: "choice",
                    value: draft.mode,
                    options: [
                        { value: "manual", label: "Buscar uma cidade", glyph: "",
                          description: "Fica fixa até você trocar." },
                        { value: "auto", label: "Detectar automaticamente", glyph: "",
                          description: "Posição aproximada pelo seu IP (ipinfo.io), conferida a cada hora." }
                    ]
                },
                {
                    key: "query",
                    type: "text",
                    label: "Cidade",
                    placeholder: "Ex.: Curitiba ou Porto, PT",
                    value: draft.query,
                    visibleWhen: { key: "mode", value: "manual" }
                }
            ],
            options: [
                draft.startedAtLocation
                    ? { text: "Cancelar", value: "cancel", role: "normal" }
                    : { text: "Voltar", value: "back", role: "normal" },
                { text: "Continuar", value: "next", role: "primary" }
            ],
            validate: (value, values, done) => {
                if (values.mode === "auto") {
                    Weather.detectLocation((place, error) => {
                        draft.detected = place
                        done(error)
                    })
                    return
                }
                const query = values.query.trim()
                if (!query) {
                    done("Digite o nome de uma cidade.")
                    return
                }
                provider.searchLocations(query, draft.apiKey, (results, error) => {
                    if (error) {
                        done(error)
                        return
                    }
                    if (!results.length) {
                        done(`Nenhum lugar encontrado para "${query}".`)
                        return
                    }
                    draft.results = results
                    draft.place = "0"
                    done("")
                })
            },
            accept: (value, values) => {
                draft.mode = values.mode
                draft.query = values.query
                if (value === "provider") {
                    // Daqui em diante o fluxo é o completo.
                    draft.startedAtLocation = false
                    root.showService(draft)
                } else if (value === "back") {
                    root.showService(draft)
                }
                else if (value === "next")
                    root.showConfirm(draft)
            }
        })
    }

    function showConfirm(draft: var): void {
        const auto = draft.mode === "auto"
        const coords = place => `${Number(place.lat).toFixed(2)}, ${Number(place.lon).toFixed(2)}`

        Dialogs.showForm({
            title: auto ? "Local detectado" : "Escolha o local",
            icon: "\uf041",
            message: auto
                ? `Você está perto de <b>${Weather.placeLabel(draft.detected)}</b>.`
                    + " Se mudar de lugar, o clima acompanha."
                : draft.results.length > 1
                    ? "Mais de um lugar tem esse nome; escolha o certo."
                    : "Confira o local encontrado.",
            fields: auto ? [] : [{
                key: "place",
                type: "choice",
                value: draft.place,
                options: draft.results.map((place, index) => ({
                    value: String(index),
                    label: place.name,
                    description: [place.state, place.country, coords(place)].filter(part => part).join(" · ")
                }))
            }],
            options: [
                { text: "Voltar", value: "back", role: "normal" },
                { text: "Salvar", value: "save", role: "primary" }
            ],
            accept: (value, values) => {
                if (value === "back") {
                    if (!auto)
                        draft.place = values.place
                    root.showLocation(draft)
                    return
                }
                if (value !== "save")
                    return
                root.save(draft, auto ? draft.detected : draft.results[Number(values.place)])
            }
        })
    }

    function save(draft: var, place: var): void {
        const prefs = Preferences.weather
        prefs.provider = draft.provider
        prefs.apiKey = draft.apiKey
        Weather.saveLocation(draft.mode, place)
        if (draft.mode === "auto")
            Weather.autoLocatedAt = Date.now()
    }
}
