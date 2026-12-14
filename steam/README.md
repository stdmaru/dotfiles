# Steam no gamescope (modo SteamOS) — o que sabemos

Notas para as próximas sessões. Máquina: RTX 3060, driver NVIDIA 620.85
(`nvidia_drm modeset=1 fbdev=1`), Arch, Hyprland, gamescope 3.17.1.
Monitores: DP-1 e DP-2 (1080p 144 Hz), TV Hisense 55" em HDMI-A-1 (4K 60 Hz,
VRR 48–60).

## Como a Steam é aberta

O lançador é `~/steamos/steam.sh` (fica **fora** deste repositório):

```
steam.sh        # monitor DP-2, 1080p 144 Hz
steam.sh TV     # TV, 3840x2160 60 Hz
```

Ele roda em dois modos, escolhidos sozinhos:

| modo | quando | detalhes |
|---|---|---|
| aninhado | dentro do Hyprland (`HYPRLAND_INSTANCE_SIGNATURE`) | janela do gamescope em tela cheia no monitor; `steam_gamescope_start/stop` do `hyprland.lua` (via `hyprctl eval`) ligam a TV e prendem a janela nela |
| DRM | numa TTY, sem compositor | gamescope direto na tela; saída copiada para `~/.cache/steam-gamescope-drm.log` |

Nos dois modos usa o gamescope com os nossos patches (`gamescope-patches/`,
abaixo), se estiver instalado; senão, o do sistema.

Pontos importantes do `steam.sh`:

- `--xwayland-count 2` + `STEAM_MULTIPLE_XWAYLANDS=1`: Steam na Xwayland `:1`, jogos
  na `:2` (o desktop do Hyprland é a `:0`). Com uma só, abrir o menu da Steam
  tira o foco do jogo em tela cheia exclusiva e ele se minimiza/congela.
- `--mangoapp` + `STEAM_USE_MANGOAPP` etc.: overlay de desempenho da Steam.
  `DISABLE_MANGOHUD=1` evita overlay duplicado em jogos com `MANGOHUD=1`.
- `-steamdeck -steamos3 -gamepadui`: interface do SteamOS.
- Steam via SLSsteam (`~/.local/share/SLSsteam/path/steam`).
- `LD_PRELOAD` com o `steam-tfp-shim` (bloco gerado por `tfp-shim/install.sh`).
- Backups: `steam.sh.bak-tfp-shim`, `steam.sh.bak-xwaylands`, `steam.sh.bak-gbm`,
  `steam.sh.bak-patches`.

## Quando o gamescope atualizar

Duas peças são compiladas por nós e precisam acompanhar a versão do gamescope
do Arch: o gamescope com os nossos patches e a camada WSI de 32 bits. Depois do
`pacman -Syu`:

```
~/dotfiles/steam/atualizar-gamescope.sh        # recompila o que estiver atrasado
~/dotfiles/steam/atualizar-gamescope.sh --forcar
```

Pede a senha do sudo para instalar a camada de 32 bits. Se o patch GBM não
aplicar na versão nova, o script avisa e mantém a versão anterior instalada.
O hook `pacman/gamescope-lembrete.hook` mostra um aviso no pacman quando o
gamescope é atualizado (instalação no próprio arquivo).

## Pastas

### `tfp-shim/` — menus da Steam transparentes na NVIDIA

O driver NVIDIA não oferece `GLX_EXT_texture_from_pixmap` no Xwayland; sem ela o
steamwebhelper cai no "system composer" e menus, notificações e o Quick Access
ficam com fundo preto. O shim (LD_PRELOAD, só no processo principal do
steamwebhelper) implementa a extensão.

- **Cópia pela GPU** (padrão): DMA-BUF do pixmap via DRI3 → importado no Vulkan
  (`VK_EXT_image_drm_format_modifier`) → `vkCmdBlitImage` para uma imagem
  exportada (OPAQUE_FD) → GL importa (`GL_EXT_memory_object_fd`) →
  `glCopyImageSubData` para a textura da Steam. Sincronia com semáforos
  Vulkan↔GL e sync_file do dma-buf. ~0,1 ms por cópia em 4K, bit a bit igual.
- **Cópia pela CPU** (fallback em qualquer falha): MIT-SHM, ~11 ms em 4K. Era
  isso que deixava o overlay a ~30 fps na TV.
- XDamage: só copia janelas que mudaram.
- O Xwayland cria buffer novo a cada map: a primeira cópia de cada janela
  reimporta (0,5–2 ms).
- `$PLATFORM` no LD_PRELOAD (o ld.so expande para `x86_64`/`i686`) + biblioteca
  vazia de 32 bits (`stub32.c`): acaba com o aviso "wrong ELF class" dos
  processos 32 bits da Steam.
