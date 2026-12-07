.pragma library

// Calculadora do lançador: avalia expressões sem usar eval.
//
// Aceita + - * / ^ (e × ÷ ·), parênteses, porcentagem (50% = 0,5; 200*10% = 20),
// multiplicação implícita (2pi, 3(4+1)), vírgula ou ponto como separador
// decimal, as constantes pi e e, e as funções abaixo (com ou sem parênteses
// em volta de um número: sqrt 16).

const FUNCTIONS = {
    sqrt: Math.sqrt, raiz: Math.sqrt, cbrt: Math.cbrt,
    abs: Math.abs, round: Math.round, floor: Math.floor, ceil: Math.ceil,
    ln: Math.log, log: Math.log10, log2: Math.log2, exp: Math.exp,
    // Trigonométricas em graus, como numa calculadora comum.
    sin: x => Math.sin(x * Math.PI / 180), sen: x => Math.sin(x * Math.PI / 180),
    cos: x => Math.cos(x * Math.PI / 180),
    tan: x => Math.tan(x * Math.PI / 180), tg: x => Math.tan(x * Math.PI / 180),
    asin: x => Math.asin(x) * 180 / Math.PI, acos: x => Math.acos(x) * 180 / Math.PI,
    atan: x => Math.atan(x) * 180 / Math.PI
}

const CONSTANTS = { pi: Math.PI, "π": Math.PI, e: Math.E }

function tokenize(text) {
    const tokens = []
    let i = 0
    while (i < text.length) {
        const c = text[i]
        if (/\s/.test(c)) { i++; continue }
        if (/[0-9.,]/.test(c)) {
            let j = i
            while (j < text.length && /[0-9.,]/.test(text[j])) j++
            const raw = text.slice(i, j).replace(",", ".")
            // Um só separador decimal por número.
            if (!/^(\d+\.?\d*|\.\d+)$/.test(raw)) return null
            tokens.push({ type: "num", value: parseFloat(raw) })
            i = j
            continue
        }
        if (/[a-zπ]/i.test(c)) {
            let j = i
            while (j < text.length && /[a-zπ0-9]/i.test(text[j])) j++
            tokens.push({ type: "id", value: text.slice(i, j).toLowerCase() })
            i = j
            continue
        }
        const op = { "×": "*", "·": "*", "÷": "/", "−": "-" }[c] ?? c
        if (!"+-*/^%()".includes(op)) return null
        tokens.push({ type: "op", value: op })
        i++
    }
    return tokens
}

// Gramática (de menor para maior precedência):
//   expr    = term (("+" | "-") term)*
//   term    = unary (("*" | "/") unary | unary-implícito)*
//   unary   = ("-" | "+") unary | power
//   power   = postfix ("^" unary)?
//   postfix = primary "%"*
//   primary = número | constante | função primary | "(" expr ")"
function parse(tokens) {
    let pos = 0
    const peek = () => tokens[pos]
    const isOp = value => peek()?.type === "op" && peek().value === value

    function expr() {
        let value = term()
        while (isOp("+") || isOp("-")) {
            const op = tokens[pos++].value
            const rhs = term()
            value = op === "+" ? value + rhs : value - rhs
        }
        return value
    }

    function startsPrimary(token) {
        return token && (token.type === "num" || token.type === "id"
            || (token.type === "op" && token.value === "("))
    }

    function term() {
        let value = unary()
        for (;;) {
            if (isOp("*") || isOp("/")) {
                const op = tokens[pos++].value
                const rhs = unary()
                value = op === "*" ? value * rhs : value / rhs
            } else if (startsPrimary(peek())) {
                value *= power()
            } else {
                return value
            }
        }
    }

    function unary() {
        if (isOp("-")) { pos++; return -unary() }
        if (isOp("+")) { pos++; return unary() }
        return power()
    }

    function power() {
        const base = postfix()
        if (isOp("^")) { pos++; return Math.pow(base, unary()) }
        return base
    }

    function postfix() {
        let value = primary()
        while (isOp("%")) { pos++; value /= 100 }
        return value
    }

    function primary() {
        const token = tokens[pos++]
        if (!token) throw new Error("fim inesperado")
        if (token.type === "num") return token.value
        if (token.type === "id") {
            if (token.value in CONSTANTS) return CONSTANTS[token.value]
            const fn = FUNCTIONS[token.value]
            if (!fn) throw new Error("nome desconhecido")
            return fn(postfix())
        }
        if (token.value === "(") {
            const value = expr()
            // Parêntese final pode faltar: "2*(3+4" ainda dá resultado.
            if (isOp(")")) pos++
            else if (pos < tokens.length) throw new Error("parêntese")
            return value
        }
        throw new Error("símbolo inesperado")
    }

    const value = expr()
    if (pos !== tokens.length) throw new Error("sobrou texto")
    return value
}

// Número em pt-BR, com até 10 algarismos significativos.
function format(value) {
    if (Object.is(value, -0)) value = 0
    const rounded = Number(value.toPrecision(10))
    if (Math.abs(rounded) >= 1e15 || (rounded !== 0 && Math.abs(rounded) < 1e-9))
        return rounded.toExponential(6).replace(/\.?0+e/, "e").replace(".", ",")
    const [int, frac] = String(Math.abs(rounded)).split(".")
    const grouped = int.replace(/\B(?=(\d{3})+(?!\d))/g, ".")
    return (rounded < 0 ? "-" : "") + grouped + (frac ? "," + frac : "")
}

// Resultado da consulta como conta, ou null se ela não parece uma conta.
// Sem o prefixo "=", só vira conta o texto com algum número e algum operador
// ou função: assim, pesquisar "e" ou "2048" continua procurando apps.
// { expression, value, text (formatado), copy (sem separador de milhar) }
function evaluate(query) {
    let text = (query ?? "").trim()
    const forced = text.startsWith("=")
    if (forced) text = text.slice(1).trim()
    if (!text) return null
    if (!forced && !(/\d/.test(text) && /[-+*/^%×÷·−(]|[a-zπ]/i.test(text)))
        return null

    const tokens = tokenize(text)
    if (!tokens || tokens.length === 0) return null
    // Sem "=", um número negativo sozinho ("-5") não é conta.
    if (!forced && tokens.length === 2 && tokens[0].value === "-" && tokens[1].type === "num")
        return null

    let value
    try {
        value = parse(tokens)
    } catch (error) {
        return null
    }
    if (typeof value !== "number" || !isFinite(value)) return null

    const formatted = format(value)
    return {
        expression: text,
        value,
        text: formatted,
        copy: formatted.replace(/\./g, "")
    }
}
