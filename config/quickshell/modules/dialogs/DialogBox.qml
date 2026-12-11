pragma ComponentBehavior: Bound

import qs.config
import qs.controllers
import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls

PanelWindow {
    id: root

    required property ShellScreen targetScreen
    property bool closeOnOutsideClick: true
    readonly property bool isTargetScreen: targetScreen.name === Dialogs.targetScreenName
    property real progress: Dialogs.open ? 1 : 0

    screen: targetScreen
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    visible: (Dialogs.open || progress > 0) && isTargetScreen
    color: "transparent"
    focusable: Dialogs.open && isTargetScreen
    aboveWindows: true
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay

    Behavior on progress {
        NumberAnimation {
            duration: Dialogs.open ? 160 : 130
            easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve
        }
    }

    Item {
        id: overlay
        anchors.fill: parent
        focus: Dialogs.open && root.isTargetScreen
        Keys.onEscapePressed: Dialogs.close()
        Keys.onReturnPressed: root.submit()
        Keys.onEnterPressed: root.submit()

        Rectangle {
            id: backdrop
            anchors.fill: parent
            color: Theme.scrimStrong
            opacity: root.progress

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onClicked: {
                    if (root.closeOnOutsideClick && Dialogs.open)
                        Dialogs.close()
                }
            }
        }

        Rectangle {
            id: card
            width: Math.min(440, parent.width - 40)
            height: Math.min(parent.height - 40, cardContent.implicitHeight + 38)
            anchors.centerIn: parent
            radius: Theme.radius_l
            color: Theme.mantle
            border.width: 1
            border.color: Theme.outline
            opacity: root.progress
            scale: 0.96 + root.progress * 0.04
            clip: true

            // Troca de passo em assistentes: a altura acompanha o conteúdo.
            Behavior on height {
                enabled: root.progress === 1
                NumberAnimation { duration: Config.ui_color_ms * 1.5; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onClicked: mouse => mouse.accepted = true
            }

            Column {
                id: cardContent
                width: parent.width - 40
                anchors.centerIn: parent
                spacing: 16

                Row {
                    width: parent.width
                    spacing: 12

                    Item {
                        id: titleIconContainer
                        visible: Dialogs.icon.length > 0
                        width: visible ? 30 : 0
                        height: 30
                        anchors.verticalCenter: parent.verticalCenter

                        Text {
                            anchors.centerIn: parent
                            width: parent.width
                            height: parent.height
                            text: Dialogs.icon
                            color: Dialogs.iconColor
                            font.family: Theme.font_nerd
                            font.pixelSize: 26
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }

                    Text {
                        width: parent.width - closeButton.width - parent.spacing
                            - (titleIconContainer.visible ? titleIconContainer.width + parent.spacing : 0)
                        text: Dialogs.title
                        color: Theme.text
                        font.family: Theme.font_ui
                        font.pixelSize: 18
                        font.weight: Font.DemiBold
                        verticalAlignment: Text.AlignVCenter
                        wrapMode: Text.Wrap
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Button {
                        id: closeButton
                        width: 30
                        height: 30
                        anchors.verticalCenter: parent.verticalCenter
                        text: "×"
                        onClicked: Dialogs.close()

                        contentItem: Text {
                            text: closeButton.text
                            color: Theme.subtext0
                            font.family: Theme.font_ui
                            font.pixelSize: 22
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                        background: Rectangle {
                            radius: Theme.radius_s
                            color: closeButton.down ? Theme.surface1 : closeButton.hovered ? Theme.surface0 : Theme.alpha(Theme.surface0, 0)
                        }
                    }
                }

                Text {
                    width: parent.width
                    visible: Dialogs.message.length > 0
                    text: Dialogs.message
                    color: Theme.subtext0
                    font.family: Theme.font_ui
                    font.pixelSize: 14
                    wrapMode: Text.Wrap
                    lineHeight: 1.2
                    textFormat: Text.StyledText
                    linkColor: Theme.blue
                    onLinkActivated: link => Qt.openUrlExternally(link)

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.NoButton
                        cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor
                    }
                }

                Column {
                    id: fieldsColumn
                    width: parent.width
                    spacing: 12
                    visible: Dialogs.mode === "input" && Dialogs.fields.length > 0

                    Repeater {
                        id: fieldsRepeater
                        model: Dialogs.fields

                        delegate: Column {
                            id: fieldDelegate
                            required property var modelData
                            required property int index
                            property alias inputField: field
                            readonly property bool isText: modelData.type !== "choice"
                                && modelData.type !== "summary"
                            width: fieldsColumn.width
                            spacing: 6
                            visible: Dialogs.fieldVisible(modelData)

                            Text {
                                width: parent.width
                                visible: fieldDelegate.modelData.label.length > 0
                                text: fieldDelegate.modelData.label
                                color: Theme.subtext0
                                font.family: Theme.font_ui
                                font.pixelSize: 12
                            }

                            TextField {
                                id: field
                                visible: fieldDelegate.isText
                                width: parent.width
                                height: 42
                                text: fieldDelegate.modelData.value
                                placeholderText: fieldDelegate.modelData.placeholder
                                echoMode: fieldDelegate.modelData.password ? TextInput.Password : TextInput.Normal
                                color: Theme.text
                                placeholderTextColor: Theme.overlay0
                                font.family: Theme.font_ui
                                font.pixelSize: 14
                                leftPadding: 12
                                rightPadding: 12
                                selectByMouse: true
                                enabled: !Dialogs.busy
                                background: Rectangle {
                                    radius: Theme.radius_s
                                    color: Theme.crust
                                    border.width: field.activeFocus ? 2 : 1
                                    border.color: field.activeFocus ? Theme.blue : Theme.outline
                                }
                                onTextChanged: Dialogs.setInputValue(fieldDelegate.modelData.key, text)
                                onAccepted: root.submit()
                            }

                            // Resumo: um valor já definido e um botão para mudá-lo.
                            Rectangle {
                                visible: fieldDelegate.modelData.type === "summary"
                                width: parent.width
                                height: Math.max(48, summaryTexts.implicitHeight + 18)
                                radius: Theme.radius_s
                                color: Theme.crust
                                border.width: 1
                                border.color: Theme.outline

                                Text {
                                    id: summaryGlyph
                                    visible: fieldDelegate.modelData.glyph.length > 0
                                    anchors.left: parent.left
                                    anchors.leftMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: visible ? 20 : 0
                                    horizontalAlignment: Text.AlignHCenter
                                    text: fieldDelegate.modelData.glyph
                                    color: Theme.blue
                                    font.family: Theme.font_nerd
                                    font.pixelSize: 16
                                }

                                Column {
                                    id: summaryTexts
                                    anchors.left: summaryGlyph.right
                                    anchors.leftMargin: summaryGlyph.visible ? 10 : 12
                                    anchors.right: summaryAction.left
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 2

                                    Text {
                                        width: parent.width
                                        text: fieldDelegate.modelData.value
                                        elide: Text.ElideRight
                                        color: Theme.text
                                        font.family: Theme.font_ui
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }

                                    Text {
                                        width: parent.width
                                        visible: text.length > 0
                                        text: fieldDelegate.modelData.placeholder
                                        elide: Text.ElideRight
                                        color: Theme.subtext0
                                        font.family: Theme.font_ui
                                        font.pixelSize: 11
                                    }
                                }

                                Button {
                                    id: summaryAction
                                    visible: !!fieldDelegate.modelData.action
                                    anchors.right: parent.right
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: visible ? summaryActionText.implicitWidth + 24 : 0
                                    height: 30
                                    enabled: !Dialogs.busy
                                    onClicked: Dialogs.choose({ value: fieldDelegate.modelData.action.value, role: "normal" })

                                    contentItem: Text {
                                        id: summaryActionText
                                        text: fieldDelegate.modelData.action?.text ?? ""
                                        color: Theme.text
                                        font.family: Theme.font_ui
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                    background: Rectangle {
                                        radius: Theme.radius_s
                                        color: summaryAction.down ? Theme.surface1
                                            : summaryAction.hovered ? Theme.surface0 : Theme.base
                                        border.width: 1
                                        border.color: Theme.outline

                                        Behavior on color {
                                            ColorAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                                        }
                                    }
                                }
                            }

                            // Escolha: lista de cartões, um selecionado.
                            Column {
                                id: choiceColumn
                                visible: fieldDelegate.modelData.type === "choice"
                                width: parent.width
                                spacing: 6

                                Repeater {
                                    model: fieldDelegate.modelData.type === "choice" ? fieldDelegate.modelData.options : []

                                    delegate: Rectangle {
                                        id: choice

                                        required property var modelData
                                        readonly property bool selected:
                                            Dialogs.values[fieldDelegate.modelData.key] === modelData.value

                                        width: choiceColumn.width
                                        height: Math.max(42, choiceTexts.implicitHeight + 18)
                                        radius: Theme.radius_s
                                        color: choiceArea.pressed ? Theme.surface1
                                            : choice.selected || choiceArea.containsMouse ? Theme.surface0
                                            : Theme.crust
                                        border.width: choice.selected ? 2 : 1
                                        border.color: choice.selected ? Theme.blue : Theme.outline

                                        Behavior on color {
                                            ColorAnimation { duration: Config.ui_color_ms; easing.type: Easing.BezierSpline; easing.bezierCurve: Config.motion_standard_curve }
                                        }

                                        Text {
                                            id: choiceGlyph
                                            visible: choice.modelData.glyph.length > 0
                                            anchors.left: parent.left
                                            anchors.leftMargin: 12
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: visible ? 20 : 0
                                            horizontalAlignment: Text.AlignHCenter
                                            text: choice.modelData.glyph
                                            color: choice.selected ? Theme.blue : Theme.overlay1
                                            font.family: Theme.font_nerd
                                            font.pixelSize: 16
                                        }

                                        Column {
                                            id: choiceTexts
                                            anchors.left: choiceGlyph.right
                                            anchors.leftMargin: choiceGlyph.visible ? 10 : 12
                                            anchors.right: choiceMark.left
                                            anchors.rightMargin: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 2

                                            Text {
                                                width: parent.width
                                                text: choice.modelData.label
                                                elide: Text.ElideRight
                                                color: Theme.text
                                                font.family: Theme.font_ui
                                                font.pixelSize: 13
                                                font.weight: Font.DemiBold
                                            }

                                            Text {
                                                width: parent.width
                                                visible: text.length > 0
                                                text: choice.modelData.description
                                                wrapMode: Text.Wrap
                                                color: Theme.subtext0
                                                font.family: Theme.font_ui
                                                font.pixelSize: 11
                                            }
                                        }

                                        Rectangle {
                                            id: choiceMark
                                            anchors.right: parent.right
                                            anchors.rightMargin: 12
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 16
                                            height: 16
                                            radius: 8
                                            color: "transparent"
                                            border.width: 2
                                            border.color: choice.selected ? Theme.blue : Theme.overlay0

                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: 8
                                                height: 8
                                                radius: 4
                                                color: Theme.blue
                                                visible: choice.selected
                                            }
                                        }

                                        MouseArea {
                                            id: choiceArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: !Dialogs.busy
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Dialogs.setInputValue(fieldDelegate.modelData.key, choice.modelData.value)
                                            onDoubleClicked: root.submit()
                                        }
                                    }
                                }
                            }

                            Text {
                                width: parent.width
                                visible: text.length > 0
                                text: fieldDelegate.modelData.description
                                wrapMode: Text.Wrap
                                color: Theme.overlay1
                                font.family: Theme.font_ui
                                font.pixelSize: 11
                                textFormat: Text.StyledText
                                linkColor: Theme.blue
                                onLinkActivated: link => Qt.openUrlExternally(link)

                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.NoButton
                                    cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor
                                }
                            }
                        }
                    }
                }

                // Erro da validação; o diálogo continua aberto.
                Row {
                    width: parent.width
                    spacing: 8
                    visible: Dialogs.error.length > 0

                    Text {
                        id: errorGlyph
                        text: "\uf071"
                        color: Theme.red
                        font.family: Theme.font_nerd
                        font.pixelSize: 13
                    }

                    Text {
                        width: parent.width - errorGlyph.width - parent.spacing
                        text: Dialogs.error
                        wrapMode: Text.Wrap
                        color: Theme.red
                        font.family: Theme.font_ui
                        font.pixelSize: 12
                    }
                }

                Flow {
                    id: optionsFlow
                    width: parent.width
                    spacing: 8
                    flow: Flow.LeftToRight
                    layoutDirection: Qt.RightToLeft
                    height: childrenRect.height

                    Repeater {
                        model: Dialogs.options

                        delegate: Button {
                            required property var modelData
                            implicitWidth: Math.max(88, optionText.implicitWidth + 28)
                            height: 38
                            enabled: !Dialogs.busy
                            opacity: enabled || modelData.role === "primary" ? 1 : 0.5
                            onClicked: Dialogs.choose(modelData)

                            contentItem: Text {
                                id: optionText
                                text: Dialogs.busy && modelData.role === "primary" ? "Verificando…" : modelData.text
                                color: modelData.role === "primary" ? Theme.crust : Theme.text
                                font.family: Theme.font_ui
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            background: Rectangle {
                                radius: Theme.radius_s
                                color: modelData.role === "primary"
                                    ? (parent.down ? Theme.sapphire : Theme.blue)
                                    : (parent.down ? Theme.surface1 : parent.hovered ? Theme.surface0 : Theme.base)
                                border.width: modelData.role === "primary" ? 0 : 1
                                border.color: Theme.outline
                            }
                        }
                    }
                }
            }
        }
    }

    Connections {
        target: Dialogs
        function onOpenChanged(): void {
            if (Dialogs.open && root.isTargetScreen && Dialogs.mode === "input")
                Qt.callLater(root.focusFirstInput)
        }
        // Próximo passo de um assistente, com o diálogo já aberto.
        function onSerialChanged(): void {
            if (Dialogs.open && root.isTargetScreen) {
                if (Dialogs.mode === "input")
                    Qt.callLater(root.focusFirstInput)
                else
                    overlay.forceActiveFocus()
            }
        }
        // Campos que aparecem por uma escolha recebem o foco.
        function onValuesChanged(): void {
            if (Dialogs.open && root.isTargetScreen && !root.activeTextField())
                Qt.callLater(root.focusFirstInput)
        }
    }

    function activeTextField(): bool {
        for (let i = 0; i < fieldsRepeater.count; i++) {
            const item = fieldsRepeater.itemAt(i)
            if (item?.isText && item.inputField.activeFocus)
                return true
        }
        return false
    }

    function focusFirstInput(): void {
        for (let i = 0; i < fieldsRepeater.count; i++) {
            const item = fieldsRepeater.itemAt(i)
            if (item?.isText && item.visible) {
                item.inputField.forceActiveFocus()
                return
            }
        }
        overlay.forceActiveFocus()
    }

    function submit(): void {
        const primary = Dialogs.options.find(option => option.role === "primary")
        Dialogs.choose(primary ?? Dialogs.options[Dialogs.options.length - 1])
    }
}