- Variáveis: `STEAM_TFP_SHIM_DEBUG=1` (log no stderr/logs do webhelper),
  `STEAM_TFP_SHIM_FORCE=1` (qualquer processo, para testes),
  `STEAM_TFP_SHIM_NOGPU=1` (força CPU).
- Instalar: `./install.sh [--debug]` (compila, instala em
  `~/.local/lib/steam-tfp-shim/{x86_64,i686}/` e regenera o bloco do steam.sh).
  Desfazer: `./uninstall.sh`. **Hoje está com `--debug` ligado.**
- Já causou crash dos auxiliares da Steam (steamsysinfo, gldriverquery,
  vulkandriverquery) e o modo seguro do SLSsteam; corrigido. Para testar
  mudanças: rodar esses auxiliares num `gamescope --backend headless` com o
  shim no LD_PRELOAD (esperado: exit 0).
- Teste isolado usado no desenvolvimento: janela ARGB 3840x2160 com conteúdo
  aleatório num `gamescope --backend headless`, comparando a textura com
  `XGetImage`. Cuidado: `timeout` antes do `env LD_PRELOAD=...` perde o
  preload (o shim limpa o LD_PRELOAD em quem não é alvo).

### `gamescope-patches/` — gamescope com correções nossas

`patches/*.patch` (subpastas incluídas), aplicados em ordem pelo nome sobre a
versão do gamescope instalada. O topo de cada patch diz o que corrige e onde
está a correção upstream: quando ela entrar numa versão oficial, **apague o
arquivo** e rode `atualizar-gamescope.sh`. Sem nenhum patch, o build remove a
cópia e o `steam.sh` volta ao gamescope do sistema.

- `./build.sh [versão]` clona a versão, aplica os patches e instala em
  `~/.local/opt/gamescope-patched/` (grava `VERSION` e `PATCHES`, a lista com
  sha256 de `patches-id.sh`). Se falhar, a instalação anterior fica.
- `atualizar-gamescope.sh` recompila quando a versão do gamescope **ou** os
  patches mudam.
- O `steam.sh` usa esse binário nos dois modos (aninhado e DRM).

#### `0001-nvidia-gbm-scanout.patch` — TV em 4K no modo DRM (NVIDIA)

**Problema:** no modo DRM (TTY), em 4K a TV mostrava lixo, piscava e às vezes
pedaços do desktop do Hyprland; em 1080p, normal. Aninhado no Hyprland, normal.

