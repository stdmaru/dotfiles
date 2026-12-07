pragma ComponentBehavior: Bound

import qs.controllers
import QtQuick

// Copia as imagens das notificações para o histórico assim que elas chegam,
// mesmo que nenhum cartão apareça (não perturbe, tela bloqueada, bandeja
// fechada). As imagens do serviço de notificações somem junto com a
// notificação, e arquivos temporários do app podem ser apagados; sem a cópia,
// o cartão ficaria com a imagem em branco.
//
// Precisa estar numa janela para renderizar a imagem, mas não aparece: fica
// num canto de 1 px, transparente.
Item {
    id: root

    readonly property int captureSize: 96

    width: 1
    height: 1
    clip: true
    opacity: 0

    Repeater {
        model: Notifications.imageCaptures

        delegate: Image {
            id: capture

            required property var modelData
            property bool grabbing: false
            property int attempts: 0

            width: root.captureSize
            height: root.captureSize
            source: modelData?.image ?? ""
            sourceSize: Qt.size(root.captureSize, root.captureSize)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true

            onStatusChanged: {
                if (status === Image.Ready)
                    grab()
                else if (status === Image.Error)
                    Notifications.imageCaptureFailed(modelData)
            }

            Component.onCompleted: {
                if (status === Image.Ready)
                    grab()
            }

            function grab(): void {
                if (grabbing || !modelData)
                    return
                // Recém-criada, a imagem ainda pode não estar na janela.
                if (!capture.Window.window) {
                    if (++attempts > 20)
                        Notifications.imageCaptureFailed(modelData)
                    else
                        retry.start()
                    return
                }

                grabbing = true
                const entry = modelData
                const path = `${Notifications.tempImagePrefix}${entry.uid}-${Math.random().toString(36).slice(2)}.png`
                const started = capture.grabToImage(result => {
                    if (result && result.saveToFile(path))
                        Notifications.captureNotificationImage(entry, path)
                    else {
                        Notifications.queueTempImageRemoval(path)
                        Notifications.imageCaptureFailed(entry)
                    }
                }, Qt.size(root.captureSize, root.captureSize))
                if (!started) {
                    grabbing = false
                    if (++attempts > 20)
                        Notifications.imageCaptureFailed(entry)
                    else
                        retry.start()
                }
            }

            Timer {
                id: retry
                interval: 100
                onTriggered: capture.grab()
            }
        }
    }
}
