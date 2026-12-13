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
| DRM | numa TTY, sem compositor | gamescope direto na tela; usa o gamescope com patch GBM (abaixo); saída copiada para `~/.cache/steam-gamescope-drm.log` |

Pontos importantes do `steam.sh`:

- `--xwayland-count 2` + `STEAM_MULTIPLE_XWAYLANDS=1`: Steam na Xwayland `:1`, jogos
  na `:2` (o desktop do Hyprland é a `:0`). Com uma só, abrir o menu da Steam
  tira o foco do jogo em tela cheia exclusiva e ele se minimiza/congela.
- `--mangoapp` + `STEAM_USE_MANGOAPP` etc.: overlay de desempenho da Steam.
  `DISABLE_MANGOHUD=1` evita overlay duplicado em jogos com `MANGOHUD=1`.
- `-steamdeck -steamos3 -gamepadui`: interface do SteamOS.
- Steam via SLSsteam (`~/.local/share/SLSsteam/path/steam`).
- `LD_PRELOAD` com o `steam-tfp-shim` (bloco gerado por `tfp-shim/install.sh`).
- Backups: `steam.sh.bak-tfp-shim`, `steam.sh.bak-xwaylands`, `steam.sh.bak-gbm`.

## Quando o gamescope atualizar

Duas peças são compiladas por nós e precisam acompanhar a versão do gamescope
do Arch: o gamescope com patch GBM e a camada WSI de 32 bits. Depois do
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

### `gamescope-gbm/` — TV em 4K no modo DRM (NVIDIA)

**Problema:** no modo DRM (TTY), em 4K a TV mostrava lixo, piscava e às vezes
pedaços do desktop do Hyprland; em 1080p, normal. Aninhado no Hyprland, normal.

**Causa:** bug da NVIDIA. O gamescope aloca pelo Vulkan os buffers que vão para
a tela, e o driver não os deixa fisicamente contíguos; o motor de vídeo lê além
do primeiro pedaço contíguo. Buffers de 1080p cabem num pedaço só.
Fórum: https://forums.developer.nvidia.com/t/295314 (aberto desde 2024, sem
correção no driver).

**Correção:** patch do antheas
(https://github.com/antheas/gamescope/commit/fa6f7f2503c2e773acf818ad688ddd1db73df3a0),
adaptado à 3.17.1 em `nvidia-gbm-scanout.patch`: na NVIDIA o gamescope aloca
esses buffers por GBM (como Hyprland/KWin) e sempre compõe (sem mandar buffers
de clientes direto para a tela).

- `./build.sh [versão]` clona a versão do gamescope instalado, aplica o patch e
  instala em `~/.local/opt/gamescope-gbm/` (grava a versão em `VERSION`). Quem
  chama é o `atualizar-gamescope.sh`. Se falhar, a instalação anterior fica.
- O `steam.sh` usa esse binário só no modo DRM, se existir.

O que **não** resolveu (não repetir): esconder formatos 10 bits ou
modificadores específicos, forçar o sinal HDMI em 8 bits/RGB/YCbCr422,
`composite_force`, desligar otimizações de plano/cursor/sync explícito/pipeline
de cor, desligar os outros monitores. Também não era HDR, VRR nem banda HDMI
(4K30 também falhava).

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
