pragma ComponentBehavior: Bound

import qs.components.common
import qs.config
import qs.controllers
import qs.modules.notifications
import Quickshell
import QtQuick

// Calendário e clima num cartão só (painel dos monitores secundários): o
// mês à esquerda, com células do tamanho de sempre em vez de esticadas, e o
// clima à direita, com a previsão em lista. Clicar no clima abre a página de
// clima da bandeja.
Rectangle {
  id: root

  required property ShellScreen targetScreen

  function degrees(value: real): string {
    return `${Math.round(value)}°`
  }
  function capitalized(text: string): string {
    return text ? text.charAt(0).toUpperCase() + text.slice(1) : ""
  }
  function dayName(day: var, index: int): string {
    if (index === 0)
      return "Hoje"
    const parts = day.date.split("-").map(Number)
    const date = new Date(parts[0], parts[1] - 1, parts[2])
    return ["Dom", "Seg", "Ter", "Qua", "Qui", "Sex", "Sáb"][date.getDay()]
  }

  // Faixa de temperatura da semana, para as barras da previsão.
  readonly property real weekMin: Math.min(...Weather.forecast.map(day => day.min), 100)
  readonly property real weekMax: Math.max(...Weather.forecast.map(day => day.max), -100)

  height: calendar.height
  radius: Theme.radius_m
  color: Theme.base

  CalendarCard {
    id: calendar
    width: Math.min(300, Math.round(root.width * 0.52))
    color: "transparent"
  }

  Rectangle {
    id: divider
    x: calendar.width
    y: 14
    width: 1
    height: parent.height - 28
    color: Theme.alpha(Theme.text, 0.08)
  }

  // ---- Clima ----

  Item {
    id: weather
    x: divider.x + 1
    width: parent.width - x
    height: parent.height

    Rectangle {
      anchors.fill: parent
      anchors.margins: 4
      radius: Theme.radius_s
      color: weatherMouse.containsMouse ? Theme.alpha(Theme.text, 0.04) : "transparent"
    }

    MouseArea {
      id: weatherMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: Notifications.toggleTray("weather", root.targetScreen)
    }

    Column {
      x: 16
      y: 12
      width: parent.width - 30
      spacing: 8

      Item {
        width: parent.width
        height: 18

        Text {
          id: title
          anchors.verticalCenter: parent.verticalCenter
          text: "Clima"
          font.family: Theme.font_display
          font.pixelSize: 13
          color: Theme.subtext0
        }

        Text {
          anchors.left: title.right
          anchors.leftMargin: 10
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          horizontalAlignment: Text.AlignRight
          elide: Text.ElideRight
          text: Weather.hasData ? Weather.placeLabel({ name: Weather.region, state: Weather.state }) : ""
          font.family: Theme.font_ui
          font.pixelSize: 10
          color: Theme.overlay1
        }
      }

      // Agora: ícone, temperatura e condição.
      Row {
        width: parent.width
        spacing: 10

        WeatherIcon {
          width: 42
          height: 42
          anchors.verticalCenter: parent.verticalCenter
          condition: Weather.hasData ? Weather.condition : "cloudy"
          isDay: Weather.isDay
          opacity: Weather.hasData ? 1 : 0.5
        }

        Column {
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width - 52

          Text {
            text: Weather.hasData ? `${Math.round(Weather.tempCurrent)}${Config.temperature_metric}` : `--${Config.temperature_metric}`
            font.family: Theme.font_display
            font.pixelSize: 26
            color: Theme.text
          }

          Text {
            width: parent.width
            elide: Text.ElideRight
            text: Weather.hasData ? root.capitalized(Weather.description)
              : Weather.configured ? "Carregando clima…" : "Toque para configurar"
            font.family: Theme.font_ui
            font.pixelSize: 11
            color: Theme.subtext0
          }
        }
      }

      Text {
        visible: Weather.hasData
        text: `↑ ${root.degrees(Weather.tempMax)}   ↓ ${root.degrees(Weather.tempMin)}   ·   sensação ${root.degrees(Weather.tempFeelsLike)}`
        font.family: Theme.font_ui
        font.pixelSize: 10
        color: Theme.overlay1
      }

      // Próximos dias, um por linha.
      Column {
        width: parent.width
        spacing: 2

        Repeater {
          model: Weather.forecast

          Item {
            id: day
            required property var modelData
            required property int index
            width: parent.width
            height: 22

            Text {
              width: 44
              anchors.verticalCenter: parent.verticalCenter
              text: root.dayName(day.modelData, day.index)
              font.family: Theme.font_ui
              font.pixelSize: 11
              font.weight: day.index === 0 ? Font.DemiBold : Font.Normal
              color: day.index === 0 ? Theme.text : Theme.subtext0
            }

            WeatherIcon {
              x: 48
              width: 20
              height: 20
              anchors.verticalCenter: parent.verticalCenter
              condition: day.modelData.condition ?? "cloudy"
            }

            // Mínima, faixa do dia dentro da faixa da semana, máxima.
            Text {
              id: minText
              x: 74
              width: 30
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              text: root.degrees(day.modelData.min)
              font.family: Theme.font_ui
              font.pixelSize: 11
              color: Theme.overlay1
            }

            Rectangle {
              id: track
              anchors.left: minText.right
              anchors.leftMargin: 8
              anchors.right: maxText.left
              anchors.rightMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              height: 4
              radius: 2
              color: Theme.surface1

              readonly property real span: Math.max(1, root.weekMax - root.weekMin)

              Rectangle {
                x: track.width * (day.modelData.min - root.weekMin) / track.span
                width: Math.max(height, track.width * (day.modelData.max - day.modelData.min) / track.span)
                height: parent.height
                radius: parent.radius
                gradient: Gradient {
                  orientation: Gradient.Horizontal
                  GradientStop { position: 0; color: Theme.blue }
                  GradientStop { position: 1; color: Theme.yellow }
                }
              }
            }

            Text {
              id: maxText
              width: 30
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              text: root.degrees(day.modelData.max)
              font.family: Theme.font_ui
              font.pixelSize: 11
              font.weight: Font.DemiBold
              color: Theme.text
            }
          }
        }
      }
    }
  }
}
