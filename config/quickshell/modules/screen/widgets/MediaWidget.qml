import qs.controllers
import QtQuick

// Música tocando, direto sobre o papel de parede (sem cartão). Some sem
// player ativo.
Item {
  id: root

  readonly property bool available: Lyrics.player !== null

  visible: available
  height: desktopMedia.height + 30

  DesktopMedia {
    id: desktopMedia
    y: 4
    width: parent.width
  }
}
