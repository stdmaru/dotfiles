pragma Singleton

import qs.config
import qs.controllers
import qs.controllers.weather
import Quickshell
import Quickshell.Io
import QtQuick

// Clima com cache em disco para respeitar a cota da API. Serviço, chave e
// local ficam em Preferences.weather (definidos pelo assistente da bandeja,
// veja WeatherSetup). Cada serviço implementa o contrato de WeatherProvider.
Singleton {
    id: root

    property bool hasData: false
    property string glyph: ""
    // Condição para WeatherIcon (veja WeatherProvider) e se é dia no local.
    property string condition: "cloudy"
    property bool isDay: true
    property double tempCurrent: 0
    property double tempMin: 0
    property double tempMax: 0
    property double tempFeelsLike: 0
    property string description: ""
    property string region: ""
    property string state: ""
    property string country: ""
    // Hoje + 4: { date, min, max, glyph, description }.
    property var forecast: []
    // Próximas entradas de 3 em 3 horas: { time, glyph, temp, pop }.
    property var hourly: []
    property int humidity: 0
    property int windSpeed: 0          // km/h
    property string windDirection: ""
    property real windDeg: -1          // graus, -1 sem leitura
    property int pressure: 0           // hPa
    property real visibility: 0        // km
    property int cloudiness: 0         // %
    property string sunrise: ""
    property string sunset: ""
    property string updatedAt: ""
    // Último erro da leitura (vazio quando deu certo).
    property string lastError: ""
    // A última leitura falhou (ou a internet caiu): nada é exibido, nem os
    // dados antigos, e a interface mostra o clima como indisponível.
    property bool failed: false
    // Sem internet segundo o NetworkManager ("unknown" ainda conta como
    // conectado, para não acusar falha enquanto ele verifica).
    readonly property bool offline: ["none", "limited", "portal"].includes(Network.connectivity)

    // Serviços disponíveis; o primeiro é o padrão.
    readonly property list<WeatherProvider> providers: [
        OpenWeatherMap {}
    ]

    readonly property QtObject prefs: Preferences.weather
    readonly property WeatherProvider provider: providerById(prefs.provider) ?? providers[0]
    readonly property bool hasApiKey: !provider.needsApiKey || prefs.apiKey.trim() !== ""
    readonly property bool hasLocation: prefs.locationMode === "auto"
        || (prefs.locationName !== "" && (prefs.latitude !== 0 || prefs.longitude !== 0))
    readonly property bool configured: hasApiKey && hasLocation
    // Muda quando o que é lido muda; reinicia a leitura e invalida o cache.
    readonly property string sourceKey: [provider.key, prefs.apiKey, prefs.locationMode,
        prefs.latitude.toFixed(3), prefs.longitude.toFixed(3), prefs.language].join("|")

    readonly property string cacheDir: Quickshell.shellDir + "/userdata/.cache/weather"
    // Posição automática: redetectada no máximo a cada hora.
    readonly property int autoLocationIntervalMin: 60

    property bool started: false
    property bool refreshing: false

    // Atualização manual: no máximo uma requisição a cada 5 minutos, contados
    // da última ida ao serviço (manual ou automática).
    readonly property int manualCooldownMs: 5 * 60 * 1000
    property real lastRequestAt: 0
    property real now: Date.now()
    readonly property bool coolingDown: now - lastRequestAt < manualCooldownMs
    readonly property int cooldownRemainingSec:
        Math.max(0, Math.ceil((lastRequestAt + manualCooldownMs - now) / 1000))
    // Depois de uma falha, tentar de novo não espera o intervalo.
    readonly property bool canRefresh: configured && !refreshing && (!coolingDown || failed)
    // A próxima leitura ignora o cache.
    property bool forceNext: false

    // Relógio da contagem regressiva; só anda enquanto ela dura.
    Timer {
        interval: 1000
        repeat: true
        running: root.coolingDown
        onTriggered: root.now = Date.now()
    }
    property real autoLocatedAt: 0
    property var _current: null
    property var _forecast: null

    function providerById(key: string): WeatherProvider {
        for (const provider of root.providers) {
            if (provider.key === key)
                return provider
        }
        return null
    }

    // Texto de um local: "Cidade, Estado, País" sem partes vazias nem
    // repetidas (ex.: cidade e estado do Rio de Janeiro).
    function placeLabel(place: var): string {
        return [place?.name, place?.state, place?.country]
            .filter((part, index, parts) => part && parts.indexOf(part) === index).join(", ")
    }

    FileView { id: currentFile; path: root.cacheDir + "/current.json"; blockLoading: true; printErrors: false }
    FileView { id: forecastFile; path: root.cacheDir + "/forecast.json"; blockLoading: true; printErrors: false }

    Process {
        id: prepareCache
        command: ["mkdir", "-p", "--", root.cacheDir]
        onExited: root.refreshWeather()
    }

    Timer {
        interval: 10 * 60 * 1000
        running: root.started && root.configured
        repeat: true
        onTriggered: root.refreshWeather()
    }

    // Troca de serviço, chave ou local: os dados antigos não valem mais.
    onSourceKeyChanged: {
        if (!root.started)
            return
        root.autoLocatedAt = 0
        root.failed = false
        root.clearWeather()
        restartTimer.restart()
    }

    // Sem serviço ou local, o que foi lido antes não vale mais.
    onConfiguredChanged: {
        if (!root.configured) {
            root.clearWeather()
            root.failed = false
        }
    }

    // A internet caiu: o clima some na hora, em vez de os dados antigos
    // ficarem à mostra até a próxima leitura; voltou: lê de novo.
    onOfflineChanged: {
        if (!root.started || !root.configured)
            return
        if (root.offline)
            root.fail("Sem conexão com a internet.")
        else
            restartTimer.restart()
    }

    // Agrupa as várias mudanças de uma gravação das preferências.
    Timer {
        id: restartTimer
        interval: 300
        onTriggered: {
            root.refreshing = false
            root.refreshWeather()
        }
    }

    function init(): void {
        if (root.started)
            return
        root.started = true
        root.importLegacyEnv()
        // A última ida ao serviço sobrevive a reinícios pelo cache.
        const cached = readCache(currentFile)
        if (cached.key === root.cacheKey() && cached.savedAt)
            root.lastRequestAt = cached.savedAt
        prepareCache.running = true
    }

    // Antes do assistente, chave e local vinham de variáveis de ambiente do
    // Hyprland. Se as preferências ainda estão vazias, aproveita-as uma vez.
    function importLegacyEnv(): void {
        const key = Quickshell.env("_SHELL_WEATHER_API_KEY") ?? ""
        const place = Quickshell.env("_SHELL_WEATHER_LOCATION") ?? ""
        if (root.prefs.apiKey !== "" || root.prefs.locationName !== "" || !key || !place)
            return

        console.info("Weather: importando _SHELL_WEATHER_* para as preferências")
        root.prefs.apiKey = key
        root.provider.searchLocations(place, key, (results, error) => {
            if (error || !results.length) {
                console.warn(`Weather: não foi possível importar o local "${place}": ${error || "não encontrado"}`)
                return
            }
            root.saveLocation("manual", results[0])
        })
    }

    // Grava o local escolhido (ou detectado) nas preferências.
    function saveLocation(mode: string, place: var): void {
        root.prefs.locationMode = mode
        root.prefs.locationName = place?.name ?? ""
        root.prefs.locationState = place?.state ?? ""
        root.prefs.locationCountry = place?.country ?? ""
        root.prefs.latitude = Number(place?.lat ?? 0)
        root.prefs.longitude = Number(place?.lon ?? 0)
    }

    // Posição aproximada pelo IP. done({ name, state, country, lat, lon }, erro)
    function detectLocation(done: var): void {
        Utils.fetch({
            url: "https://ipinfo.io/json",
            success: response => {
                const coords = String(response?.loc ?? "").split(",").map(Number)
                if (coords.length !== 2 || !coords.every(Number.isFinite)) {
                    done(null, "O serviço não devolveu uma posição.")
                    return
                }
                done({ name: response.city ?? "", state: response.region ?? "",
                       country: response.country ?? "", lat: coords[0], lon: coords[1] }, "")
            },
            error: (response, status) => done(null, status === 0
                ? "Sem conexão para detectar a posição."
                : `Não foi possível detectar a posição (HTTP ${status}).`)
        })
    }

    // Botão de atualizar: busca agora, sem cache, respeitando o intervalo.
    function manualRefresh(): void {
        root.now = Date.now()
        if (!root.canRefresh)
            return
        root.forceNext = true
        root.autoLocatedAt = 0
        root.refreshWeather()
    }

    function refreshWeather(): void {
        if (!root.started || !root.configured || root.refreshing)
            return
        if (root.offline) {
            root.fail("Sem conexão com a internet.")
            return
        }
        root.refreshing = true

        const autoStale = Date.now() > root.autoLocatedAt + root.autoLocationIntervalMin * 60 * 1000
        if (root.prefs.locationMode !== "auto" || !autoStale) {
            loadCurrent()
            return
        }

        root.detectLocation((place, error) => {
            if (place) {
                root.autoLocatedAt = Date.now()
                // Mudança relevante de posição muda sourceKey e reinicia a
                // leitura com o novo local.
                const moved = Math.abs(place.lat - root.prefs.latitude) > 0.01
                    || Math.abs(place.lon - root.prefs.longitude) > 0.01
                if (moved || root.prefs.locationName !== place.name) {
                    root.saveLocation("auto", place)
                    if (moved)
                        return
                }
            } else {
                console.warn(`Weather: ${error}`)
            }
            // Sem detecção: segue com o último local conhecido, se houver.
            if (root.prefs.latitude === 0 && root.prefs.longitude === 0) {
                root.refreshing = false
                root.forceNext = false
                root.fail(error)
                return
            }
            loadCurrent()
        })
    }

    function context(): var {
        return {
            lat: root.prefs.latitude,
            lon: root.prefs.longitude,
            apiKey: root.prefs.apiKey.trim(),
            language: root.prefs.language || "pt_br"
        }
    }

    function readCache(file): var {
        try {
            const data = JSON.parse(file.text())
            return data && typeof data === "object" ? data : {}
        } catch (e) {
            return {}
        }
    }

    function cacheKey(): string {
        return [root.provider.key, root.prefs.latitude.toFixed(3),
            root.prefs.longitude.toFixed(3), root.prefs.language].join("|")
    }

    function isFresh(cache, maxAgeMin): bool {
        return cache.key === root.cacheKey()
            && !!cache.savedAt
            && Date.now() <= cache.savedAt + maxAgeMin * 60 * 1000
    }

    // Lê a condição atual ou a previsão, do cache ou do serviço.
    function load(file, fetchFn, maxAgeMin: int, done: var): void {
        const cached = readCache(file)
        if (!root.forceNext && isFresh(cached, maxAgeMin)) {
            done(cached.data, "")
            return
        }
        root.lastRequestAt = root.now = Date.now()
        fetchFn(root.context(), (response, error) => {
            if (error) {
                // Sem reaproveitar o cache vencido: o clima aparece como
                // indisponível em vez de dados velhos como se fossem atuais.
                done(null, error)
                return
            }
            file.setText(JSON.stringify({ key: root.cacheKey(), savedAt: Date.now(), data: response }))
            done(response, "")
        })
    }

    function loadCurrent(): void {
        root.load(currentFile, root.provider.fetchCurrent, root.provider.currentIntervalMin, (data, error) => {
            if (error) {
                console.warn(`Weather: condição atual: ${error}`)
                root.refreshing = false
                root.forceNext = false
                root.fail(error)
                return
            }
            root._current = data
            loadForecast()
        })
    }

    function loadForecast(): void {
        root.load(forecastFile, root.provider.fetchForecast, root.provider.forecastIntervalMin, (data, error) => {
            root.refreshing = false
            root.forceNext = false
            if (error) {
                console.warn(`Weather: previsão: ${error}`)
                root.fail(error)
                return
            }
            root._forecast = data
            root.lastError = ""
            root.failed = false
            root.applyWeather(root.provider.normalize(root._current, root._forecast))
        })
    }

    // Leitura falhou: some com tudo o que foi lido antes.
    function fail(error: string): void {
        root.lastError = error || "Não foi possível obter o clima."
        root.failed = true
        root.clearWeather()
    }

    function clearWeather(): void {
        root.hasData = false
        root._current = null
        root._forecast = null
        root.forecast = []
        root.hourly = []
        root.description = ""
        root.updatedAt = ""
        root.sunrise = ""
        root.sunset = ""
        root.windDeg = -1
        root.windDirection = ""
    }

    function openInBrowser(): void {
        const query = ["weather", root.region, root.state, root.country]
            .filter(part => part).join(" ")
        Quickshell.execDetached(["xdg-open",
            `https://www.google.com/search?q=${encodeURIComponent(query)}`])
    }

    // "HH:mm" de um instante Unix no fuso da cidade.
    function localTime(unix: real, tzOffset: real): string {
        const date = new Date((unix + tzOffset) * 1000)
        return String(date.getUTCHours()).padStart(2, "0") + ":"
            + String(date.getUTCMinutes()).padStart(2, "0")
    }

    function compassPoint(deg: real): string {
        const points = ["N", "NE", "L", "SE", "S", "SO", "O", "NO"]
        return points[Math.round(((deg % 360) + 360) % 360 / 45) % 8]
    }

    function applyWeather(weather: var): void {
        if (!weather?.current)
            return

        const current = weather.current
        const tz = weather.tzOffset ?? 0
        root.glyph = current.glyph
        root.condition = current.condition ?? "cloudy"
        root.isDay = current.isDay ?? true
        root.tempCurrent = Math.round(current.temp)
        root.tempFeelsLike = Math.round(current.feelsLike)
        root.description = current.description

        root.forecast = weather.daily ?? []
        root.hourly = weather.hourly ?? []
        root.tempMin = root.forecast[0]?.min ?? root.tempCurrent
        root.tempMax = root.forecast[0]?.max ?? root.tempCurrent

        root.region = root.prefs.locationName
        root.state = root.prefs.locationState
        root.country = root.prefs.locationCountry

        root.humidity = Math.round(current.humidity)
        root.pressure = Math.round(current.pressure)
        root.windSpeed = Math.round(current.windSpeed)
        root.windDeg = current.windDeg !== undefined && current.windDeg !== null
            ? Number(current.windDeg) : -1
        root.windDirection = current.windDeg !== undefined && current.windDeg !== null
            ? root.compassPoint(current.windDeg) : ""
        root.visibility = Math.round(current.visibility * 10) / 10
        root.cloudiness = Math.round(current.cloudiness)
        root.sunrise = current.sunrise ? root.localTime(current.sunrise, tz) : ""
        root.sunset = current.sunset ? root.localTime(current.sunset, tz) : ""
        root.updatedAt = current.time ? Qt.formatDateTime(new Date(current.time * 1000), "HH:mm") : ""

        root.hasData = true
    }
}