**Causa:** o hardware da NVIDIA não exibe buffers que não sejam fisicamente
contíguos, e o gamescope aloca pelo Vulkan (que não tem como pedir "memória de
tela") os buffers que vão para a tela; o driver aceita mesmo assim e mostra
lixo. Buffers de 1080p cabem num pedaço só. Fórum:
https://forums.developer.nvidia.com/t/295314. Issue: ValveSoftware/gamescope#2309.

**Situação upstream (2026-12):** os PRs com GBM (#2348, #2429) foram fechados;
o mantenedor do gamescope quer que a NVIDIA corrija. A NVIDIA (comentário em
#1593, 2026-08) prometeu um contorno no driver específico para o gamescope.
**A cada driver novo**, testar o gamescope do sistema na TTY em 4K: se vier
limpo, este patch pode sair.

**Correção:** patch do antheas
(https://github.com/antheas/gamescope/commit/fa6f7f2503c2e773acf818ad688ddd1db73df3a0),
adaptado à 3.17.1: na NVIDIA o gamescope aloca esses buffers por GBM (como
Hyprland/KWin) e sempre compõe (sem mandar buffers de clientes direto para a
tela). Só age no backend DRM.

O que **não** resolveu (não repetir): esconder formatos 10 bits ou
modificadores específicos, forçar o sinal HDMI em 8 bits/RGB/YCbCr422,
`composite_force`, desligar otimizações de plano/cursor/sync explícito/pipeline
de cor, desligar os outros monitores. Também não era HDR, VRR nem banda HDMI
(4K30 também falhava).

#### `0002-xwayland-relative-motion.patch` — scroll perdido na Steam aninhada

**Problema:** aninhado no Hyprland, o scroll da Steam (loja, biblioteca, Big
Picture) "funcionava quando queria", pior com animações de hover. Medido:
273 passos de scroll chegaram ao Xwayland, 173 à página.

**Causa:** aninhado, o gamescope repassa o mouse por `wlserver_mousewarp()`,
que manda só a posição, sem `relative_motion`. Aí o Xwayland manda movimento
pelo `xwayland-pointer` e scroll pelo `xwayland-relative-pointer`; cada troca
é um `SlaveSwitch` do XI2, e o Chromium/CEF descarta o primeiro passo de
scroll depois dela. Wine/SDL leem o scroll como botões 4/5 e não perdem, mas
o mesmo bug faz jogos que leem raw motion darem um tranco na câmera ao entrar
em mouselook. Na TTY não acontece.

**Upstream:** PRs #2134 e #2567 (abertos, mesma mudança). Quando um entrar,
apagar o patch.

**Diagnóstico** (se voltar): `DISPLAY=:1 stdbuf -oL xinput test-xi2 --root`
mostra `DeviceChanged … SlaveSwitch` antes de cada passo de scroll quando o
bug está presente.

### `gamescope-drm-filter/` — ferramenta de diagnóstico

LD_PRELOAD para o gamescope que filtra formatos/modificadores de scanout
(`GAMESCOPE_DRM_FORMATS`, `GAMESCOPE_DRM_MODIFIERS`), força propriedades do
conector (`GAMESCOPE_DRM_CONNECTOR` + `GAMESCOPE_DRM_CONNECTOR_PROPS`, ex.
`NV_CONNECTOR_OUTPUT_BPC=2`) e desliga os outros monitores
(`GAMESCOPE_DRM_DISABLE_OTHERS=1`). `teste-4k.sh` roda variantes em sequência
com bipes. Não corrigiu nada; fica para diagnósticos futuros. Compilar:
`cc -O2 -fPIC -shared $(pkg-config --cflags libdrm) -o gamescope-drm-filter.so gamescope-drm-filter.c -ldl -ldrm`.

Atenção: propriedades do conector ficam gravadas depois que o gamescope fecha.
Um teste com `NV_CONNECTOR_OUTPUT_BPC=3` (10 bits) deixou a TV sem sinal até
voltar a `0` (auto).

### `lib32-gamescope-wsi/` — camada WSI de 32 bits

O pacote do Arch só traz a camada Vulkan do gamescope de 64 bits; sem a de 32,
o limite de FPS e outros controles não chegam em jogos 32 bits. O `pkgver`
segue a versão do gamescope (o `atualizar-gamescope.sh` troca e recompila). A
dependência não fixa a versão: com `gamescope=<versão>` o `pacman -Syu`
recusava atualizar o gamescope.

### `discord-presence/` — Rich Presence de jogos no gamescope

O Discord só reconhece jogo com janela no X `:0`. O script acha o jogo aberto
pela Steam (processo `reaper SteamLaunch AppId=N` abaixo do steam.sh), mapeia
o AppID para o app do Discord (lista "detectable", cache de 7 dias em
`~/.cache/steam-discord-presence`) e publica pelo `discord-ipc-N`. Sai do
caminho se o jogo tem Rich Presence próprio. O steam.sh inicia com
`--parent $$`.

### `steam-limpeza.py`

Lista (e, se pedido, apaga) caches de shader e prefixos do Proton de jogos que
não estão mais instalados. Protege jogos de bibliotecas desmontadas e atalhos
não-Steam; antes de apagar um prefixo, guarda os possíveis saves em
`~/steam-saves-backup/`.

### `udev/90-powercap-games.rules`

Libera a leitura do consumo da CPU (RAPL) para o grupo `games`, para o
mangoapp mostrar os watts. Instruções no próprio arquivo.

## Outras coisas aprendidas

- **Interface da Steam em 1080p na TV 4K:** é a própria Steam
  (Configurações → Exibição → "Definir resolução auto."). Desmarcar e escolher
  3840x2160. O gamescope não tem culpa: ele anuncia 4K e a Steam pede 1080p
  pelo atom `GAMESCOPE_XWAYLAND_MODE_CONTROL`.
- **Uso de GPU com o overlay aberto:** é o desfoque do gamescope
  (`GAMESCOPE_BLUR_MODE=1`, raio 32), só enquanto o menu está aberto. Medido na
  TV 4K: jogo sozinho ~45%, overlay sem desfoque ~55%, raio 32 ~89%. Com o
  overlay fechado o gamescope não acrescenta quase nada. Decidido manter o
  desfoque padrão.
- **No DP-2 em modo DRM** o menu aparece só escurecido, sem desfoque (não
  investigado).
- **Erros normais no log:** `SyncobjFdToHandle failed` /
  `vkImportSemaphoreFdKHR failed` ao criar o swapchain dos jogos (gamescope +
  WSI do jogo, não o shim); `zero modifiers for AB48/XB48`; `Immediate flips
  disabled from environment`; `drmModeAtomicCommit: Permission denied` ao
  trocar de TTY; "Flip event timeout" + WARNING do nvidia-drm no kernel ao
  iniciar/trocar de TTY.
- **Convars em tempo real:** `gamescopectl <convar> <valor>` (ex.:
  `composite_force`, `log_drm`, `backend_info`). Valem só até o gamescope
  fechar. `gamescopectl screenshot` precisa da sessão visível.
- **Sem sudo** nesta máquina para as sessões do Claude: não dá para ler
  `/sys/kernel/debug/dri`. `modetest -M nvidia-drm -p/-c` funciona como
  usuário para ver planos, formatos e propriedades dos conectores.
