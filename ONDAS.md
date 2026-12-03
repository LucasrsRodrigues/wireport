# Wireport — ondas

Cliente HTTP nativo para macOS: interface calma (estilo HTTPie), funções do Postman.
Design aprovado em 02/12/2026: Figma `LQ8xpTshPXErfqZ6aQFWSb` (página 06 = telas, 07 = biblioteca, 08 = entrega).
Regras de comportamento herdadas do protótipo em egui: `docs/MECHANICS.md`.

## Camadas

```
App/ (Xcode, @main) → AppUI (SwiftUI) → Model (coleções, ambientes, variáveis, auth herdada, captura)
                                       → Importers (Postman v2.1, cURL; exportar cURL/HTTPie)
                                       → HTTPCore (URLSession, métricas, regras de tamanho/tempo)
                      AppUI → DesignSystem (tokens e marca do Figma)
```

Dados ficam em `~/Library/Application Support/Wireport/` como JSON legível (uma coleção por arquivo),
pensando em versionar coleções no git depois. Secretas vão para o Keychain (`app.wireport.secrets`).

## Onda 0 — núcleo testável (sem interface)
- [x] HTTPCore: enviar, cancelar, seguir redirecionamentos (limite 21) ou não, verificar SSL ou não, sem limite de tempo
- [x] Métricas por etapa (DNS, TCP, TLS, TTFB), versão HTTP, IP remoto
- [x] Regras do MECHANICS.md: tamanho da resposta, formato de tempo/tamanho/“há”, classe de status, binário, limite de preview
- [x] Model: pedido, pasta, coleção, ambiente, globais; `{{variáveis}}` com ordem pedido › pasta › coleção › ambiente › globais
- [x] Auth herdada (pedido → pasta → coleção): nenhuma, Basic, Bearer, API key
- [x] Captura sem código: JSONPath simples / header / status → variável
- [x] Importar Postman v2.1 (coleção + ambiente) e cURL; exportar cURL e HTTPie
- [x] `swift run wire` para testar contra APIs reais

Estado em 02/12/2026: Ondas 0–2 prontas; 36 testes passando; `swift run Snapshots` gera as telas em docs/images/screens.
Envio de verdade testado pelo `wire` (httpbin, badssl, DNS inválido); dentro do app ainda falta testar à mão.

## Onda 1 — fundação do app
- [x] DesignSystem (tokens do Figma 07), Brand (ícone 21:2, banner, .dmg), XcodeGen + ad-hoc
- [x] Janela: barra lateral (Coleções | Ambientes | Histórico), abas de pedido, ambiente ativo
- [x] Persistência JSON + Keychain

## Onda 2 — pedido e resposta (telas 01, 07)
- [x] Barra de URL com variáveis destacadas, colar cURL, ⌘↩ / esc
- [x] Params ↔ URL, Headers, Auth, Body (JSON, texto, form), Capturar
- [x] Resposta: status, Pretty/Raw, Headers, Linha do tempo; estados enviando/falha/binário
- [x] Histórico

## Onda 3 — coleções e ambientes (telas 02, 03, 11)
- [x] Editor de ambiente (inicial × atual, secretas no Keychain, Produção com confirmação)
- [x] Auth da coleção com “Quem usa” e variáveis da coleção (sheet; ainda não é a tela cheia do Figma 03)
- [x] Renovar sozinho no 401
- [x] Clique direito num valor → Guardar como variável (+ copiar valor/caminho, usar num teste, filtrar)

## Onda 4 — (telas 06, 08, 09, 10)
- [x] Ajustes, Gerar código (cURL, HTTPie, fetch, Python, Swift)
- [x] Importar: sheet com prévia (Figma 06) — soltar arquivo/pasta, ⌘V cURL, chips de formato, avisos, nome repetido vira “(2)”; OpenAPI/Insomnia/HTTPie/.http só detectados
- [x] Busca rápida ⌘K

## v1 (telas 04, 05)
- [x] Scripts `pm.*` em JavaScriptCore + testes (coleção → pasta → pedido, pm.sendRequest, console, limite 5 s; falta realce de JS e autocompletar)
- [x] Runner com CSV/JSON (janela própria ⇧⌘R, ordem salva na coleção, setNextRequest, inspector; falta histórico de execuções)
- [ ] OpenAPI, Insomnia, .http; OAuth 2, Digest, AWS SigV4
