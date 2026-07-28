# Plano de implementação — Login nativo Flutter + WebView só em `/tv`

**Audiência:** agente/desenvolvedor que vai continuar este trabalho  
**App:** `flutter-kioske-webview` (kiosk Portal Diário TV)  
**Plataforma-alvo:** Amazon Fire Stick / Android TV (controle remoto D-pad)  
**Data do handoff:** 2026-07-28  
**Status atual:** PoC com WebView + SSO Microsoft **rejeitada para UX de login** no Fire Stick

---

## 1. Objetivo

Permitir que TVs corporativas (Fire Stick) exibam o dashboard do Portal Diário em:

`https://portal-diario.gruposolucaoecia.com.br/tv`

com:

1. **Login 100% nativo no Flutter** (focável por controle remoto)
2. **Sessão persistente** (idealmente logar uma vez por dispositivo)
3. **WebView apenas depois de autenticado**, só para renderizar `/tv`
4. Sem digitar e-mail/senha dentro de páginas web (Microsoft login no WebView **não funciona bem** com D-pad)

---

## 2. Contexto e decisão arquitetural

### 2.1 O que já foi tentado e por que falhou

| Abordagem | Resultado |
|---|---|
| Abrir `/tv` direto no WebView | Portal fica carregando API e **não redireciona** para login |
| Abrir `/` no WebView + SSO Microsoft | Login web é hostil ao D-pad do Fire Stick |
| Overlay Flutter que só dispara o clique no botão Microsoft | Botão inicial Flutter OK; **após ir ao WebView Microsoft, controle falha** |
| Pré-preencher `login_hint` + JS no campo senha | Mitiga e-mail, **não resolve** teclado/foco da senha no WebView |

**Conclusão sênior:** autenticação deve sair do WebView. WebView = display do dashboard.

### 2.2 Arquitetura-alvo

```
┌─────────────────────────────────────────────┐
│ Flutter (Fire Stick / D-pad)                │
│  1. Splash / check sessão local             │
│  2. Tela Login nativa (usuário + senha/TV)  │
│  3. AuthService → API do Portal             │
│  4. Persistir tokens/cookies com segurança  │
│  5. Injetar sessão no WebView               │
│  6. Navegar WebView → /tv                   │
│  7. Manter wakelock + kiosk landscape       │
└─────────────────────────────────────────────┘
```

**Regra de ouro:** até a autenticação estar concluída, **não montar** `WebViewWidget` na árvore (Platform View no Android TV “engole” o D-pad).

---

## 3. Estado atual do repositório Flutter

### 3.1 Estrutura relevante

- App principal: `lib/main.dart` (hoje monolítico; **refatorar**)
- Config: `.env` / `.env.example`
- Android TV já preparado: `LEANBACK_LAUNCHER`, touchscreen opcional
- ApplicationId: `br.com.gscia.portal_diario_tv`
- Dependências atuais: `webview_flutter`, `wakelock_plus`, `flutter_dotenv`

### 3.2 Config atual (`.env`)

```env
PORTAL_BASE_URL=https://portal-diario.gruposolucaoecia.com.br
PORTAL_TV_PATH=/tv
LOGIN_HINT=robertomello@gscia.com.br
API_BASE_URL=http://localhost:3010/api
```

### 3.3 Conta de operação (TV)

- E-mail padrão de kiosk: `robertomello@gscia.com.br`
- Serão ~4 TVs (2 Fire Stick + LG/Samsung via browser — este plano é **Fire Stick/Android**)
- Sessão **não é compartilhada** entre dispositivos; cada Stick autentica e persiste localmente

### 3.4 Comportamentos kiosk a preservar

- Landscape forçado
- Immersive sticky
- `wakelock_plus` (tela não apaga)
- Retry de rede no dashboard
- Após autenticado, permanecer em `/tv`

---

## 4. Pré-requisito bloqueante (API / Portal)

> Sem um destes caminhos, o plano Flutter **não fecha**.

