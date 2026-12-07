-- Modo flutuante por área de trabalho.
--
-- Numa área de trabalho em modo flutuante, toda janela nova abre flutuando,
-- centralizada e num tamanho confortável, como num sistema de janelas
-- tradicional. Ligar o modo solta as janelas que já estão lá, em cascata;
-- desligar devolve ao lado a lado as que o modo soltou (as que já flutuavam
-- por conta própria, como diálogos, ficam como estão).
--
-- As áreas em modo flutuante ficam salvas em
-- $XDG_STATE_HOME/hypr/floating-workspaces.json, que o Quickshell lê para
-- mostrar o indicador na barra. O modo é controlado por:
--
--   FloatingMode.toggle([id])   -- id omitido: a área de trabalho ativa
--   FloatingMode.set(id, bool)
--
-- (pelo atalho, ou de fora com `hyprctl eval 'FloatingMode.toggle()'`).

local M = {}

-- Marca das janelas que o modo soltou, para saber quais devolver ao desligar.
local TAG = "floatmode"
-- Tamanho das janelas soltas, em fração da área útil do monitor.
local WIDTH_RATIO = 0.6
local HEIGHT_RATIO = 0.66
-- Deslocamento de cada janela da cascata.
local CASCADE_STEP = 32
local CASCADE_MAX = 6

local state_dir = (os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")) .. "/hypr"
local state_path = state_dir .. "/floating-workspaces.json"

-- [id] = true para cada área de trabalho em modo flutuante.
M.workspaces = {}

local function load_state()
    M.workspaces = {}
    local f = io.open(state_path, "r")
    if not f then return end
    local content = f:read("*a") or ""
    f:close()
    local list = content:match('"workspaces"%s*:%s*%[([^%]]*)%]') or ""
    for id in list:gmatch("%-?%d+") do
        M.workspaces[tonumber(id)] = true
    end
end

local function save_state()
    local ids = {}
    for id in pairs(M.workspaces) do
        table.insert(ids, id)
    end
    table.sort(ids)
    os.execute("mkdir -p '" .. state_dir .. "'")
    -- Escrito no lugar (sem renomear), para não quebrar a observação do
    -- arquivo pelo Quickshell; o conteúdo é uma linha só.
    local f = io.open(state_path, "w")
    if not f then return end
    f:write('{ "workspaces": [' .. table.concat(ids, ", ") .. '] }\n')
    f:close()
end

local function selector(window)
    return "address:" .. window.address
end

local function has_tag(window)
    local tags = window.tags
    if type(tags) == "table" then
        for _, tag in ipairs(tags) do
            if tag == TAG then return true end
        end
        return false
    end
    return type(tags) == "string" and tags:find(TAG, 1, true) ~= nil
end

local function workspace_id(workspace)
    if workspace == nil then
        local active = hl.get_active_workspace()
        return active and active.id or nil
    end
    if type(workspace) == "number" then return workspace end
    if type(workspace) == "string" then return tonumber(workspace) end
    return workspace.id
end

-- Área útil do monitor (sem barra e moldura), em coordenadas globais.
local function usable_area(monitor)
    local reserved = monitor.reserved or {}
    local left = reserved.left or 0
    local top = reserved.top or 0
    local right = reserved.right or 0
    local bottom = reserved.bottom or 0
    return monitor.x + left, monitor.y + top,
        monitor.width - left - right, monitor.height - top - bottom
end

local function floating_count(id)
    local count = 0
    for _, window in ipairs(hl.get_workspace_windows(tostring(id))) do
        if window.floating and window.mapped then count = count + 1 end
    end
    return count
end

-- Solta uma janela lado a lado: flutuando, no tamanho padrão, centralizada
-- (deslocada `slot` passos da cascata).
local function float_window(window, slot)
    if window.floating or not window.mapped or (window.fullscreen or 0) > 0 then
        return
    end
    local monitor = window.monitor or hl.get_active_monitor()
    if not monitor then return end

    local sel = selector(window)
    hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
    hl.dispatch(hl.dsp.window.tag({ tag = "+" .. TAG, window = sel }))

    local ax, ay, aw, ah = usable_area(monitor)
    local width = math.floor(aw * WIDTH_RATIO)
    local height = math.floor(ah * HEIGHT_RATIO)
    local offset = (slot % CASCADE_MAX) * CASCADE_STEP
    -- A cascata parte um pouco acima e à esquerda do centro.
    local shift = math.floor((math.min(slot, CASCADE_MAX - 1)) * CASCADE_STEP / 2)
    local x = math.floor(ax + (aw - width) / 2) + offset - shift
    local y = math.floor(ay + (ah - height) / 2) + offset - shift

    hl.dispatch(hl.dsp.window.resize({ x = width, y = height, exact = true, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = x, y = y, exact = true, window = sel }))
end

-- Devolve ao lado a lado uma janela que o modo soltou.
local function tile_window(window)
    if not has_tag(window) then return end
    local sel = selector(window)
    hl.dispatch(hl.dsp.window.tag({ tag = "-" .. TAG, window = sel }))
    if window.floating then
        hl.dispatch(hl.dsp.window.float({ action = "disable", window = sel }))
    end
end

function M.is_floating(workspace)
    local id = workspace_id(workspace)
    return id ~= nil and M.workspaces[id] == true
end

function M.set(workspace, enabled)
    local id = workspace_id(workspace)
    if id == nil or id < 1 then return end -- áreas especiais ficam de fora

    if enabled then
        M.workspaces[id] = true
        local slot = floating_count(id)
        for _, window in ipairs(hl.get_workspace_windows(tostring(id))) do
            if not window.floating and window.mapped then
                float_window(window, slot)
                slot = slot + 1
            end
        end
    else
        M.workspaces[id] = nil
        for _, window in ipairs(hl.get_workspace_windows(tostring(id))) do
            tile_window(window)
        end
    end
    save_state()
end

function M.toggle(workspace)
    M.set(workspace, not M.is_floating(workspace))
end

load_state()

-- Janela nova numa área em modo flutuante: já abre solta.
hl.on("window.open", function(window)
    if window and window.workspace and M.is_floating(window.workspace) then
        float_window(window, floating_count(window.workspace.id))
    end
end)

-- Janela levada para outra área: solta ao entrar numa flutuante, volta ao
-- lado a lado ao ir para uma comum (se tiver sido solta pelo modo).
hl.on("window.move_to_workspace", function(window, workspace)
    -- Áreas especiais (como a das minimizadas) não mexem no estado da janela:
    -- ela volta de lá do jeito que foi.
    if not window or (workspace_id(workspace) or 0) < 1 then return end
    if M.is_floating(workspace) then
        float_window(window, floating_count(workspace_id(workspace)))
    else
        tile_window(window)
    end
end)

return M
