# Quickshell

Shell do desktop (Hyprland + Quickshell).

## Estrutura

| Caminho | Conteúdo |
| --- | --- |
| `shell.qml` | Ponto de entrada: só compõe os módulos e expõe o IPC. |
| `config/Preferences.qml` | Preferências do usuário, por categoria, salvas em `userdata/preferences.json`; também descreve o que a janela de configurações mostra. |
| `config/Config.qml` | Opções fixas (workspaces de bloqueio, tempos de animação…) e atalhos para as preferências. |
| `config/Theme.qml` | Cores do tema ativo (com a transição animada) e fontes. |
| `config/Themes.qml` | Temas de cores disponíveis. |
| `shaders/` | Shaders (fonte `.frag` e compilado `.qsb`). |
| `scripts/` | Scripts de shell chamados pelo shell (`system-theme.sh`). |
| `controllers/` | Singletons com estado e serviços (sem interface): `Session` (bloqueio), `Notifications`, `Network`, `Audio`, `Weather`, `System`, `Hypr`, `Screens`, `Launcher`, `Dialogs`, `Settings`, `Steam` (jogos, downloads e conquistas da Steam), `WeatherSetup` (assistente do clima; os serviços ficam em `controllers/weather/`). |
| `components/common/` | Widgets reutilizáveis. |
| `modules/screen/` | Camada por monitor: moldura e, no principal, a barra e o que sai dela. |
| `modules/bar/` | Barra, workspaces, bandeja e recursos do sistema. |
| `modules/notifications/` | Popups, painel e seus cartões (calendário, clima, mídia). |
| `modules/systemmenu/` | Menu de rede, som e energia. |
| `modules/systempanel/` | Painel do sistema (botão de CPU/RAM/GPU): uso com histórico, processos e discos. |
| `modules/lock/`, `modules/launcher/`, `modules/dialogs/` | Tela de bloqueio, lançador e diálogos. |
| `modules/settings/` | Janela de configurações (engrenagem no menu do sistema). |

## Preferências

A janela de configurações (engrenagem no canto do menu de rede/som/energia)
edita `userdata/preferences.json`. O arquivo também pode ser editado à mão: o
shell recarrega sozinho. Para expor uma nova opção, declare a propriedade no
objeto da categoria em `Preferences.qml` e uma entrada em `categories`.

## Temas

Escolhidos em Configurações → Aparência (ou `quickshell ipc call theme set
light`). A troca é uma transição de cores de todo o shell. Para criar um tema,
acrescente um objeto em `config/Themes.qml` com `id`, `name`, `dark` e as cores;
as que faltarem vêm do primeiro tema. Cores fora de `Theme` não acompanham a
troca, então use sempre `Theme.<cor>` (ou `Theme.alpha(Theme.<cor>, a)`).

O modo claro/escuro do tema vale também para os aplicativos (Aparência →
Aplicativos): `scripts/system-theme.sh` ajusta o `color-scheme` do GNOME (que o
portal repassa ao Firefox, Chromium/Electron e GTK4), o tema GTK e o esquema de
cores e ícones do KDE (Dolphin e demais apps Qt) e as cores do Alacritty
(`config/alacritty/themes/`). Sem esquema escolhido, volta ao
último usado em cada modo. Com o sistema claro, o kded reescreve
`config/gtk-3.0/colors.css` e `settings.ini`, que aparecem como modificados no git.

Os ícones da bandeja vêm dos aplicativos. Em tema claro, o shader
`shaders/trayicon-adaptive.frag` troca o branco/cinza dos ícones feitos para
painel escuro pela cor de texto do tema, sem mexer nos coloridos nem nos que o
aplicativo já mandou escuros (ele mede a luminância média do ícone). Depois de
editar o `.frag`, recompile o `.qsb` (o Quickshell guarda o shader em cache pelo
caminho; renomeie o arquivo para testar sem reiniciar):
`/usr/lib/qt6/bin/qsb --qt6 -o shaders/trayicon-adaptive.frag.qsb shaders/trayicon-adaptive.frag`.

A sombra das bordas (Aparência → Sombra) vem de `components/common/ShadowLayer.qml`:
os fundos da moldura, da barra e dos painéis ficam dentro dele e projetam
uma sombra só, a partir da união das formas. Janelas à parte (lançador, menu
do sistema) usam `clipToWorkArea` para a sombra não cair sobre a barra.

