// Prévia da tela de bloqueio numa janela comum, sem bloquear a sessão:
//   quickshell -p ~/.config/quickshell/lock-preview.qml
// A senha digitada aqui não é validada (Session.authenticate só age bloqueado).
import qs.modules.lock
import Quickshell
import QtQuick

ShellRoot {
  FloatingWindow {
    implicitWidth: 1600
    implicitHeight: 900
    color: "#1b1530"
    title: "Prévia do bloqueio"

    Image {
      anchors.fill: parent
      source: `file://${Quickshell.shellDir}/../../wallpaper/2.jpeg`
      fillMode: Image.PreserveAspectCrop
    }

    LockContent {
      anchors.fill: parent
      preview: true
    }
  }
}
