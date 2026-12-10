# Instalador do Mac (gerado no seu Mac)

O GitHub Actions gera Windows, Linux e Android. O instalador do Mac (`.dmg`) é gerado no
seu Mac com o script `infradev/build-mac.sh`, que compila e já publica no GitHub, na mesma
página de download dos outros instaladores.

O script gera o instalador para o tipo de processador do Mac em que roda: Apple Silicon
(M1, M2, M3, M4...) gera `infradev-remote-<versão>-aarch64.dmg`, e Mac Intel gera
`infradev-remote-<versão>-x86_64.dmg`.

## Preparar o Mac (só uma vez)

1. **Xcode**: instale pela App Store (é grande, demora). Depois abra o Terminal e rode:
   ```
   sudo xcode-select -s /Applications/Xcode.app
   sudo xcodebuild -license accept
   sudo xcodebuild -runFirstLaunch
   ```
2. **Homebrew**: se ainda não tiver, siga o comando do site https://brew.sh e, no fim,
   rode as linhas que ele mostrar em "Next steps".
3. **GitHub CLI** (para publicar):
   ```
   brew install gh
   gh auth login
   ```
   Escolha `GitHub.com`, `HTTPS`, `Login with a web browser` e entre com a conta
   `infradev-solutions`.
4. **Baixar o script**:
   ```
   curl -fsSL https://raw.githubusercontent.com/infradev-solutions/rustdesk/master/infradev/build-mac.sh -o ~/build-mac.sh
   ```

O script instala sozinho o resto (Rust, Flutter, bibliotecas) dentro da pasta
`~/InfraDevBuild`. Ele precisa de uns 30 GB livres.

## Toda vez que for gerar uma versão nova

1. No GitHub, abra **Actions → InfraDev Remote - gerar instaladores → Run workflow**.
   Esse build gera Windows, Linux e Android e também arquivos que o Mac usa.
2. Espere uns 20 minutos (até o job `generate-bridge` ficar verde). Pode ser bem depois,
   à noite, por exemplo.
3. No Mac, no Terminal:
   ```
   bash ~/build-mac.sh
   ```
   Pode deixar rodando e ir dormir: o Mac não entra em repouso enquanto o script roda.
   Deixe o carregador ligado se for um notebook.

Na primeira vez demora de 1 a 2 horas. Nas próximas, bem menos, porque as bibliotecas
ficam guardadas.

No fim aparece `PRONTO`, e o `.dmg` já está em
https://github.com/infradev-solutions/infradev-remote/releases/tag/instaladores
(e uma cópia em `~/InfraDevBuild/instaladores`).

Para só gerar o `.dmg`, sem publicar: `bash ~/build-mac.sh --sem-publicar`.

## Se der erro

A mensagem começa com `XX ERRO` e diz o que fazer na maioria dos casos. O registro
completo fica em `~/InfraDevBuild/logs/`. Se não souber resolver, mande o arquivo
mais recente dessa pasta para o Claude no projeto.

Erros comuns:

- **"não achei nenhum 'Run workflow' do GitHub para o commit atual"**: o código mudou depois
  do último build. Rode o passo 1 de novo e espere o `generate-bridge` ficar verde.
- **"o Xcode não está instalado ou configurado"**: faça o item 1 de "Preparar o Mac".
- **"o GitHub CLI não está conectado"**: rode `gh auth login`.

## Abrir o app no Mac do cliente

O instalador não tem assinatura da Apple (exige conta paga de desenvolvedor). Na primeira
vez que o cliente abrir, o macOS avisa que não pode verificar o desenvolvedor. Para abrir:

- **macOS 15 ou mais novo**: tente abrir uma vez, depois vá em **Ajustes do Sistema →
  Privacidade e Segurança**, role até o aviso do RustDesk e clique em **Abrir Mesmo Assim**.
- **macOS 14 ou mais antigo**: clique com o botão direito no app → **Abrir** → **Abrir**.

Depois disso, conceda as permissões de **Gravação de Tela** e **Acessibilidade** que o
app pedir.
