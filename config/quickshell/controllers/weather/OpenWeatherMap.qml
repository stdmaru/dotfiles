import qs.controllers
import QtQuick

// OpenWeatherMap (plano gratuito): condição atual, previsão de 5 dias em
// passos de 3 horas e busca de cidades pela API de geocodificação.
WeatherProvider {
    id: root

    readonly property string apiBase: "https://api.openweathermap.org"

    key: "openweathermap"
    name: "OpenWeatherMap"
    description: "Plano gratuito: condição atual e previsão de 5 dias."
    needsApiKey: true
    apiKeyUrl: "https://home.openweathermap.org/api_keys"
    apiKeyHint: "Crie uma conta gratuita e copie a chave em \"API keys\". Chaves novas podem levar até 2 horas para funcionar."

    function errorMessage(response, status: int): string {
        if (status === 401)
            return "Chave inválida ou ainda não ativada (chaves novas levam até 2 horas)."
        if (status === 429)
            return "Limite de consultas atingido; tente de novo em alguns minutos."
        if (status === 0)
            return "Sem conexão com o OpenWeatherMap."
        return response?.message ? `Erro do serviço: ${response.message}` : `Erro do serviço (HTTP ${status}).`
    }

    function request(path: string, done: var): void {
        Utils.fetch({
            url: root.apiBase + path,
            success: response => done(response, ""),
            error: (response, status) => done(null, root.errorMessage(response, status))
        })
    }

    function validateKey(apiKey: string, done: var): void {
        if (!apiKey.trim()) {
            done(false, "Informe a chave da API.")
            return
        }
        root.request(`/data/2.5/weather?lat=0&lon=0&appid=${encodeURIComponent(apiKey.trim())}`,
            (response, error) => done(!error, error))
    }

    function searchLocations(query: string, apiKey: string, done: var): void {
        root.request(`/geo/1.0/direct?q=${encodeURIComponent(query)}&limit=5`
                + `&appid=${encodeURIComponent(apiKey)}`,
            (response, error) => {
                if (error) {
                    done([], error)
                    return
                }
                const results = (Array.isArray(response) ? response : []).map(place => ({
                    name: place.local_names?.pt ?? place.name ?? "",
                    state: place.state ?? "",
                    country: place.country ?? "",
                    lat: place.lat,
                    lon: place.lon
                }))
                done(results, "")
            })
    }

    function query(context: var): string {
        return `?lat=${context.lat}&lon=${context.lon}&units=metric`
            + `&lang=${encodeURIComponent(context.language)}`
            + `&appid=${encodeURIComponent(context.apiKey)}`
    }

    function fetchCurrent(context: var, done: var): void {
        root.request(`/data/2.5/weather${root.query(context)}`, done)
    }

    function fetchForecast(context: var, done: var): void {
        root.request(`/data/2.5/forecast${root.query(context)}`, done)
    }

    function dateKey(date): string {
        return `${date.getUTCFullYear()}-`
            + `${String(date.getUTCMonth() + 1).padStart(2, "0")}-`
            + `${String(date.getUTCDate()).padStart(2, "0")}`
    }

    function normalize(current: var, forecast: var): var {
        if (!current?.weather?.[0])
            return null

        const tzOffset = forecast?.city?.timezone ?? current.timezone ?? 0
        const entries = Array.isArray(forecast?.list) ? forecast.list : []

        // Entradas de 3h agrupadas por dia, no fuso da cidade; o ícone do
        // dia é o do meio-dia.
        const days = new Map()
        for (const entry of entries) {
            const local = new Date((entry.dt + tzOffset) * 1000)
            const key = root.dateKey(local)
            const min = entry.main?.temp_min ?? entry.main?.temp
            const max = entry.main?.temp_max ?? entry.main?.temp
            const day = days.get(key)
            if (!day) {
                days.set(key, { min, max, icon: entry.weather?.[0]?.icon,
                                description: entry.weather?.[0]?.description ?? "" })
            } else {
                day.min = Math.min(day.min, min)
                day.max = Math.max(day.max, max)
                if (local.getUTCHours() === 12 && entry.weather?.[0]?.icon) {
                    day.icon = entry.weather[0].icon
                    day.description = entry.weather[0].description
                }
            }
        }

        const daily = []
        const today = new Date(Date.now() + tzOffset * 1000)
        for (let i = 0; i < 5; i++) {
            const date = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate() + i))
            const key = root.dateKey(date)
            const day = days.get(key)
            if (day)
                daily.push({ date: key, min: Math.round(day.min), max: Math.round(day.max),
                             glyph: root.glyph(day.icon), condition: root.condition(day.icon),
                             description: day.description })
        }

        const hourly = []
        const nowSec = Date.now() / 1000
        for (const entry of entries) {
            if (entry.dt + 3 * 3600 <= nowSec)
                continue
            const local = new Date((entry.dt + tzOffset) * 1000)
            hourly.push({
                time: String(local.getUTCHours()).padStart(2, "0") + "h",
                glyph: root.glyph(entry.weather?.[0]?.icon),
                condition: root.condition(entry.weather?.[0]?.icon),
                isDay: root.isDay(entry.weather?.[0]?.icon),
                temp: Math.round(entry.main?.temp ?? 0),
                pop: Math.round((entry.pop ?? 0) * 100)
            })
            if (hourly.length >= 8)
                break
        }

        return {
            current: {
                glyph: root.glyph(current.weather[0].icon),
                condition: root.condition(current.weather[0].icon),
                isDay: root.isDay(current.weather[0].icon),
                temp: current.main?.temp ?? 0,
                feelsLike: current.main?.feels_like ?? 0,
                description: current.weather[0].description ?? "",
                humidity: current.main?.humidity ?? 0,
                windSpeed: (current.wind?.speed ?? 0) * 3.6,
                windDeg: current.wind?.deg,
                pressure: current.main?.pressure ?? 0,
                visibility: (current.visibility ?? 0) / 1000,
                cloudiness: current.clouds?.all ?? 0,
                sunrise: current.sys?.sunrise ?? 0,
                sunset: current.sys?.sunset ?? 0,
                time: current.dt ?? 0
            },
            tzOffset: current.timezone ?? tzOffset,
            daily,
            hourly
        }
    }

    // Códigos de ícone do OpenWeatherMap: dois dígitos da condição e "d"/"n".
    function condition(icon): string {
        switch (String(icon ?? "").slice(0, 2)) {
        case "01": return "clear"
        case "02": return "partly"
        case "03": return "cloudy"
        case "04": return "overcast"
        case "09": return "drizzle"
        case "10": return "rain"
        case "11": return "storm"
        case "13": return "snow"
        case "50": return "fog"
        default: return "cloudy"
        }
    }

    function isDay(icon): bool {
        return !String(icon ?? "").endsWith("n")
    }

    function glyph(icon): string {
        switch (icon) {
        case "01d": return ""   // Sol
        case "01n": return ""   // Lua
        case "02d": return ""   // Poucas nuvens
        case "02n": return ""
        case "03d": return ""   // Nuvens esparsas
        case "03n": return ""
        case "04d":
        case "04n": return ""   // Nublado
        case "09d":
        case "10d": return ""   // Chuva
        case "09n":
        case "10n": return ""
        case "11d":
        case "11n": return ""   // Tempestade
        case "13d":
        case "13n": return ""   // Neve
        case "50d": return ""   // Névoa
        case "50n": return ""
        default: return ""
        }
    }
}
