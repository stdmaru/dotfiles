-- Minimizar janelas.
--
-- O Hyprland não tem minimizar: a janela minimizada vai para uma área de
-- trabalho especial que nunca é exibida (special:minimized). Guardamos de
-- onde ela veio (área de trabalho e, se flutuava, posição e tamanho) para
-- devolvê-la exatamente ao mesmo lugar.
--
-- A lista fica em $XDG_STATE_HOME/hypr/minimized-windows.json, lida pelo
-- Quickshell para mostrar as minimizadas na doca de cada área de trabalho.
--
--   Minimize.minimize([address])  -- sem endereço: a janela em foco
--   Minimize.restore([address])   -- sem endereço: a última minimizada
--                                 -- (de preferência, da área ativa)
--   Minimize.toggle(address)

local M = {}

local HIDDEN = "special:minimized"

local state_dir = (os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")) .. "/hypr"
local state_path = state_dir .. "/minimized-windows.json"

-- Lista em ordem de minimização: { address, workspace, floating, x, y, w, h }.
M.windows = {}

local function index_of(address)
    for i, entry in ipairs(M.windows) do
        if entry.address == address then return i end
    end
    return nil
end

local function save_state()
    local items = {}
    for _, entry in ipairs(M.windows) do
        table.insert(items, string.format('{ "address": "%s", "workspace": %d }',
            entry.address, entry.workspace))
    end
    os.execute("mkdir -p '" .. state_dir .. "'")
    -- Escrito no lugar (sem renomear), para não quebrar a observação do
    -- arquivo pelo Quickshell.
    local f = io.open(state_path, "w")
    if not f then return end
    f:write('{ "windows": [' .. table.concat(items, ", ") .. '] }\n')
    f:close()
end

local function is_hidden(window)
    return window and window.workspace and window.workspace.name == HIDDEN
end

-- Recupera a lista após recarregar a configuração: vale só para janelas que
-- continuam escondidas.
local function load_state()
    M.windows = {}
    local f = io.open(state_path, "r")
    if not f then return end
    local content = f:read("*a") or ""
    f:close()
    for address, workspace in content:gmatch('"address"%s*:%s*"([^"]+)"%s*,%s*"workspace"%s*:%s*(%-?%d+)') do
        local window = hl.get_window("address:" .. address)
        if is_hidden(window) then
            table.insert(M.windows, { address = address, workspace = tonumber(workspace) })
        end
    end
    save_state()
end

local function forget(address)
    local i = index_of(address)
    if i then
        table.remove(M.windows, i)
        save_state()
    end
end

local function resolve(address)
    if address == nil or address == "" then
        return hl.get_active_window()
    end
    if not address:find("^0x") then address = "0x" .. address end
    return hl.get_window("address:" .. address)
end

function M.minimize(address)
    local window = resolve(address)
    if not window or is_hidden(window) or not window.workspace then return end
    local workspace = window.workspace.id
    if workspace == nil or workspace < 1 then return end -- áreas especiais ficam de fora

    local entry = { address = window.address, workspace = workspace, floating = window.floating }
    if window.floating and type(window.at) == "table" and type(window.size) == "table" then
        entry.x, entry.y = window.at.x, window.at.y
        entry.w, entry.h = window.size.x, window.size.y
    end

    forget(window.address)
    table.insert(M.windows, entry)
    hl.dispatch(hl.dsp.window.move({ workspace = HIDDEN, window = "address:" .. window.address, follow = false }))
    save_state()
end

function M.restore(address)
    local entry
    if address == nil or address == "" then
        -- A última minimizada da área ativa; se não houver, a última de todas.
        local active = hl.get_active_workspace()
        for i = #M.windows, 1, -1 do
            if active and M.windows[i].workspace == active.id then
                entry = M.windows[i]
                break
            end
        end
        entry = entry or M.windows[#M.windows]
    else
        if not address:find("^0x") then address = "0x" .. address end
        local i = index_of(address)
        entry = i and M.windows[i]
    end
    if not entry then return end

    local window = hl.get_window("address:" .. entry.address)
    -- Sai da lista antes de mover, para o evento de mudança de área não a
    -- tratar como uma janela escondida saindo por outro caminho.
    forget(entry.address)
    if not is_hidden(window) then return end

    local sel = "address:" .. entry.address
    hl.dispatch(hl.dsp.window.move({ workspace = entry.workspace, window = sel, follow = false }))
    if entry.floating and entry.w then
        hl.dispatch(hl.dsp.window.resize({ x = entry.w, y = entry.h, exact = true, window = sel }))
        hl.dispatch(hl.dsp.window.move({ x = entry.x, y = entry.y, exact = true, window = sel }))
    end
    -- Foca sem levar o cursor ao centro da janela: ele fica onde estava
    -- (na doca, por exemplo). Só durante este foco; depois volta o normal.
    local no_warps = hl.get_config("cursor.no_warps")
    hl.config({ cursor = { no_warps = true } })
    hl.dispatch(hl.dsp.focus({ window = sel }))
    hl.config({ cursor = { no_warps = no_warps == true } })
end

function M.toggle(address)
    local window = resolve(address)
    if not window then return end
    if is_hidden(window) then
        M.restore(window.address)
    else
        M.minimize(window.address)
    end
end

load_state()

-- Pedido de minimizar vindo de outro programa (protocolo de toplevels).
hl.on("window.minimize", function(window, minimized)
    if not window then return end
    if minimized == false then
        if is_hidden(window) then M.restore(window.address) end
    else
        M.minimize(window.address)
    end
end)

-- Janela escondida que sai de lá por outro caminho (movida à mão) ou some.
hl.on("window.move_to_workspace", function(window, workspace)
    if window and (not workspace or workspace.name ~= HIDDEN) then
        forget(window.address)
    end
end)

hl.on("window.destroy", function(window)
    if window then forget(window.address) end
end)

return M