Os temas "Papel de parede (escuro/claro)" saem de `scripts/wallpaper-theme.py`:
ele pega um quadro do papel de parede atual do waywallen (imagem, gif ou
vídeo, via ffmpeg), acha os matizes dominantes em OKLCH e grava as duas
paletas em `~/.local/state/quickshell/wallpaper-theme.json`. `Themes.qml`
refaz as paletas quando o waywallen troca de papel de parede (observa o
`config.toml` dele) e anima a troca como uma troca de tema.

## Monitores

A barra completa fica em `Config.primary_screen` (se ele não estiver conectado,
o primeiro monitor assume). Com "Mostrar em todos os monitores" ativo
(`Preferences.bar.showOnAllScreens`, padrão desativado), os demais monitores
exibem uma barra reduzida com lançador, workspaces dedicadas (`1..N` no
principal, `N+1..2N` no segundo, …) e relógio. As workspaces vazias usadas no
bloqueio (`Config.lock_workspaces`) precisam existir como regras persistentes
no `hyprland.lua`.

## Tela de bloqueio

Em repouso mostra só relógio, data e clima; ao digitar ou mexer o mouse,
surgem o campo de senha, as notificações, a mídia e os botões de energia
(reiniciar e desligar pedem um segundo clique). Avisa quando o Caps Lock está
ativo. Para ver sem bloquear a sessão:
`quickshell -p ~/.config/quickshell/lock-preview.qml`.

## IPC

```sh
quickshell ipc call launcher toggle
quickshell ipc call notifications toggle      # também: toggleWeather, clear, toggleDnd
quickshell ipc call weather setup             # assistente do clima; também: refresh
quickshell ipc call systemmenu toggle sound   # network | sound | power
quickshell ipc call system toggle             # painel do sistema (CPU/RAM/GPU)
quickshell ipc call workspace toggleFloating  # modo flutuante da área de trabalho em foco
quickshell ipc call system sort mem           # ordem dos processos: cpu | mem
quickshell ipc call session lock              # também: suspend
quickshell ipc call settings open bar         # user | appearance | bar | behavior | lock | notifications
quickshell ipc call theme set petal           # também: cycle, get
quickshell ipc call theme set wallpaper       # tema do papel de parede (ou wallpaper-light)
quickshell ipc call theme refreshWallpaper "" # refaz as paletas (ou passe um caminho de imagem)
```

## Clima

Serviço, chave da API e local ficam em `Preferences.weather`
(`userdata/preferences.json`, fora do git). Sem eles, a bandeja do clima mostra
um convite para o assistente (`controllers/WeatherSetup.qml`); depois, o botão
de engrenagem no cabeçalho da página o reabre. O assistente usa as caixas de
diálogo (`Dialogs.showForm`) em três passos: serviço e chave (validada na API),
localização (busca de cidade ou detecção automática pelo IP, via ipinfo.io) e
confirmação. Com um serviço já configurado, ele abre direto na localização,
mostrando o serviço atual com um botão "Alterar" para quem quiser trocá-lo.
Nada é gravado antes do último passo.

Cada serviço implementa o contrato de `controllers/weather/WeatherProvider.qml`
(validar chave, buscar locais, ler condição e previsão e normalizar os dados)
e entra na lista `Weather.providers`; hoje só há o OpenWeatherMap. Para um
serviço novo, crie o arquivo ao lado de `OpenWeatherMap.qml`, registre-o em
`Weather.providers` e acrescente a opção em `Preferences` (categoria "Clima").

Os ícones são desenhados por `components/common/WeatherIcon.qml` a partir da
condição normalizada (`clear`, `partly`, `cloudy`, `overcast`, `drizzle`,
`rain`, `storm`, `snow`, `fog`) e de dia/noite: camadas de sol ou lua, nuvens,
gotas, raio, flocos e névoa, animadas por um único relógio em loop. As nuvens
(`RollingCloud.qml`) ficam no lugar e os gomos rolam por cima, como uma
esteira. O ícone da barra anima sempre; os da bandeja, só com ela aberta (o
relógio para quando o ícone não está visível).

As antigas variáveis `_SHELL_WEATHER_API_KEY` e `_SHELL_WEATHER_LOCATION`, se
ainda existirem no ambiente, são importadas uma vez quando as preferências do
clima estão vazias.

O botão de clima da barra abre a bandeja direto na página de clima
(`modules/notifications/WeatherPage.qml`): condição atual, próximas horas,
detalhes e a previsão de cinco dias. Ela compartilha a mesma gaveta e o mesmo
tamanho da página de notificações; com ela aberta, o botão de clima e o relógio
trocam de página deslizando o conteúdo para os lados (clima à esquerda,
notificações à direita).
