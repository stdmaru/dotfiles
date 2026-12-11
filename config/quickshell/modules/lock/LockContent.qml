pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.components.common
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import QtQuick
import QtQuick.Controls

// Conteúdo da tela de bloqueio.
//
// Em repouso mostra só o relógio grande, a data e o clima sobre o papel de
// parede. Ao digitar ou clicar, o relógio sobe e surgem o
// campo de senha (a tecla digitada já entra nele), as notificações, o
// player de mídia e os botões de energia; sem uso por alguns segundos, volta
// ao repouso. Os monitores secundários mostram só o relógio.
Item {
  id: root

  // Monitor principal: login, notificações, mídia e energia.
  property bool showLogin: true
  // Prévia fora do bloqueio (lock-preview.qml): finge a sessão pronta.
  property bool preview: false
  // Sessão coberta e pronta para receber a senha.
  readonly property bool ready: Session.ready || preview
  readonly property bool portrait: height > width
  // Mostrando o login (no principal) ou em repouso.
  property bool awake: false
  readonly property bool expanded: root.showLogin && root.awake && root.ready

  readonly property var weekdays: ["domingo", "segunda-feira", "terça-feira", "quarta-feira",
                                   "quinta-feira", "sexta-feira", "sábado"]
  readonly property var months: ["janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho",
                                 "agosto", "setembro", "outubro", "novembro", "dezembro"]

  readonly property real clockSize: Math.round(Math.max(88, Math.min(176, Math.min(width, height) * 0.15)))

  function wake(): void {
    if (!root.showLogin || !root.ready)
      return
    root.awake = true
    idleTimer.restart()
    capsProbe.check()
  }

  // Mantém o login aberto enquanto há uso, sem abri-lo: mexer o mouse ou
  // passar sobre um botão só adia o repouso.
  function keepAwake(): void {
    if (root.awake)
      idleTimer.restart()
  }

  Timer {
    id: idleTimer
    interval: 15000
    onTriggered: {
      // Com senha digitada ou validando, continua acordado.
      if (passwordField.text.length > 0 || Session.authenticating)
        idleTimer.restart()
      else
        root.awake = false
    }
  }

  onReadyChanged: if (ready) root.awake = false

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  // Véus em cima e embaixo, para o texto ler bem sobre qualquer papel de
  // parede; mais fortes com o login aberto.
  Rectangle {
    anchors.fill: parent
    opacity: root.ready ? 1 : 0
    gradient: Gradient {
      GradientStop { position: 0.0; color: "#66000000" }
      GradientStop { position: 0.38; color: "#00000000" }
      GradientStop { position: 0.62; color: "#00000000" }
      GradientStop { position: 1.0; color: "#80000000" }
    }
    Behavior on opacity { NumberAnimation { duration: Config.ms(500); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
  }

  Rectangle {
    anchors.fill: parent
    color: "#000000"
    opacity: root.expanded ? 0.28 : 0
    Behavior on opacity { NumberAnimation { duration: Config.ms(350); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
  }

  // Clique acorda; movimento só mantém acordado.
  MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.AllButtons
    property point last: Qt.point(-1, -1)
    onPositionChanged: mouse => {
      // Ignora o evento sintético de quando a superfície aparece.
      if (last.x >= 0 && (Math.abs(mouse.x - last.x) > 3 || Math.abs(mouse.y - last.y) > 3))
        root.keepAwake()
      last = Qt.point(mouse.x, mouse.y)
    }
    onPressed: {
      root.wake()
      passwordField.forceActiveFocus()
    }
  }

  // ---- Relógio, data e clima ----

  Column {
    id: clockColumn

    readonly property real restY: Math.round(root.height * (root.portrait ? 0.24 : 0.2))
    readonly property real expandedY: Math.round(root.height * (root.portrait ? 0.1 : 0.07))

    anchors.horizontalCenter: parent.horizontalCenter
    y: (root.expanded ? expandedY : restY) + (root.ready ? 0 : -24)
    scale: root.expanded ? 0.72 : 1
    transformOrigin: Item.Top
    spacing: 6
    opacity: root.ready ? 1 : 0

    Behavior on y { NumberAnimation { duration: Config.ms(520); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
    Behavior on scale { NumberAnimation { duration: Config.ms(520); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
    Behavior on opacity { NumberAnimation { duration: Config.ms(600); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

    // Hora, dois pontos e minutos em fontes diferentes: alinhados pela
    // linha de base, não pelo topo (cada fonte tem uma altura de linha).
    Item {
      id: timeRow

      readonly property real gap: Math.round(root.clockSize * 0.04)

      anchors.horizontalCenter: parent.horizontalCenter
      width: hours.width + colon.width + minutes.width + 2 * gap
      height: Math.max(hours.height, minutes.height)

      layer.enabled: true
      layer.smooth: true
      layer.effect: DropShadow {
        radius: 24
        samples: 25
        color: "#70000000"
        verticalOffset: 3
      }

      Text {
        id: hours
        y: 0
        text: Qt.formatDateTime(clock.date, "HH")
        color: Theme.wallpaperText
        font.family: Theme.font_display
        font.pixelSize: root.clockSize
        renderType: Text.CurveRendering
      }

      // Os dois pontos piscam devagar, como um relógio de mesa.
      Text {
        id: colon
        anchors.left: hours.right
        anchors.leftMargin: timeRow.gap
        anchors.baseline: hours.baseline
        text: ":"
        color: Theme.blue
        font.family: Theme.font_display
        font.pixelSize: root.clockSize
        renderType: Text.CurveRendering
        SequentialAnimation on opacity {
          running: root.ready
          loops: Animation.Infinite
          NumberAnimation { to: 0.35; duration: 1000; easing.type: Easing.InOutSine }
          NumberAnimation { to: 1; duration: 1000; easing.type: Easing.InOutSine }
        }
      }

      Text {
        id: minutes
        anchors.left: colon.right
        anchors.leftMargin: timeRow.gap
        anchors.baseline: hours.baseline
        text: Qt.formatDateTime(clock.date, "mm")
        color: Theme.wallpaperSubtext
        font.family: Theme.font_ui
        font.weight: Font.Light
        font.pixelSize: root.clockSize
        renderType: Text.CurveRendering
      }
    }

    Row {
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: 14

      layer.enabled: true
      layer.effect: DropShadow {
        radius: 12
        samples: 17
        color: "#80000000"
        verticalOffset: 1
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: {
          const now = clock.date
          const day = root.weekdays[now.getDay()]
          return `${day.charAt(0).toUpperCase()}${day.slice(1)}, ${now.getDate()} de ${root.months[now.getMonth()]}`
        }
        color: Theme.wallpaperSubtext
        font.family: Theme.font_ui
        font.pixelSize: Math.round(root.clockSize * 0.2)
        font.weight: Font.DemiBold
      }

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        visible: Weather.hasData
        width: 5
        height: 5
        radius: 2.5
        color: Theme.wallpaperSubtext
        opacity: 0.6
      }

      Row {
        anchors.verticalCenter: parent.verticalCenter
        visible: Weather.hasData
        spacing: 8

        WeatherIcon {
          anchors.verticalCenter: parent.verticalCenter
          width: Math.round(root.clockSize * 0.26)
          height: width
          condition: Weather.condition
          isDay: Weather.isDay
          animated: root.ready
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: `${Math.round(Weather.tempCurrent)}°`
          color: Theme.wallpaperText
          font.family: Theme.font_display
          font.pixelSize: Math.round(root.clockSize * 0.2)
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          visible: !root.portrait || root.width > 900
          text: Weather.description
            ? Weather.description.charAt(0).toUpperCase() + Weather.description.slice(1) : ""
          color: Theme.wallpaperSubtext
          font.family: Theme.font_ui
          font.pixelSize: Math.round(root.clockSize * 0.16)
        }
      }
    }
  }

  // Convite discreto em repouso.
  Text {
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Math.round(root.height * 0.08)
    visible: root.showLogin
    opacity: root.ready && !root.expanded ? 0.75 : 0
    text: "Digite a senha ou clique para desbloquear"
    color: Theme.wallpaperSubtext
    font.family: Theme.font_ui
    font.pixelSize: 14
    Behavior on opacity { NumberAnimation { duration: Config.ms(400); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
  }

  // ---- Login, notificações e mídia (só no principal) ----

  Item {
    id: loginArea
    anchors.fill: parent
    visible: root.showLogin
    enabled: root.showLogin && root.ready

    Column {
      id: loginColumn

      width: Math.min(380, root.width - 48)
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: loginColumn.shakeOffset
      y: Math.round(root.height * (root.portrait ? 0.42 : 0.4)) + (root.expanded ? 0 : 30)
      spacing: 16
      opacity: root.expanded ? 1 : 0

      property real shakeOffset: 0

      Behavior on y { NumberAnimation { duration: Config.ms(480); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
      Behavior on opacity { NumberAnimation { duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

      // Foto e nome (opcionais).
      Column {
        anchors.horizontalCenter: parent.horizontalCenter
        visible: Preferences.lock.showUser
        spacing: 10

        Rectangle {
          anchors.horizontalCenter: parent.horizontalCenter
          width: 88
          height: 88
          radius: 44
          color: Theme.alpha(Theme.crust, 0.7)
          border.width: 2
          border.color: Theme.alpha(Theme.wallpaperText, 0.85)

          Image {
            id: avatarImage
            anchors.fill: parent
            anchors.margins: 3
            source: Preferences.user.avatar
              ? (Preferences.user.avatar.startsWith("file://") ? Preferences.user.avatar : `file://${Preferences.user.avatar}`)
              : `file:///var/lib/AccountsService/icons/${Quickshell.env("USER")}`
            sourceSize: Qt.size(176, 176)
            fillMode: Image.PreserveAspectCrop
            visible: status === Image.Ready
            layer.enabled: visible
            layer.effect: OpacityMask {
              maskSource: Rectangle {
                width: avatarImage.width
                height: avatarImage.height
                radius: width / 2
              }
            }
          }

          Text {
            anchors.centerIn: parent
            visible: avatarImage.status !== Image.Ready
            text: ""
            color: Theme.wallpaperSubtext
            font.family: Theme.font_awesome
            font.weight: Font.Black
            font.pixelSize: 34
          }
        }

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: Preferences.user.displayName || Quickshell.env("USER")
          color: Theme.wallpaperText
          font.family: Theme.font_display
          font.pixelSize: 20
          style: Text.Raised
          styleColor: "#55000000"
        }
      }

      // Campo de senha em pílula translúcida.
      Rectangle {
        id: field

        width: parent.width
        height: 52
        radius: height / 2
        color: Theme.alpha(Theme.crust, 0.72)
        border.width: passwordField.activeFocus || Session.error ? 2 : 1
        border.color: Session.error && !Session.authenticating ? Theme.red
          : passwordField.activeFocus ? Theme.blue : Theme.alpha(Theme.wallpaperText, 0.25)

        Behavior on border.color { ColorAnimation { duration: Config.ms(200) } }

        Text {
          id: lockGlyph
          x: 20
          anchors.verticalCenter: parent.verticalCenter
          text: Session.authenticating ? "" : ""
          color: Theme.subtext0
          font.family: Theme.font_awesome
          font.weight: Font.Black
          font.pixelSize: 15

          RotationAnimation on rotation {
            running: Session.authenticating
            from: 0
            to: 360
            duration: 900
            loops: Animation.Infinite
            onRunningChanged: if (!running) lockGlyph.rotation = 0
          }
        }

        TextField {
          id: passwordField

          anchors.fill: parent
          leftPadding: 48
          rightPadding: 56
          placeholderText: Session.authenticating ? "Validando…" : "Senha"
          placeholderTextColor: Theme.overlay1
          echoMode: TextInput.Password
          passwordCharacter: "•"
          // Sempre com foco, mesmo em repouso: a primeira tecla já conta.
          focus: root.showLogin
          enabled: root.ready && !Session.authenticating
          color: Theme.text
          font.family: Theme.font_ui
          font.pixelSize: 16
          font.letterSpacing: text.length > 0 ? 3 : 0
          background: null

          onTextChanged: if (text.length > 0) root.wake()
          onAccepted: loginColumn.submit()
          Keys.onPressed: event => {
            root.wake()
            if (event.key === Qt.Key_Escape) {
              passwordField.clear()
              root.awake = false
              event.accepted = true
            }
          }
          onEnabledChanged: {
            if (enabled)
              Qt.callLater(passwordField.forceActiveFocus)
          }
        }

        // Enviar.
        Rectangle {
          id: submitButton
          readonly property bool active: passwordField.enabled && passwordField.text.length > 0
          width: 40
          height: 40
          radius: 20
          anchors.right: parent.right
          anchors.rightMargin: 6
          anchors.verticalCenter: parent.verticalCenter
          color: !active ? Theme.alpha(Theme.surface0, 0.6) : submitArea.pressed ? Theme.sapphire : Theme.blue
          scale: submitArea.pressed ? 0.92 : 1

          Behavior on color { ColorAnimation { duration: Config.ms(150) } }
          Behavior on scale { NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

          Text {
            anchors.centerIn: parent
            text: ""
            color: submitButton.active ? Theme.crust : Theme.overlay0
            font.family: Theme.font_awesome
            font.weight: Font.Black
            font.pixelSize: 14
          }

          MouseArea {
            id: submitArea
            anchors.fill: parent
            enabled: submitButton.active
            cursorShape: Qt.PointingHandCursor
            onClicked: loginColumn.submit()
          }
        }
      }

      // Erro, Caps Lock ou nada (a linha reserva a altura).
      Text {
        width: parent.width
        height: 18
        horizontalAlignment: Text.AlignHCenter
        text: Session.error && !Session.authenticating ? Session.error
          : capsProbe.on ? "Caps Lock está ativado" : ""
        color: Session.error && !Session.authenticating ? Theme.red : Theme.yellow
        font.family: Theme.font_ui
        font.pixelSize: 13
        font.weight: Font.DemiBold
        style: Text.Raised
        styleColor: "#66000000"
        elide: Text.ElideRight
      }

      function submit(): void {
        if (passwordField.text.length === 0)
          return
        Session.authenticate(passwordField.text)
        passwordField.clear()
      }

      // Senha recusada: o campo balança.
      Connections {
        target: Session
        function onErrorChanged(): void {
          if (Session.error)
            shake.restart()
        }
      }

      SequentialAnimation {
        id: shake
        NumberAnimation { target: loginColumn; property: "shakeOffset"; to: -12; duration: Config.ms(50); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
        NumberAnimation { target: loginColumn; property: "shakeOffset"; to: 12; duration: Config.ms(80); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
        NumberAnimation { target: loginColumn; property: "shakeOffset"; to: -7; duration: Config.ms(70); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
        NumberAnimation { target: loginColumn; property: "shakeOffset"; to: 0; duration: Config.ms(60); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  }
      }
    }

    // Notificações pendentes, logo abaixo do campo.
    LockNotificationStrip {
      width: loginColumn.width
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.top: loginColumn.bottom
      anchors.topMargin: 10
      visible: hasNotifications
      enabled: root.expanded
      opacity: root.expanded ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
    }

    // Mídia tocando: cartão compacto embaixo, no centro.
    Rectangle {
      id: media

      readonly property var player: {
        const players = Mpris.players.values
        return players.find(p => p.isPlaying) ?? players.find(p => p.trackTitle) ?? null
      }

      visible: player !== null && !Preferences.lock.notificationPrivacy
      width: Math.min(420, root.width - 48)
      height: 72
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.round(root.height * 0.06) + (root.expanded ? 0 : -20)
      radius: Theme.radius_l
      color: Theme.alpha(Theme.crust, 0.72)
      border.width: 1
      border.color: Theme.alpha(Theme.wallpaperText, 0.15)
      enabled: root.expanded
      opacity: root.expanded ? 1 : 0

      Behavior on opacity { NumberAnimation { duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
      Behavior on anchors.bottomMargin { NumberAnimation { duration: Config.ms(480); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

      Rectangle {
        id: art
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 52
        height: 52
        radius: Theme.radius_s
        color: Theme.surface0
        clip: true

        Image {
          id: artImage
          anchors.fill: parent
          source: AlbumArt.resolve(media.player?.trackArtUrl ?? "")
          fillMode: Image.PreserveAspectCrop
          sourceSize: Qt.size(104, 104)
          asynchronous: true
          visible: status === Image.Ready
          layer.enabled: visible
          layer.effect: OpacityMask {
            maskSource: Rectangle {
              width: artImage.width
              height: artImage.height
              radius: Theme.radius_s
            }
          }
        }

        Text {
          anchors.centerIn: parent
          visible: artImage.status !== Image.Ready
          text: ""
          color: Theme.overlay1
          font.family: Theme.font_awesome
          font.weight: Font.Black
          font.pixelSize: 18
        }
      }

      Column {
        anchors.left: art.right
        anchors.leftMargin: 12
        anchors.right: controls.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Text {
          width: parent.width
          text: media.player?.trackTitle || media.player?.identity || ""
          color: Theme.text
          font.family: Theme.font_ui
          font.pixelSize: 14
          font.weight: Font.DemiBold
          elide: Text.ElideRight
        }

        Text {
          width: parent.width
          text: media.player?.trackArtist || ""
          visible: text.length > 0
          color: Theme.subtext0
          font.family: Theme.font_ui
          font.pixelSize: 12
          elide: Text.ElideRight
        }
      }

      Row {
        id: controls
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Repeater {
          model: [
            { action: "previous", glyph: "" },
            { action: "toggle", glyph: media.player?.isPlaying ? "" : "" },
            { action: "next", glyph: "" }
          ]

          delegate: Rectangle {
            id: control
            required property var modelData
            readonly property bool main: modelData.action === "toggle"
            width: main ? 40 : 32
            height: width
            radius: width / 2
            anchors.verticalCenter: parent?.verticalCenter
            color: main ? (controlMouse.pressed ? Theme.sapphire : Theme.blue)
              : controlMouse.containsMouse ? Theme.alpha(Theme.surface1, 0.8) : "transparent"

            Text {
              anchors.centerIn: parent
              text: control.modelData.glyph
              color: control.main ? Theme.crust : Theme.text
              font.family: Theme.font_awesome
              font.weight: Font.Black
              font.pixelSize: control.main ? 14 : 12
            }

            MouseArea {
              id: controlMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.wake()
                const player = media.player
                if (!player)
                  return
                if (control.modelData.action === "previous" && player.canGoPrevious)
                  player.previous()
                else if (control.modelData.action === "next" && player.canGoNext)
                  player.next()
                else if (control.modelData.action === "toggle" && player.canTogglePlaying)
                  player.togglePlaying()
                passwordField.forceActiveFocus()
              }
            }
          }
        }
      }
    }

    // Energia no canto inferior direito. Reiniciar e desligar pedem um
    // segundo clique (não há diálogo sobre o bloqueio).
    Row {
      id: power

      property string armed: ""

      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.margins: 28
      spacing: 10
      enabled: root.expanded
      opacity: root.expanded ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Config.ms(320); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }

      Timer {
        id: disarm
        interval: 3000
        onTriggered: power.armed = ""
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: power.armed !== ""
        text: power.armed === "reboot" ? "Clique de novo para reiniciar"
          : power.armed === "poweroff" ? "Clique de novo para desligar" : ""
        color: Theme.wallpaperText
        font.family: Theme.font_ui
        font.pixelSize: 13
        style: Text.Raised
        styleColor: "#66000000"
      }

      Repeater {
        model: [
          { action: "suspend", glyph: "", label: "Suspender" },
          { action: "reboot", glyph: "", label: "Reiniciar" },
          { action: "poweroff", glyph: "", label: "Desligar" }
        ]

        delegate: Rectangle {
          id: powerButton
          required property var modelData
          readonly property bool isArmed: power.armed === modelData.action
          width: 44
          height: 44
          radius: 22
          color: isArmed ? Theme.red
            : powerMouse.containsMouse ? Theme.alpha(Theme.surface1, 0.85) : Theme.alpha(Theme.crust, 0.6)
          border.width: 1
          border.color: Theme.alpha(Theme.wallpaperText, 0.15)
          scale: powerMouse.pressed ? 0.92 : 1

          Behavior on color { ColorAnimation { duration: Config.ms(150) } }
          Behavior on scale { NumberAnimation { duration: Config.ms(120); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve  } }

          Text {
            anchors.centerIn: parent
            text: powerButton.modelData.glyph
            color: powerButton.isArmed ? Theme.crust : Theme.text
            font.family: Theme.font_awesome
            font.weight: Font.Black
            font.pixelSize: 15
          }

          MouseArea {
            id: powerMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: root.keepAwake()
            onClicked: {
              root.wake()
              const action = powerButton.modelData.action
              if (action === "suspend") {
                Quickshell.execDetached(["systemctl", "suspend"])
              } else if (power.armed === action) {
                power.armed = ""
                Quickshell.execDetached(["systemctl", action])
              } else {
                power.armed = action
                disarm.restart()
              }
              passwordField.forceActiveFocus()
            }
          }
        }
      }
    }
  }

  // Estado do Caps Lock no teclado principal (hyprctl devices).
  Process {
    id: capsProbe

    property bool on: false

    function check(): void {
      if (!capsProbe.running && root.showLogin)
        capsProbe.running = true
    }

    command: ["hyprctl", "devices", "-j"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const keyboards = JSON.parse(text).keyboards ?? []
          const main = keyboards.find(k => k.main) ?? keyboards[0]
          capsProbe.on = main?.capsLock === true
        } catch (error) {
          capsProbe.on = false
        }
      }
    }
  }
}
