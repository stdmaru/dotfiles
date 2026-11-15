pragma Singleton

import qs.config
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.controllers

Singleton {
    id: root

    property bool open: false
    property string mode: "notice"
    property string title: ""
    property string message: ""
    property string icon: ""
    property string iconColor: Theme.blue
    property string targetScreenName: Screens.primaryName
    property var options: []
    property var fields: []
    property var values: ({})
    property bool openPending: false
    // Chamado uma única vez com (value, inputValues) quando o usuário escolhe
    // uma opção; descartado se o diálogo for fechado sem escolha.
    property var acceptCallback: null
    // Validação assíncrona da opção principal: validate(value, values, done),
    // com done("") para aceitar ou done("mensagem") para manter o diálogo
    // aberto exibindo o erro.
    property var validator: null
    property bool busy: false
    property string error: ""
    // Muda a cada diálogo preparado; respostas de validações de um diálogo
    // anterior são descartadas.
    property int serial: 0

    signal accepted(var value, var inputValues)
    signal rejected()

    Process {
        id: cursorPosition
        command: ["hyprctl", "cursorpos"]

        stdout: StdioCollector {
            id: cursorOutput
        }

        onExited: (exitCode, exitStatus) => root.finishOpen(exitCode, cursorOutput.text)
    }

    function normalizeOptions(options, defaults): var {
        const source = options && options.length ? options : defaults
        return source.map((option, index) => {
            if (typeof option === "string")
                return { text: option, value: option, role: index === source.length - 1 ? "primary" : "normal" }

            return {
                text: String(option.text ?? option.label ?? "Opção"),
                value: option.value ?? option.id ?? option.text ?? option.label ?? index,
                role: String(option.role ?? (index === source.length - 1 ? "primary" : "normal"))
            }
        })
    }

    function prepare(kind, dialogTitle, dialogMessage, dialogIcon, dialogIconColor, onAccept): void {
        root.acceptCallback = typeof onAccept === "function" ? onAccept : null
        root.mode = kind
        root.title = dialogTitle || ""
        root.message = dialogMessage || ""
        root.icon = String(dialogIcon || "")
        root.iconColor = String(dialogIconColor || Theme.blue)
        root.values = ({})
        root.validator = null
        root.busy = false
        root.error = ""
        root.serial++
        // Com um diálogo já aberto, o novo só troca o conteúdo (assistentes
        // de vários passos), no mesmo monitor.
        if (root.open)
            return
        root.targetScreenName = Hyprland.focusedMonitor?.name ?? Screens.primaryName
        root.openPending = true
    }

    function beginOpen(): void {
        if (!root.openPending || cursorPosition.running)
            return
        cursorPosition.running = true
    }

    function finishOpen(exitCode, cursorText): void {
        if (!root.openPending)
            return

        // Abre no monitor onde o cursor está; as telas do Quickshell já
        // consideram a rotação, ao contrário do tamanho bruto do monitor.
        if (exitCode === 0) {
            const match = String(cursorText).trim().match(/(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/)
            const screen = match ? Screens.at(Number(match[1]), Number(match[2])) : null
            if (screen)
                root.targetScreenName = screen.name
        }
        if (!Screens.byName(root.targetScreenName))
            root.targetScreenName = Screens.primaryName

        root.openPending = false
        root.open = true
    }

    function showNotice(message, title, icon, iconColor, onAccept): void {
        root.prepare("notice", title || "Aviso", message, icon, iconColor, onAccept)
        root.fields = []
        root.options = root.normalizeOptions([], [{ text: "OK", value: "ok", role: "primary" }])
        root.beginOpen()
    }

    function showPrompt(message, options, title, icon, iconColor, onAccept): void {
        root.prepare("prompt", title || "Confirmação", message, icon, iconColor, onAccept)
        root.fields = []
        root.options = root.normalizeOptions(options, [
            { text: "Cancelar", value: "cancel", role: "normal" },
            { text: "OK", value: "ok", role: "primary" }
        ])
        root.beginOpen()
    }

    function showInputs(message, fields, options, title, icon, iconColor, onAccept): void {
        root.showForm({ message, fields, options, title, icon, iconColor, accept: onAccept })
    }

    // Formulário completo. spec: {
    //   title, message (aceita <a href>, <b>, <br>), icon, iconColor,
    //   fields: [{ key, type: "text" | "password" | "choice" | "summary", label,
    //              description, placeholder, value, glyph,
    //              options: [{ value, label, description, glyph }],  // choice
    //              action: { text, value },  // summary: botão que escolhe `value`
    //              visibleWhen: { key, value } ou { key, values: [] } }],
    //   options: [{ text, value, role: "primary" | "normal" }],
    //   validate(value, values, done),   // só para a opção principal
    //   accept(value, values)
    // }
    function showForm(spec): void {
        root.prepare("input", spec.title || "Entrada", spec.message, spec.icon, spec.iconColor, spec.accept)
        root.validator = typeof spec.validate === "function" ? spec.validate : null
        const initialValues = ({})
        root.fields = (spec.fields || []).map((field, index) => {
            const key = String(field.key ?? field.id ?? `field${index + 1}`)
            const type = field.type ?? (field.password ? "password" : "text")
            const options = (field.options || []).map(option => ({
                value: String(option.value ?? ""),
                label: String(option.label ?? option.value ?? ""),
                description: String(option.description ?? ""),
                glyph: String(option.glyph ?? "")
            }))
            const value = String(field.value ?? (type === "choice" ? options[0]?.value ?? "" : ""))
            if (type !== "summary")
                initialValues[key] = value
            return {
                key,
                type,
                label: String(field.label ?? ""),
                description: String(field.description ?? ""),
                placeholder: String(field.placeholder ?? ""),
                password: type === "password",
                value,
                options,
                glyph: String(field.glyph ?? ""),
                action: field.action ? { text: String(field.action.text ?? ""),
                                         value: field.action.value ?? "" } : null,
                visibleWhen: field.visibleWhen ?? null
            }
        })
        root.values = initialValues
        root.options = root.normalizeOptions(spec.options, [
            { text: "Cancelar", value: "cancel", role: "normal" },
            { text: "Confirmar", value: "confirm", role: "primary" }
        ])
        root.beginOpen()
    }

    function fieldVisible(field): bool {
        const rule = field?.visibleWhen
        if (!rule)
            return true
        const current = root.values[rule.key]
        // A lista passa por uma propriedade var e pode chegar como lista do
        // Qt em vez de Array; Array.from cobre os dois casos.
        return rule.values !== undefined && rule.values !== null
            ? Array.from(rule.values).map(String).includes(current)
            : current === String(rule.value)
    }

    function setInputValue(key, value): void {
        const nextValues = Object.assign({}, root.values)
        nextValues[key] = value
        root.values = nextValues
    }

    function choose(option): void {
        if (!root.open || root.busy)
            return
        const inputValues = Object.assign({}, root.values)

        if (root.validator && option.role === "primary") {
            const serial = root.serial
            root.busy = true
            root.error = ""
            root.validator(option.value, inputValues, error => {
                if (serial !== root.serial || !root.open)
                    return
                root.busy = false
                if (error) {
                    root.error = String(error)
                    return
                }
                root.finishChoice(option, inputValues)
            })
            return
        }
        root.finishChoice(option, inputValues)
    }

    function finishChoice(option, inputValues): void {
        const callback = root.acceptCallback
        const serial = root.serial
        root.acceptCallback = null
        root.accepted(option.value, inputValues)
        callback?.(option.value, inputValues)
        // O callback pode ter aberto o próximo passo no lugar deste.
        if (serial === root.serial)
            root.open = false
    }

    function close(): void {
        root.acceptCallback = null
        root.validator = null
        root.busy = false
        root.serial++
        if (root.openPending) {
            root.openPending = false
            return
        }
        if (!root.open)
            return
        root.open = false
        root.rejected()
    }
}
