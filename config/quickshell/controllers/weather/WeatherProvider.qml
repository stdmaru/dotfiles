import QtQuick

// Contrato de um serviço de clima. Cada serviço estende este tipo e é
// registrado em Weather.providers; o resto do shell só fala com o contrato.
//
// Callbacks seguem o formato done(resultado, erro): erro é uma string vazia
// em caso de sucesso.
//
// Local: { name, state, country, lat, lon }.
// Contexto das leituras: { lat, lon, apiKey, language }.
//
// normalize(current, forecast) devolve o formato que o shell exibe:
// {
//   current: { glyph, condition, isDay, temp, feelsLike, description, humidity, windSpeed (km/h),
//              windDeg, pressure (hPa), visibility (km), cloudiness (%),
//              sunrise, sunset (Unix), time (Unix) },
//   tzOffset,                                 // segundos em relação a UTC
//   daily:  [{ date: "AAAA-MM-DD", min, max, glyph, condition, description }],  // hoje + 4
//   hourly: [{ time: "HHh", glyph, condition, isDay, temp, pop }]              // até 8
// }
//
// condition é uma de: clear, partly, cloudy, overcast, drizzle, rain, storm,
// snow, fog (desenhadas por WeatherIcon); glyph é o ícone de fonte equivalente.
QtObject {
    // Identificador gravado nas preferências.
    property string key: ""
    property string name: ""
    property string description: ""
    property bool needsApiKey: false
    // Página onde se cria a chave e uma dica de onde encontrá-la.
    property string apiKeyUrl: ""
    property string apiKeyHint: ""
    // Leituras em cache: condição atual e previsão, em minutos.
    property int currentIntervalMin: 60
    property int forecastIntervalMin: 6 * 60

    function validateKey(apiKey: string, done: var): void {
        done(true, "")
    }

    function searchLocations(query: string, apiKey: string, done: var): void {
        done([], "Busca não suportada")
    }

    function fetchCurrent(context: var, done: var): void {
        done(null, "Não implementado")
    }

    function fetchForecast(context: var, done: var): void {
        done(null, "Não implementado")
    }

    function normalize(current: var, forecast: var): var {
        return null
    }
}
