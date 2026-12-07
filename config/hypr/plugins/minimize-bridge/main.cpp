// minimize-bridge: entrega ao config Lua os pedidos de minimizar dos apps.
//
// O Hyprland ignora o pedido de minimizar dos apps (o botão desenhado pelo
// próprio app) sem avisar ninguém:
//
// - Wayland (xdg_toplevel.set_minimized): apps Electron/Chromium, como o
//   Discord, passam a se achar minimizados e param de desenhar; a janela
//   parece congelada.
// - XWayland (WM_CHANGE_STATE/_NET_WM_STATE, como o Steam): chega como um
//   pedido de estado da janela que o Hyprland descarta; o botão não faz nada.
//
// Este plugin intercepta os dois e os reemite como o evento
// "window.minimize", que config/hypr/minimize.lua trata movendo a janela para
// a área escondida. Ao ser restaurada e focada, o app volta ao normal.

#include <algorithm>
#include <any>
#include <functional>
#include <string>
#include <vector>

#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/protocols/types/SurfaceRole.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>

// O tratador do pedido e a lista de toplevels são privados: abertos só para
// estes dois cabeçalhos (as dependências já foram incluídas acima).
#define private public
#include <hyprland/protocols/xdg-shell.hpp>
#include <hyprland/src/protocols/XDGShell.hpp>
#undef private

static HANDLE PHANDLE = nullptr;

using FRequest = std::function<void(CXdgToplevel*)>;

// Toplevel xdg com os tratadores originais, devolvidos ao descarregar.
struct SHooked {
    WP<CXDGToplevelResource> toplevel;
    FRequest                 setMinimized;
};

static std::vector<SHooked>      g_hooked;

// Janelas XWayland: os pedidos vêm pelo sinal de estado do backend da janela.
struct SWatched {
    PHLWINDOWREF        window;
    CHyprSignalListener listener;
};

static std::vector<SWatched>     g_watched;
static CHyprSignalListener       g_openListener;
static CHyprSignalListener       g_openEarlyListener;

static void emitMinimize(PHLWINDOWREF ref, bool minimized) {
    g_pEventLoopManager->doLater([ref, minimized]() {
        if (const auto window = ref.lock())
            Event::bus()->m_events.window.minimize.emit(window, minimized);
    });
}

static void requestMinimize(WP<CXDGToplevelResource> weak) {
    // Fora do tratamento do pedido Wayland: o Lua move janelas e despacha.
    g_pEventLoopManager->doLater([weak]() {
        const auto toplevel = weak.lock();
        if (!toplevel)
            return;
        const auto window = toplevel->m_window.lock();
        if (!window)
            return;
        Event::bus()->m_events.window.minimize.emit(window, true);
    });
}

static void hookAll() {
    std::erase_if(g_hooked, [](const SHooked& h) { return h.toplevel.expired(); });

    for (const auto& toplevel : PROTO::xdgShell->m_toplevels) {
        if (!toplevel || !toplevel->m_resource)
            continue;
        const bool known = std::ranges::any_of(g_hooked, [&](const SHooked& h) { return h.toplevel.lock() == toplevel; });
        if (known)
            continue;

        WP<CXDGToplevelResource> weak     = toplevel;
        auto&                    requests = toplevel->m_resource->requests;
        g_hooked.push_back({weak, requests.setMinimized});

        toplevel->m_resource->setSetMinimized([weak, original = requests.setMinimized](CXdgToplevel* resource) {
            if (original)
                original(resource);
            requestMinimize(weak);
        });
    }
}

static void watchWindows() {
    std::erase_if(g_watched, [](const SWatched& w) { return w.window.expired(); });

    for (const auto& window : Desktop::windowState()->windows()) {
        if (!window || window->backend().type() != Desktop::View::eBackendType::WINDOW_BACKEND_X11)
            continue;
        const bool known = std::ranges::any_of(g_watched, [&](const SWatched& w) { return w.window.lock() == window; });
        if (known)
            continue;

        PHLWINDOWREF ref = window;
        g_watched.push_back({ref, window->backend().m_events.stateRequest.listen([ref](const Desktop::View::SBackendStateRequest& request) {
                                 if (request.minimized.has_value())
                                     emitMinimize(ref, *request.minimized);
                             })});
    }
}

static void hookEverything() {
    hookAll();
    watchWindows();
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    if (std::string{__hyprland_api_get_hash()} != std::string{__hyprland_api_get_client_hash()})
        throw std::runtime_error("[minimize-bridge] versão do Hyprland diferente da usada na compilação; recompile o plugin");

    g_openEarlyListener = Event::bus()->m_events.window.openEarly.listen([](PHLWINDOW) { hookEverything(); });
    g_openListener      = Event::bus()->m_events.window.open.listen([](PHLWINDOW) { hookEverything(); });
    hookEverything();

    return {"minimize-bridge", "Entrega os pedidos de minimizar dos apps ao config Lua", "dotfiles", "1.4"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_openListener.reset();
    g_openEarlyListener.reset();
    // Devolve os tratadores originais: os nossos vivem neste .so, que será
    // descarregado.
    for (const auto& h : g_hooked) {
        if (const auto toplevel = h.toplevel.lock(); toplevel && toplevel->m_resource)
        {
            toplevel->m_resource->requests.setMinimized = h.setMinimized;
        }
    }
    g_hooked.clear();
    g_watched.clear();
}