O portal hoje é SPA Angular com **“Entrar com Microsoft”** (Azure AD / MSAL). O agente precisa, no repo da API/portal, identificar **como criar sessão usável pelo front `/tv`**.

### 4.1 Opções aceitáveis (em ordem de preferência operacional)

#### Opção A — API de login + emissão de sessão web (ideal)

1. Flutter chama `POST /api/.../login` (ou equivalente) com credenciais ou token
2. API devolve:
   - access token / refresh token **e/ou**
   - cookies de sessão do domínio `portal-diario.gruposolucaoecia.com.br`
3. Flutter injeta cookies no `WebViewCookieManager` e abre `/tv`

#### Opção B — Device Code Flow (muito bom para TV)

1. Flutter mostra código + URL (`microsoft.com/devicelogin`)
2. Operador autentica no celular
3. App recebe tokens
4. Backend troca tokens por sessão web **ou** front `/tv` aceita Bearer/MSAL bootstrap via JS inject

#### Opção C — Resource Owner Password (ROPC) — só se AD permitir

Geralmente **desencorajado** e bloqueado com MFA. Usar apenas se TI/Azure liberar para conta de serviço sem MFA.

### 4.2 O que o agente da API deve documentar antes/durante a implementação

Responder objetivamente:

1. Qual endpoint autentica?
2. Qual o payload de request/response?
3. A rota `/tv` valida o quê? (cookie? `Authorization`? MSAL `localStorage`?)
4. Como um cliente nativo estabelece o **mesmo** estado de auth que o browser?
5. Tempo de expiração + refresh
6. CORS/cookie `Domain`, `Secure`, `HttpOnly`, `SameSite`
7. Existe endpoint “TV kiosk” / service account?

**Entrega mínima da API:** contrato OpenAPI ou exemplo `curl` de login + prova de que, com o cookie/token obtido, `GET /tv` (ou APIs do dashboard) funciona.

---

## 5. Plano de implementação Flutter (fases)

### Fase 0 — Discovery (obrigatória, curta)

1. Mapear auth do portal/API no repositório backend
2. Escolher Opção A/B/C
3. Validar com `curl`/Postman que tokens/cookies abrem dados do dashboard
4. Atualizar este plano com o contrato real (substituir placeholders)

**Exit criteria:** “sei exatamente o que injetar no WebView para `/tv` renderizar autenticado”.

### Fase 1 — Fundação do app

Refatorar `lib/` para algo próximo de:

```
lib/
  main.dart
  app.dart
  config/app_config.dart
  auth/
    auth_repository.dart
    auth_session.dart
    token_storage.dart
  ui/
    login_screen.dart          # D-pad first
    splash_screen.dart
    tv_dashboard_screen.dart   # só WebView
  webview/
    session_injector.dart
    tv_webview.dart
```

Dependências sugeridas:

- `http` ou `dio`
- `flutter_secure_storage` (tokens)
- manter `webview_flutter` + `webview_flutter_android`
- manter `wakelock_plus` + `flutter_dotenv`

### Fase 2 — Login nativo TV-first

Requisitos de UX (Fire Stick):

- Uma tela, poucos focáveis
- Autofocus no primeiro campo
- D-pad move entre: usuário → senha → botão Entrar
- `HardwareKeyboard` / `Shortcuts` para `Select` / `Enter` / `DPAD_CENTER`
- Teclado do sistema Android TV ao focar `TextField`
- Visual grande (fonte ≥ 20–24, botão ≥ 64dp altura)
- **Não** montar WebView nesta fase

Campos:

- Usuário (default `LOGIN_HINT`)
- Senha
- Botão Entrar
- Estado de loading/erro legível à distância

Se Device Code Flow:

- Mostrar código grande + instrução “no celular, acesse …”
- Polling até autenticar

### Fase 3 — Persistência de sessão

- Salvar access/refresh (ou cookies serializados) em `flutter_secure_storage`
- No boot:
  1. Se sessão válida → ir direto ao dashboard WebView `/tv`
  2. Se expirada e houver refresh → renovar
  3. Senão → LoginScreen
- Tratar logout/expiração mid-flight: voltar ao login nativo (sem tentar SSO web)

