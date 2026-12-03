<p align="center">
  <img src="docs/images/banner.png" alt="Wireport, cliente HTTP nativo para Mac" width="100%">
</p>

<p align="center">
  macOS 15 ou mais novo · Swift e SwiftUI · GPL-3.0
</p>

O **Wireport** é um cliente HTTP nativo para Mac. Tem o visual calmo de um app de terminal bem-feito e os recursos que fazem falta no dia a dia de quem testa APIs: coleções, ambientes, auth herdada, scripts do Postman, Runner e importação. Sem conta, sem nuvem: tudo fica no seu Mac.

<p align="center">
  <img src="docs/images/screens/01-janela-principal-claro.png" alt="Janela principal: coleção à esquerda, pedido no meio, resposta à direita" width="90%">
</p>

## O que ele faz

- **Pedidos em abas**, com Params ligados à URL, Headers, Auth, Body (JSON, texto, form, multipart) e `{{variáveis}}` destacadas na própria URL (em vermelho quando não existem). Colar um `curl` na barra de URL vira pedido.
- **Coleções e pastas** com auth herdada (Bearer, Basic, API Key) e variáveis por coleção, pasta e pedido.
- **Ambientes** (Staging, Produção…) com valor inicial e valor atual; os valores secretos ficam no **Keychain**. Em Produção, métodos que mudam dados pedem confirmação.
- **Resposta** com corpo formatado, busca, headers, cookies e a **linha do tempo** (DNS, TCP, TLS, espera, download, redirecionamentos).
- **Capturar sem código**: regras que guardam um valor da resposta (JSONPath, header, cookie, status) numa variável. Ou clique com o botão direito num valor → **Guardar como variável**.
- **Renovar sozinho no 401**: escolha o pedido de Login da coleção; quando outro pedido recebe 401, o Wireport roda o Login, atualiza o token e repete o pedido uma vez.
- **Scripts `pm.*` do Postman** antes do pedido e depois da resposta: `pm.test`, `pm.expect`, `pm.environment`, `pm.request`, `pm.sendRequest`, `console.log`. Rodam em JavaScriptCore, na ordem coleção → pasta → pedido, com limite de 5 s por script.
- **Runner**: executa a coleção inteira, com iterações, dados de um CSV ou JSON (cada coluna vira `{{variável}}`), ordem arrastável e inspeção de cada resposta.
- **Importar** coleções e ambientes do Postman (v2.1 e exportação completa) e comandos cURL, com prévia do que entra e do que muda.
- **Gerar código** do pedido em cURL, HTTPie, `fetch`, Python e Swift.
- **Busca rápida ⌘K** em pedidos, histórico e ações.

<p align="center">
  <img src="docs/images/screens/04-scripts-testes-escuro.png" alt="Scripts e testes no tema escuro" width="90%">
</p>

<p align="center">
  <img src="docs/images/screens/05-runner-claro.png" alt="Runner executando a coleção com dados de um CSV" width="90%">
</p>

## Atalhos

| Ação | Atalho |
| --- | --- |
| Enviar | ⌘↩ |
| Busca rápida | ⌘K |
| Nova aba | ⌘T |
| Novo pedido a partir do cURL copiado | ⇧⌘N |
| Salvar pedido · fechar aba | ⌘S · ⌘W |
| Aba seguinte · anterior | ⇧⌘] · ⇧⌘[ |
| Gerar código | ⌥⌘C |
| Importar | ⇧⌘I |
| Executar coleção (Runner) | ⇧⌘R |
| Trocar de ambiente · sem ambiente | ⌃1…⌃9 · ⌃0 |
| Editar ambiente ativo | ⇧⌘E |

## Instalação

1. Baixe o `Wireport-<versão>.dmg` na página de [Releases](https://github.com/LucasrsRodrigues/wireport/releases/latest).
2. Abra o `.dmg` e arraste o **Wireport** para **Aplicativos**.
3. Na primeira vez, o macOS bloqueia a abertura (veja abaixo).

Funciona em Macs com Apple Silicon e Intel.

### Por que o macOS avisa na primeira vez

O Wireport ainda não é assinado com um certificado Developer ID nem notarizado pela Apple (isso exige a conta paga do Apple Developer Program). O app é assinado localmente (“ad-hoc”), então o Gatekeeper mostra que não consegue verificá-lo. Para liberar:

1. Abra o Wireport uma vez e feche o aviso.
2. Vá em **Ajustes do Sistema → Privacidade e Segurança**, role até o aviso sobre o Wireport e clique em **Abrir Mesmo Assim**.

Ou, pelo Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Wireport.app
```

Confira o arquivo baixado com o `.sha256` publicado junto:

```bash
shasum -a 256 -c Wireport-1.0.0.dmg.sha256
```

### Dados

Os dados ficam em `~/Library/Application Support/Wireport` (JSON legível) e os valores secretos no Keychain, no serviço `app.wireport.secrets`.

## Compilar a partir do código

Precisa do Xcode 16 ou mais novo e do [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen generate
open Wireport.xcodeproj
```

Outras ferramentas do pacote:

```bash
swift test                        # cliente HTTP, variáveis, capturas, importação, scripts, Runner
swift run wire GET https://httpbin.org/get Accept:application/json
swift run wire run colecao.postman_collection.json --env ambiente.json
swift run Brand                   # ícone do app, banner e fundo do .dmg
swift run Snapshots docs/images/screens   # telas em PNG (claro/escuro)
scripts/release.sh                # dist/Wireport-<versão>.dmg universal + .sha256
```

## Estrutura

```
App/                 alvo do app (@main, Info.plist, ícone)
Sources/HTTPCore     cliente URLSession, métricas, regras de envio e formatação
Sources/Model        coleções, ambientes, variáveis, auth, capturas, armazenamento e Keychain
Sources/Importers    Postman, cURL, prévia de importação e geração de código
Sources/Scripting    scripts pm.* em JavaScriptCore
Sources/DesignSystem tokens, componentes e marca (iguais ao Figma)
Sources/AppUI        telas SwiftUI, Runner, busca rápida, ajustes
Sources/wire         linha de comando
scripts/release.sh   gera o .dmg da versão do project.yml
ONDAS.md             o que já foi feito e o que falta
```

## Licença

O Wireport é distribuído sob a **GPL-3.0** ([LICENSE](LICENSE)).
