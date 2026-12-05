# UNI2 Rank Wars (Standalone Lua Add-on)

Add-on oficial do **Rank Wars** para o **UNI2 Improvement Mod** (`UNI2-IM\Addons\RankWars`).
**A BRAZILIAN IN HOUSE RANK SYSTEM** **DO NOT INSTALL** if you're not in the discord UNIBR server.

## Recursos

- Leitura de links do Rank Wars (`create`, `join`, `replay`) via linha de comando e Steam launch query.
- Criação automática de sala Player Match (limite de 2 jogadores + rematch conforme `first_to`) e entrada automática do convidado.
- Captura de resultados e envio automático dos replays `.rep` para a API do Rank Wars com retry exponencial.
- Placar ao vivo em pips direto no HUD da batalha (`src/presentation/hud.lua`).
- Janela in-game no menu F1 (`Mod -> Rank Wars`), toasts de notificação, Steam Rich Presence, Replay Viewer e modo Sandbox de teste.
- Replays do set em sequência: o **Assistir** do painel baixa todas as lutas do set (`GET /replays/set/{matchId}`) e, ao fim de cada replay, a janela oferece **Watch game N**.
- WebSocket da API (`wss://<api>/api/im/v1/ws`): aceita/recusa partidas direto na janela, sincroniza o catálogo de ícones de rank (`welcome.ranks`) e exibe o slide animado em RmlUi com pontos ganhos/perdidos e promoção/rebaixamento após cada luta. Na primeira conexão de cada jogo, o dono da conta autoriza o acesso na DM do bot do Rank Wars no Discord; o token fica salvo na config do mod (`RankWars.LiveToken_<SteamID>`).
- Aviso de atualização do IM: ao abrir um link do Rank Wars (criar/entrar/replay), aceitar partida pela janela ou criar partida de teste, o add-on compara a versão do IM com a última release estável do [UNI2 Improvement Mod](https://github.com/Zanaylo/UNI2-Improvement-Mod/releases) (usa a verificação do próprio IM pelo `uni2.im_update()`; se o núcleo não tiver essa função ou o jogador tiver desligado a verificação, consulta o `/releases/latest` do GitHub) e, se houver versão nova, abre uma tela em RmlUi (`ui/update_notice.rml`) pedindo para atualizar pelo `UNI2ModLoader.exe`. Dá para continuar mesmo assim; depois disso o mesmo fluxo não pergunta de novo por 15 minutos. A última versão vista fica em `RankWars.ImLatestVersion` na config do mod. Sem RmlUi, o aviso vira um toast.

O WebSocket e o slide em RmlUi precisam do `uni2.ws` e `uni2.rml` do UNI2-IM (núcleo 1.0.0+). Num núcleo antigo o add-on continua funcionando com fallback.

## Arquitetura

```text
main.lua                 Entry point mínimo (chama src/app/bootstrap.lua)
src/
  core/                  Primitivas puras e reutilizáveis (class, cooldown, state_machine)
  domain/                Regras de negócio e contratos sem acoplamento com uni2.*
  infra/                 Adaptadores HTTP, Steam, memória e automação de sala
  app/                   Casos de uso (session, replay_viewer) e composition root (bootstrap)
  presentation/          HUD D3D9 e janela ImGui
tests/
  support/               Runner, FakeEnv isolado e spies
  unit/<camada>/         Specs unitários espelhando src/
  integration/           Testes ponta a ponta do bootstrap/main.lua
```

## Instalação

### Pelo UNI2 Mod Loader (recomendado)
1. Abra o `UNI2ModLoader.exe` na pasta do jogo.
2. Na aba **ADD-ONS**, cole a URL deste repositório no campo de link na parte inferior e clique em **DOWNLOAD & INSTALL** (ou baixe o `.zip` em Releases e clique em **INSTALL ZIP / BUNDLE**).
3. Mantenha **Rank Wars** ativado e clique em **PLAY UNI2 (STEAM)**.

Para atualizar depois, basta clicar em **UPDATE LINKED** no `UNI2ModLoader.exe` (ou ativar a checagem automática no startup na aba **CORE BASE**).

### Instalação Manual
Extraia os arquivos (`addon.ini` e `main.lua`) para:
```text
<Pasta do UNI2>\UNI2-IM\Addons\RankWars\
```

Para empacotar localmente:
```powershell
.\package.ps1
```