### Fase 4 — Injeção de sessão + WebView `/tv`

Fluxo:

1. Auth OK
2. `WebViewCookieManager` / JS bootstrap (conforme contrato da API)
3. `loadRequest(PORTAL_BASE_URL + PORTAL_TV_PATH)`
4. Habilitar third-party cookies se ainda necessário para assets
5. `onWebResourceError` → retry com backoff curto (ex.: 15s)
6. Opcional: bloquear navegação para fora do host do portal (kiosk lock)

**Importante:** se `/tv` depender de MSAL em `localStorage`, a injeção só de cookie pode falhar. Nesse caso a API precisa:

- emitir cookie de sessão server-side que o Angular respeite, **ou**
- endpoint/bootstrap que hidrate o MSAL storage, **ou**
- versão TV do front que leia token via query/hash/bridge (menos elegante)

### Fase 5 — Hardening Fire Stick

- Manter `LEANBACK_LAUNCHER`
- Não reintroduzir WebView antes do login
- Testar: cold start, restart Stick, Wi-Fi drop, token expirado
- `adb install -r` em device real
- Confirmar wakelock (não dormir)

### Fase 6 — Deploy

- `flutter build apk --release`
- Instalar nos 2 Fire Sticks via `adb connect IP:5555`
- Login uma vez por Stick
- Validar que reabre em `/tv` sem novo login (até expirar política AD)

---

## 6. Contrato técnico (Device Code — API ↔ Flutter)

Fonte: T-B1 (`POST /api/auth/device/*`). Base Flutter: `API_BASE_URL` (ex. `http://host:3010/api`).  
**Nunca** logar `deviceCode` / tokens. Cookie-based `POST /auth/refresh` permanece SPA-only; nativo usa body refresh.

### 6.1 Device Code — start / poll / refresh

#### `POST {API_BASE_URL}/auth/device/start` (`@Public()`)

Sem body. Resposta **200**:

```json
{
  "deviceCode": "...",
  "userCode": "ABCD-EFGH",
  "verificationUri": "https://microsoft.com/devicelogin",
  "verificationUriComplete": "https://microsoft.com/devicelogin?user_code=...",
  "expiresIn": 900,
  "interval": 5
}
```

`verificationUriComplete` é opcional.

#### `POST {API_BASE_URL}/auth/device/poll` (`@Public()`)

```json
{ "deviceCode": "..." }
```

| Resultado | HTTP | Body |
|-----------|------|------|
| Aguardando | 200 | `{ "status": "pending" }` |
| Desacelerar poll | 200 | `{ "status": "slow_down" }` |
| Autorizado | 200 | ver abaixo + `Set-Cookie` |
| Terminal | 4xx | `{ "error": "expired_token" \| …, "message": "…" }` |

Autorizado:

```json
{
  "status": "authorized",
  "idToken": "...",
  "graphAccessToken": "...",
  "refreshToken": "...",
  "expiresIn": 3600
}
```

Flutter **obrigatoriamente** usa `refreshToken` do JSON (além do cookie).

#### `POST {API_BASE_URL}/auth/device/refresh` (`@Public()`)

```json
{ "refreshToken": "..." }
```

Resposta: `{ "idToken", "graphAccessToken?", "refreshToken?" }` (+ opcional `expiresIn`).

#### Curl (lab)

```bash
curl -s -X POST http://localhost:3010/api/auth/device/start
curl -s -X POST http://localhost:3010/api/auth/device/poll \
  -H "Content-Type: application/json" \
  -d '{"deviceCode":"<from-start>"}'
curl -s -X POST http://localhost:3010/api/auth/device/refresh \
  -H "Content-Type: application/json" \
  -d '{"refreshToken":"<from-authorized>"}'
```

### 6.2 Cookie de refresh (WebView)

| Campo | Valor |
|-------|-------|
| Nome | `portal_auth_refresh` |
| Path | `/api/auth` |
| SameSite | `lax` |
| HttpOnly | `true` (só via `WebViewCookieManager`, nunca JS) |
| Secure | conforme API (`shouldUseSecureCookies`) |
| Domínio | host da **API** (origem `/api/auth/*`) |

