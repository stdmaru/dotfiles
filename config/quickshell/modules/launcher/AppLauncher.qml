pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import qs.components.common
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls
import "Calculator.js" as Calculator

// Lançador de aplicativos. Brota da barra do monitor ativo ou, sobre um
// aplicativo em tela cheia, aparece como um cartão flutuante.
PanelWindow {
  id: root

  required property ShellScreen targetScreen
  readonly property bool isTargetScreen: Launcher.screen === targetScreen
  // Preso à barra, ou flutuante onde não há barra à vista (outros monitores
  // ou aplicativo em tela cheia).
  readonly property bool attached: Launcher.attached
  property int selectedIndex: 0
  // Só anima depois que a janela aparece, senão a abertura começa invisível.
  property real openProgress: Launcher.open && isTargetScreen && backingWindowVisible ? 1 : 0
  onBackingWindowVisibleChanged: {
    if (backingWindowVisible) {
      TooltipManager.dismiss()
      listDelay.restart()
    } else {
      listDelay.stop()
      listReady = false
    }
  }
  // A lista só é montada depois que a janela já apareceu, para o clique
  // abrir o lançador na hora; ela surge em seguida com um fade.
  property bool listReady: false
  Timer {
    id: listDelay
    interval: 16
    onTriggered: root.listReady = true
  }
  onOpenProgressChanged: {
    if (isTargetScreen)
      Launcher.progress = openProgress
  }
  readonly property string query: searchField.text.trim()
  readonly property bool commandMode: query.startsWith(">")
  // "@nome": busca o jogo na loja da Steam para instalar.
  readonly property bool storeMode: Steam.enabled && query.startsWith("@")
  readonly property string storeTerm: storeMode ? query.slice(1).trim() : ""
  // Conta digitada na busca (Calculator.js): { text, copy, ... } ou null.
  readonly property var calc: commandMode || storeMode ? null : Calculator.evaluate(query)
  readonly property var selectedApp: visibleApps[selectedIndex] ?? null
  // Jogo da Steam selecionado: seus detalhes deslizam para fora do lançador.
  readonly property var selectedGame: selectedApp?.steamAppId ? Steam.byAppId[selectedApp.steamAppId] ?? null : null
  // Último jogo mostrado; fica no painel enquanto ele se recolhe. Lido de
  // Steam.byAppId para acompanhar o progresso de downloads.
  property string previewAppId: ""
  readonly property var previewGame: previewAppId ? Steam.byAppId[previewAppId] ?? null : null
  // Espera a seleção parar antes de trocar o jogo (navegação rápida).
  onSelectedGameChanged: previewDelay.restart()
  Timer {
    id: previewDelay
    interval: root.previewGame ? 90 : 140
    onTriggered: {
      if (root.selectedGame)
        root.previewAppId = root.selectedGame.appid
    }
  }
  // Entre dois jogos o painel continua aberto e só troca o conteúdo.
  readonly property bool previewShown: selectedGame !== null && previewGame !== null

  // Só consulta a loja depois de uma pausa na digitação.
  onStoreTermChanged: storeDebounce.restart()
  Timer {
    id: storeDebounce
    interval: 350
    onTriggered: Steam.searchStore(root.storeTerm)
  }

  screen: targetScreen
  visible: (Launcher.open || openProgress > 0) && isTargetScreen
  color: "transparent"
  focusable: Launcher.open && isTargetScreen
  aboveWindows: true
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "quickshell-launcher"
  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }

  Behavior on openProgress {
    NumberAnimation {
      duration: Config.motion_fast_spatial_ms
      easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
    }
  }

  Item {
    id: content
    anchors.fill: parent
    focus: true
    Keys.onEscapePressed: Launcher.close()

    // Clique fora fecha. Só o cartão flutuante escurece o fundo; preso à
    // barra, o lançador se comporta como os demais painéis.
    Rectangle {
      anchors.fill: parent
      color: root.attached ? "transparent" : Theme.scrim
      opacity: root.openProgress
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: Launcher.close()
      }
    }

    // Detalhes do jogo selecionado. Fica atrás do lançador e desliza para a
    // direita, como um disco saindo da capa. Ao fechar o lançador, o card não
    // volta: some junto com ele (preso à barra, recolhe para dentro dela).
    Item {
      id: gameSleeve

      readonly property real inset: 22
      // Só sai depois que o lançador terminou de abrir; fechando, fica onde
      // está e acompanha o lançador.
      readonly property bool shown: root.previewShown && (root.openProgress > 0.98 || !Launcher.open)
      // 0 = escondido atrás do lançador, 1 = todo à mostra.
      property real reveal: shown ? 1 : 0
      Behavior on reveal {
        // Com a janela escondida, volta ao lugar sem animar.
        enabled: root.openProgress > 0.01
        NumberAnimation {
          // Sai com um leve passo além do ponto; volta desacelerando, como
          // um disco assentando na capa.
          duration: gameSleeve.shown ? 420 : 300
          easing.type: Easing.BezierSpline; easing.bezierCurve: gameSleeve.shown ? Config.motion_pop_curve : Config.motion_standard_curve
          easing.overshoot: 0.9
        }
      }

      x: panel.x + panel.width - gamePanel.width
      y: panel.y + inset
      width: gamePanel.width * 2 + 12
      // Preso à barra, a área visível encolhe com o lançador.
      height: root.attached ? Math.max(0, panel.height - inset * 2) : gamePanel.height
      opacity: root.attached ? 1 : root.openProgress
      visible: reveal > 0.001 && gamePanel.width > 200
      clip: true

      Rectangle {
        id: gamePanel
        width: Math.min(400, content.width - panel.x - panel.width - 24)
        height: panel.targetHeight - gameSleeve.inset * 2
        x: (width + 12) * gameSleeve.reveal
        color: Theme.mantle
        radius: Theme.radius_l
        border.width: 1
        border.color: Theme.outline
        clip: true

        // Cliques no painel não fecham o lançador.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.AllButtons
        }

        SteamGameView {
          anchors.fill: parent
          anchors.margins: 12
          game: root.previewGame
          // O conteúdo some antes de o card entrar atrás do lançador.
          opacity: Math.max(0, gameSleeve.reveal * 1.6 - 0.6)
          onPlay: root.playPreview(false)
          onLibrary: root.playPreview(true)
          onUninstall: {
            const appid = root.previewAppId
            Launcher.close()
            Steam.uninstall(appid)
          }
        }
      }
    }

    // Preso à barra, o lançador ocupa o canto superior esquerdo: a lateral
    // esquerda se funde à moldura (ou continua reta a borda da barra, cujo
    // canto se endireita) e a direita desce da barra numa rampa.
    ShadowLayer {
      anchors.fill: parent
      visible: root.attached
      clipToWorkArea: true

      DockSilhouette {
        leftEdge: Config.frame_enabled ? "border" : "flush"
        rightEdge: "ramp"
        x: panel.x
        y: panel.y
        width: panel.width
        height: panel.height
      }
    }

    Rectangle {
      id: panel

      readonly property real targetHeight: Math.min(705, content.height - y - 24)

      width: Math.min(460, content.width - 24)
      x: root.attached
        ? (Config.frame_enabled ? Config.frame_thickness : Config.bar_margin)
        : (content.width - width) / 2
      y: root.attached ? Config.bar_bottom : Math.round(content.height * 0.14)
      height: root.attached ? targetHeight * root.openProgress : targetHeight
      opacity: root.attached ? 1 : root.openProgress
      scale: root.attached ? 1 : 0.97 + 0.03 * root.openProgress
      // Preso à barra, o fundo é a silhueta desenhada atrás.
      color: root.attached ? "transparent" : Theme.crust
      radius: Theme.radius_l
      border.width: root.attached ? 0 : 1
      border.color: Theme.outline
      clip: true

      // Cliques no painel não chegam ao fechamento por clique externo.
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
      }

      // O conteúdo mantém o tamanho final enquanto o painel cresce.
      Column {
        x: 14
        y: 14
        width: panel.width - 28
        height: panel.targetHeight - 28
        spacing: 10
        opacity: root.openProgress

        TextField {
          id: searchField
          width: parent.width
          height: 44
          placeholderText: Steam.enabled ? "Pesquisar aplicativos, jogos (@ instala) ou fazer contas…"
            : "Pesquisar aplicativos ou fazer contas…"
          selectByMouse: true
          color: Theme.text
          placeholderTextColor: Theme.overlay0
          font.family: Theme.font_ui
          font.pixelSize: 14
          leftPadding: 40
          rightPadding: 12
          background: Rectangle {
            radius: Theme.radius_m
            color: Theme.base
            border.width: 1
            border.color: searchField.activeFocus ? Theme.blue : Theme.outline

            Text {
              x: 14
              anchors.verticalCenter: parent.verticalCenter
              text: root.commandMode ? "\uf120" : root.storeMode ? "\uf11b" : root.calc ? "\uf1ec" : "\uf002"
              color: root.commandMode ? Theme.green : root.storeMode || root.calc ? Theme.blue : Theme.overlay1
              font.family: Theme.font_awesome
              font.weight: Font.Black
              font.pixelSize: 14
            }
          }
          onAccepted: root.submitSearch(false)
          Keys.onPressed: event => {
            // Ctrl+Enter: nova instância do item selecionado, mesmo aberto.
            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                && (event.modifiers & Qt.ControlModifier)) {
              root.submitSearch(true)
              event.accepted = true
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
              root.moveSelection(1)
              event.accepted = true
            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
              root.moveSelection(-1)
              event.accepted = true
            }
          }
        }

        // Resultado da conta digitada; Enter copia.
        Rectangle {
          id: calcCard
          width: parent.width
          height: 64
          visible: root.calc !== null
          radius: Theme.radius_m
          color: calcMouse.containsMouse ? Theme.surface1 : Theme.surface0

          Row {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            spacing: 12

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: "\uf1ec"
              color: Theme.blue
              font.family: Theme.font_awesome
              font.weight: Font.Black
              font.pixelSize: 20
            }

            Column {
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width - 20 - parent.spacing
              spacing: 2

              Text {
                width: parent.width
                text: root.calc ? `= ${root.calc.text}` : ""
                color: Theme.text
                font.family: Theme.font_ui
                font.pixelSize: 20
                font.weight: Font.DemiBold
                elide: Text.ElideRight
              }

              Text {
                width: parent.width
                text: root.calc ? `${root.calc.expression}  ·  Enter copia o resultado` : ""
                color: Theme.overlay1
                font.family: Theme.font_ui
                font.pixelSize: 11
                elide: Text.ElideMiddle
              }
            }
          }

          MouseArea {
            id: calcMouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: root.copyCalc()
          }
        }

        Item {
          width: parent.width
          height: parent.height - searchField.height - footer.height - parent.spacing * 2
            - (calcCard.visible ? calcCard.height + parent.spacing : 0)

          Column {
            anchors.centerIn: parent
            spacing: 10
            visible: root.commandMode
              || (root.query.length > 0 && root.visibleApps.length === 0 && !root.calc)

            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              text: root.commandMode ? "\uf120" : root.storeMode ? "\uf11b" : "\uf002"
              color: Theme.surface2
              font.family: Theme.font_awesome
              font.weight: Font.Black
              font.pixelSize: 26
            }

            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              text: root.storeMode
                ? (!root.storeTerm ? "Digite o nome de um jogo da sua biblioteca para instalar"
                  : Steam.storeLoading || root.storeTerm !== Steam.storeQuery ? "Buscando na loja da Steam…"
                  : Steam.storeFailed ? "Não foi possível acessar a loja da Steam"
                  : "Nenhum jogo da sua biblioteca com esse nome")
                : !root.commandMode ? "Nenhum aplicativo encontrado"
                : root.query.length > 1 ? "Enter executa o comando no terminal"
                : "Digite um comando para executar no terminal"
              color: Theme.subtext0
              font.family: Theme.font_ui
              font.pixelSize: 13
            }
          }

          // Enquanto a lista é montada, logo após a janela aparecer.
          Text {
            anchors.centerIn: parent
            visible: !root.listReady && !root.commandMode
            text: "Carregando…"
            color: Theme.overlay1
            font.family: Theme.font_ui
            font.pixelSize: 13
          }

          ListView {
            id: appList
            anchors.fill: parent
            clip: true
            spacing: 2
            model: root.visibleApps
            currentIndex: root.selectedIndex
            opacity: root.listReady ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Config.ms(150); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {
              policy: ScrollBar.AsNeeded
            }

            delegate: Item {
              id: appRow
              required property int index
              required property string key
              required property string name
              required property string subtitle
              required property string icon
              required property bool running
              required property bool newInstance
              required property int workspace
              required property var modelData
              // Download em andamento (0 a 1; -1 = nenhum ou sem tamanho).
              readonly property var download: modelData.download ?? null
              readonly property real progress: Steam.downloadProgress(download)
              width: appList.width
              height: 48

              Rectangle {
                anchors.fill: parent
                radius: Theme.radius_s
                color: root.selectedIndex === appRow.index ? Theme.surface0
                  : mouse.containsMouse ? Theme.baseHover : Theme.alpha(Theme.baseHover, 0)
              }

              Row {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 12

                Image {
                  anchors.verticalCenter: parent.verticalCenter
                  width: 32
                  height: 32
                  source: appRow.icon
                  sourceSize: appRow.modelData.cropIcon ? Qt.size(0, 64) : Qt.size(64, 64)
                  fillMode: appRow.modelData.cropIcon ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                  smooth: true
                  mipmap: true
                  asynchronous: true
                }

                Column {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - 32 - parent.spacing
                    - (badge.visible ? badge.width + parent.spacing : 0)
                  spacing: 1

                  Text {
                    width: parent.width
                    text: appRow.name
                    color: Theme.text
                    font.family: Theme.font_ui
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    text: appRow.subtitle
                    color: Theme.overlay1
                    font.family: Theme.font_ui
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    visible: text.length > 0
                  }

                  // Progresso do download.
                  Rectangle {
                    visible: appRow.download !== null
                    width: parent.width
                    height: 3
                    radius: 1.5
                    color: Theme.surface1

                    Rectangle {
                      width: parent.width * Math.max(0, appRow.progress)
                      height: parent.height
                      radius: parent.radius
                      color: appRow.download?.status === "running" ? Theme.blue : Theme.overlay1
                      Behavior on width { NumberAnimation { duration: Config.ms(300); easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve } }
                    }
                  }
                }

                // Em execução: mostra o workspace; nova instância: selo "+ nova".
                Rectangle {
                  id: badge
                  visible: appRow.running || appRow.download !== null //|| appRow.newInstance
                  anchors.verticalCenter: parent.verticalCenter
                  width: badgeRow.implicitWidth + 14
                  height: 22
                  radius: height / 2
                  color: Theme.surface1

                  Row {
                    id: badgeRow
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      visible: appRow.download !== null && !appRow.running
                      text: appRow.download?.status === "paused" ? "\uf04c" : "\uf019"
                      color: Theme.blue
                      font.family: Theme.font_awesome
                      font.weight: Font.Black
                      font.pixelSize: 9
                    }

                    Rectangle {
                      anchors.verticalCenter: parent.verticalCenter
                      visible: appRow.running
                      width: 6
                      height: 6
                      radius: 3
                      color: Theme.green
                    }

                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      visible: appRow.newInstance
                      text: "\uf067"
                      color: Theme.blue
                      font.family: Theme.font_awesome
                      font.weight: Font.Black
                      font.pixelSize: 9
                    }

                    Text {
                      text: appRow.download !== null && !appRow.running
                        ? (appRow.progress >= 0 ? `${Math.floor(appRow.progress * 100)}%` : "…")
                        : appRow.newInstance ? "nova"
                        : appRow.workspace > 0
                        ? Screens.workspaceLabel(appRow.workspace)
                        : "ativo"
                      color: Theme.text
                      font.family: Theme.font_ui
                      font.pixelSize: 11
                      font.weight: Font.DemiBold
                    }
                  }
                }
              }

              MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                // Passar o mouse seleciona (e mostra os detalhes do jogo).
                onPositionChanged: {
                  if (root.selectedIndex !== appRow.index)
                    root.selectedIndex = appRow.index
                }
                onClicked: root.activateKey(appRow.key)
              }
            }
          }
        }

        Text {
          id: footer
          width: parent.width
          height: 16
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: root.calc ? "Enter copia o resultado  ·  Ctrl+Enter abre o app selecionado  ·  Esc fechar"
            : root.storeMode
            ? "↑↓ navegar  ·  Enter instalar  ·  Ctrl+Enter página na loja  ·  Esc fechar"
            : root.selectedApp?.steamAppId
            ? (root.selectedApp.download ? "Enter ver downloads" : "Enter jogar")
              + "  ·  Ctrl+Enter biblioteca  ·  @ instalar jogo  ·  Esc fechar"
            : "↑↓ navegar  ·  Enter abrir  ·  Ctrl+Enter nova janela  ·  > comando  ·  = conta  ·  Esc fechar"
          color: Theme.overlay0
          font.family: Theme.font_ui
          font.pixelSize: 10
        }
      }
    }


  }

  Connections {
    target: Launcher

    // Busca pedida com o lançador já aberto (qs ipc call launcher search).
    function onPendingQueryChanged(): void {
      if (Launcher.open && root.isTargetScreen && Launcher.pendingQuery) {
        searchField.text = Launcher.pendingQuery
        Launcher.pendingQuery = ""
      }
    }

    function onOpenChanged(): void {
      if (Launcher.open && root.isTargetScreen) {
        Steam.refresh()
        root.previewAppId = ""
        searchField.text = Launcher.pendingQuery
        Launcher.pendingQuery = ""
        root.selectedIndex = 0

        Qt.callLater(() => {
          appList.positionViewAtBeginning()
          searchField.forceActiveFocus()
        })
      } else {
        Qt.callLater(() => appList.positionViewAtBeginning())
      }
    }
  }
  // Lista do lançador: primeiro as janelas abertas no monitor do lançador,
  // depois os aplicativos instalados (os abertos em algum lugar primeiro).
  // Aplicativos instalados, já com o ícone resolvido. Só muda quando a
  // lista de .desktop muda, então reabrir o lançador não refaz o trabalho.
  readonly property var installedApps: DesktopEntries.applications.values
    .filter(entry => !entry.noDisplay
      && !(Steam.enabled && /steam:\/\/rungameid\//.test(entry.execString ?? "")))
    .map(entry => ({
      key: `installed:${entry.id}`,
      name: entry.name,
      subtitle: entry.genericName || entry.comment || "",
      icon: Quickshell.iconPath(entry.icon, "application-x-executable"),
      running: false,
      newInstance: false,
      workspace: 0,
      entry,
      toplevel: null,
      steamAppId: ""
    }))
  // Jogos instalados da Steam (controllers/Steam.qml), abertos pela Steam.
  readonly property var steamGames: !Steam.enabled ? [] : Steam.games.map(game => ({
      key: `steam:${game.appid}`,
      name: game.name,
      subtitle: game.download ? Steam.downloadText(game.download)
        : [
          "Steam",
          game.lastPlayed > 0 ? `jogado ${Utils.formatRelativeTime(Date.now() - game.lastPlayed)}` : "nunca jogado",
          game.playtime > 0 ? Steam.formatPlaytime(game.playtime) : "",
          game.achievements ? `${game.achievements.unlocked}/${game.achievements.total} conquistas` : ""
        ].filter(part => part).join(" · "),
      download: game.download,
      keywords: "steam jogo game",
      icon: game.icon || game.header || Quickshell.iconPath("applications-games", "application-x-executable"),
      running: false,
      newInstance: false,
      workspace: 0,
      entry: null,
      toplevel: null,
      steamAppId: game.appid
    }))

  // Resultados da loja (@nome). Jogos já instalados abrem direto.
  readonly property var storeRows: Steam.storeQuery !== root.storeTerm ? [] : Steam.storeResults.map(item => {
      const owned = Steam.byAppId[item.appid]
      return {
        key: `store:${item.appid}`,
        name: item.name,
        subtitle: owned?.download ? Steam.downloadText(owned.download)
          : owned ? "Instalado · Enter joga"
          : "Não instalado · Enter instala pela Steam",
        icon: owned?.icon || item.icon || item.image,
        // Arte horizontal da loja (sem ícone em cache): recorta o centro.
        cropIcon: !owned?.icon && !item.icon,
        running: false,
        newInstance: false,
        workspace: 0,
        entry: null,
        toplevel: null,
        steamAppId: item.appid,
        store: true,
        installed: owned?.installed ?? false,
        download: owned?.download ?? null
      }
    })

  property var visibleApps: {
    if (!root.listReady) return []
    const query = searchField.text.trim().toLocaleLowerCase()
    if (query.startsWith(">")) return []
    if (root.storeMode) return root.storeRows
    const normalize = id => (id ?? "").toLowerCase().replace(/\.desktop$/, "")
    const screenName = root.targetScreen?.name ?? ""
    const windows = Hyprland.toplevels.values.filter(window =>
      (window.monitor?.name ?? window.workspace?.monitor?.name ?? "") === screenName)

    // Agrupa as janelas por aplicativo, uma linha por workspace.
    const groups = new Map()
    for (const window of windows) {
      const appId = window.wayland?.appId ?? ""
      if (!appId) continue
      const game = Steam.enabled ? Steam.gameForToplevel(window) : null
      // Janelas de jogos não pertencem ao .desktop da Steam.
      const entry = game || Steam.appIdFromWindow(appId) ? null : DesktopEntries.heuristicLookup(appId)
      const groupId = game ? `steam:${game.appid}` : entry?.id ? normalize(entry.id) : normalize(appId)
      if (!groups.has(groupId))
        groups.set(groupId, { entry, appId, rows: new Map() })
      const workspaceId = window.workspace?.id ?? 0
      const rows = groups.get(groupId).rows
      if (rows.has(workspaceId)) continue
      rows.set(workspaceId, {
        key: `running:${groupId}@${workspaceId}`,
        name: window.title || game?.name || entry?.name || appId,
        subtitle: game ? `${game.name} · Steam` : entry?.name || entry?.genericName || "Em execução",
        keywords: game ? "steam jogo game" : "",
        icon: game ? game.icon || game.header : Utils.getAppIcon(appId, "application-x-executable"),
        running: true,
        newInstance: false,
        workspace: workspaceId,
        entry,
        toplevel: window,
        steamAppId: game?.appid ?? ""
      })
    }

    const running = []
    const runningEntryIds = new Set()
    const sortedGroups = Array.from(groups.values()).sort((a, b) =>
      (a.entry?.name ?? a.appId).localeCompare(b.entry?.name ?? b.appId))
    for (const group of sortedGroups) {
      running.push(...Array.from(group.rows.values()).sort((a, b) => a.workspace - b.workspace))
      if (group.entry)
        runningEntryIds.add(normalize(group.entry.id))
    }

    // Abertos em outros monitores vêm logo depois, antes dos demais. Jogos
    // entram pelo appid ("steam:1234").
    const runningGames = new Set(Object.keys(Steam.runningGames))
    const keyOf = app => app.steamAppId ? `steam:${app.steamAppId}` : normalize(app.entry.id)
    const openElsewhere = new Set(Hyprland.toplevels.values
      .map(window => DesktopEntries.heuristicLookup(window.wayland?.appId ?? "")?.id)
      .filter(id => id)
      .map(normalize)
      .concat(Array.from(runningGames, id => `steam:${id}`)))
    const installed = root.installedApps
      .map(app => {
        // Já aberto neste monitor: abrir daqui cria outra janela.
        if (!runningEntryIds.has(normalize(app.entry.id)))
          return app
        return Object.assign({}, app, { newInstance: true })
      })
      // Um jogo aberto neste monitor já aparece como janela acima.
      .concat(root.steamGames.filter(game => !groups.has(`steam:${game.steamAppId}`)))
      .sort((a, b) => {
        const openA = openElsewhere.has(keyOf(a)) ? 0 : 1
        const openB = openElsewhere.has(keyOf(b)) ? 0 : 1
        return openA - openB || a.name.localeCompare(b.name)
      })
    const allApps = running.concat(installed)
    if (!query) return allApps
    return allApps.filter(app =>
      `${app.name} ${app.subtitle} ${app.keywords ?? ""} ${app.entry?.id ?? ""} ${(app.entry?.keywords ?? []).join(" ")}`
        .toLocaleLowerCase()
        .includes(query)
    )
  }
  onVisibleAppsChanged: {
      selectedIndex = visibleApps.length > 0 ? 0 : -1
      Qt.callLater(() => appList.positionViewAtBeginning())
  }
  function selectItem(index: int): void {
    if (index < 0 || index >= visibleApps.length)
      return
    selectedIndex = index
    appList.currentIndex = index
  }
  function moveSelection(direction: int): void {
    if (visibleApps.length === 0)
      return
    const next = selectedIndex < 0
      ? (direction > 0 ? 0 : visibleApps.length - 1)
      : (selectedIndex + direction + visibleApps.length) % visibleApps.length
    selectedIndex = next
    appList.currentIndex = next
    appList.positionViewAtIndex(next, ListView.Contain)
  }
  function activateApp(app: var, forceNew: bool): void {
    Launcher.close()
    // Resultado da loja: instala (ou joga, se já instalado); Ctrl+Enter
    // abre a página na loja.
    if (app.store) {
      if (forceNew)
        Steam.openStorePage(app.steamAppId)
      else if (app.download)
        Steam.showDownloads()
      else if (app.installed)
        Steam.launch(app.steamAppId)
      else
        Steam.install(app.steamAppId)
      return
    }
    // Jogo da Steam: Ctrl+Enter mostra o jogo na biblioteca; baixando, abre
    // os downloads.
    if (app.steamAppId && (forceNew || !app.running)) {
      if (forceNew)
        Steam.showInLibrary(app.steamAppId)
      else if (app.download)
        Steam.showDownloads()
      else
        Steam.launch(app.steamAppId)
      return
    }
    if (forceNew && app.entry) {
      launchNewInstance(app.entry)
      return
    }
    if (app.running && app.toplevel) {
      if (app.toplevel.workspace) app.toplevel.workspace.activate()
      Qt.callLater(() => app.toplevel.wayland?.activate())
      return
    }
    if (app.newInstance && app.entry) {
      launchNewInstance(app.entry)
      return
    }
    app.entry?.execute()
  }
  // Botões do painel do jogo: jogar (ou ver downloads) / abrir na Steam.
  function playPreview(inSteam: bool): void {
    const game = root.previewGame
    if (!game)
      return
    Launcher.close()
    if (inSteam)
      Steam.showInLibrary(game.appid)
    else if (game.installed)
      Steam.launch(game.appid)
    else
      Steam.showDownloads()
  }
  // Prefere a ação "nova janela" do .desktop (Firefox, VS Code...): só
  // executar o aplicativo costuma apenas focar a janela já aberta.
  function launchNewInstance(entry: var): void {
    const action = (entry.actions ?? []).find(candidate =>
      /new.*window|new.*instance/i.test(candidate.id) && !/private|incognito/i.test(candidate.id))
    if (action)
      action.execute()
    else
      entry.execute()
  }
  function activateKey(key: string): void {
    const app = visibleApps.find(candidate => candidate.key === key)
    if (app)
      activateApp(app, false)
  }
  // Copia o resultado da conta (sem separador de milhar) e fecha.
  function copyCalc(): void {
    if (!root.calc)
      return
    Quickshell.clipboardText = root.calc.copy
    Launcher.close()
  }
  function submitSearch(forceNew: bool): void {
    const query = searchField.text.trim()
    if (root.calc && !forceNew) {
      root.copyCalc()
      return
    }
    if (query.startsWith(">")) {
      const command = query.slice(1).trim()
      if (!command) return
      Launcher.close()
      Quickshell.execDetached([
          Config.terminal,
          "-e",
          "sh",
          "-lc",
          `${command};`
      ])
      return
    }
    if (visibleApps.length > 0) {
      const selectedApp = selectedIndex >= 0 && selectedIndex < visibleApps.length
        ? visibleApps[selectedIndex]
        : visibleApps[0]
      activateApp(selectedApp, forceNew === true)
    }
  }
}