### 6.3 SPA `localStorage` (host do portal)

| Key | Valor |
|-----|-------|
| `portal_diario_ad_token` | `idToken` (Bearer) |
| `portal_diario_graph_token` | `graphAccessToken` (ou vazio) |

`/tv` não usa `authGuard`; APIs exigem Bearer via interceptor.

### 6.4 Injeção no WebView (T-K3)

```dart
await cookieManager.setCookie(
  WebViewCookie(
    name: 'portal_auth_refresh',
    value: refreshToken,
    domain: apiHost,
    path: '/api/auth',
  ),
);
// Após first load no origin do portal:
// localStorage.setItem('portal_diario_ad_token', idToken);
// localStorage.setItem('portal_diario_graph_token', graphOrEmpty);
await controller.loadRequest(Uri.parse(tvUrl));
```

---

## 7. Critérios de aceite

- [ ] Com controle do Fire Stick, dá para focar campos e pressionar Entrar **sem WebView**
- [ ] Login autenticado via API (não via página Microsoft no WebView)
- [ ] Após sucesso, WebView abre diretamente `.../tv` com dashboard útil (não spinner eterno)
- [ ] Reiniciar o app/Stick mantém sessão (dentro da validade)
- [ ] Expiração da sessão leva de volta ao login nativo
- [ ] Landscape + wakelock + fullscreen preservados
- [ ] APK release instalável via adb no Fire Stick

---

## 8. Fora de escopo (neste handoff)

- App Tizen (Samsung) / webOS (LG) nativo
- Publicação em lojas
- Trocar o front Angular do `/tv`
- Compartilhar uma única sessão entre várias TVs

Para LG/Samsung: continuar browser da TV ou Stick HDMI; este plano resolve Android/Fire OS.

---

## 9. Riscos e mitigações

| Risco | Mitigação |
|---|---|
| `/tv` só aceita MSAL browser | Backend deve emitir sessão web compatível ou bootstrap TV |
| MFA obriga interação humana frequente | Conta de serviço sem MFA / Device Code / Conditional Access exception para kiosk |
| Cookie `HttpOnly` não acessível via JS | Usar `WebViewCookieManager` nativo (não JS) |
| Platform View rouba D-pad | Nunca montar WebView antes do auth |
| Disco baixo no PC de build (~10GB livres no C:) | Limpar caches Gradle ou `GRADLE_USER_HOME` em outro drive |

---

## 10. Sequência de trabalho recomendada para o agente

1. **No repo da API/portal:** discovery do auth + prova com curl  
2. Documentar contrato real neste arquivo (seção 6)  
3. **No Flutter:** implementar Auth + LoginScreen TV-first  
4. Implementar SessionInjector + TvDashboardScreen  
5. Remover fluxo SSO-via-WebView atual de `main.dart`  
6. Testar no Fire Stick (`192.168.11.61` foi usado em lab; IPs mudam)  
7. Entregar APK release + instruções de install

---

## 11. Comandos úteis

```bash
# Build
flutter pub get
flutter build apk --release

# Fire Stick
adb connect <IP>:5555
adb devices
adb install -r build/app/outputs/flutter-apk/app-release.apk
adb shell am start -n br.com.gscia.portal_diario_tv/.MainActivity
```

Se Gradle falhar por zip corrompido/disco:

```powershell
$env:GRADLE_USER_HOME = "G:\gradle-cache"   # ou outro disco com espaço
flutter clean
flutter build apk --release
```

---

## 12. Definição de pronto (DoD)

Este trabalho só está pronto quando um operador, **apenas com o controle do Fire Stick**, consegue:

1. Abrir o app  
2. Autenticar na UI Flutter  
3. Ver o dashboard `/tv`  
4. Desligar/ligar o Stick e voltar ao dashboard sem refazer login (enquanto a sessão for válida)

Qualquer solução que exija digitar senha **dentro** do WebView Microsoft está **fora** da definição de pronto.
