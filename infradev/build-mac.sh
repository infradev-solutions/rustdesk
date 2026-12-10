#!/usr/bin/env bash
# Gera o instalador do InfraDev Remote para Mac (.dmg) neste Mac e publica no GitHub.
#
# Como usar (passo a passo completo em infradev/MAC.md):
#   curl -fsSL https://raw.githubusercontent.com/infradev-solutions/rustdesk/master/infradev/build-mac.sh -o ~/build-mac.sh
#   bash ~/build-mac.sh
#
# Opções:
#   --sem-publicar   só gera o .dmg, sem enviar para o GitHub
#   --branch NOME    usa outro branch em vez do master
#
# O GitHub Actions continua gerando Windows, Linux e Android. O Mac é gerado aqui porque
# os computadores Mac do GitHub vivem sem vaga e o build acabava cancelado.
# Antes de rodar, use "Run workflow" no GitHub: este script usa arquivos gerados por ele
# (bridge do Flutter) e o número do build, para o aviso de versão nova funcionar no Mac também.
#
# Na primeira vez demora mais (1 a 2 horas, compila as bibliotecas de vídeo).
# Nas próximas, bem menos. Pode deixar rodando à noite: o Mac não dorme enquanto roda.
set -euo pipefail

# Não deixar o Mac dormir no meio do build.
if [ -z "${INFRADEV_ACORDADO:-}" ] && command -v caffeinate > /dev/null; then
  export INFRADEV_ACORDADO=1
  exec caffeinate -dimsu bash "$0" "$@"
fi

REPO_APP="infradev-solutions/rustdesk"
REPO_INSTALADORES="infradev-solutions/infradev-remote"
TAG_FORK="infradev"
TAG_INSTALADORES="instaladores"
WORKFLOW="infradev-build.yml"
BASE="${INFRADEV_BUILD_DIR:-$HOME/InfraDevBuild}"

PUBLICAR=1
BRANCH=master
while [ $# -gt 0 ]; do
  case "$1" in
    --sem-publicar) PUBLICAR=0 ;;
    --branch) BRANCH="$2"; shift ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; exit 2 ;;
  esac
  shift
done

mkdir -p "$BASE/logs" "$BASE/bin" "$BASE/instaladores"
LOG="$BASE/logs/build-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1

INICIO=$(date +%s)
passo() { echo; echo "==> [$(date +%H:%M:%S)] $*"; }
erro() {
  trap - ERR
  echo
  echo "XX ERRO: $*"
  echo "XX O registro completo está em: $LOG"
  echo "XX Se não souber resolver, mande esse arquivo para o Claude no projeto."
  exit 1
}
trap 'erro "o comando acima falhou (linha $LINENO)."' ERR

# ---------------------------------------------------------------------------
passo "1/9 Conferindo o Mac"
[ "$(uname -s)" = Darwin ] || erro "este script é só para macOS."
case "$(uname -m)" in
  arm64)  ARCH=aarch64; TARGET=aarch64-apple-darwin ;;
  x86_64) ARCH=x86_64;  TARGET=x86_64-apple-darwin ;;
  *) erro "processador não reconhecido: $(uname -m)" ;;
esac
if [ "$ARCH" = x86_64 ] && [ "$(sysctl -n sysctl.proc_translated 2> /dev/null || echo 0)" = 1 ]; then
  erro "o Terminal está rodando com o Rosetta. Desmarque 'Abrir com o Rosetta' nas informações do Terminal e rode de novo."
fi
echo "macOS $(sw_vers -productVersion), processador $ARCH"

xcodebuild -version > /dev/null 2>&1 \
  || erro "o Xcode não está instalado ou configurado. Instale o Xcode pela App Store e rode:
   sudo xcode-select -s /Applications/Xcode.app && sudo xcodebuild -license accept && sudo xcodebuild -runFirstLaunch"
xcodebuild -version | head -n1

if ! command -v brew > /dev/null; then
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; break; fi
  done
fi
command -v brew > /dev/null \
  || erro "o Homebrew não está instalado. Instale com o comando do site https://brew.sh e rode este script de novo."

# ---------------------------------------------------------------------------
passo "2/9 Instalando ferramentas (Homebrew)"
for p in git gh python@3 llvm create-dmg pkg-config gnu-sed cocoapods; do
  if brew list --versions "$p" > /dev/null 2>&1; then
    echo "ok: $p"
  else
    brew install "$p"
  fi
done
hash -r

if [ "$PUBLICAR" = 1 ]; then
  gh auth status > /dev/null 2>&1 \
    || erro "o GitHub CLI não está conectado. Rode 'gh auth login' (escolha GitHub.com e entre com a sua conta) e rode este script de novo."
fi

# NASM 2.16 (o 3.x do Homebrew não funciona com as bibliotecas de vídeo).
if ! "$BASE/bin/nasm" --version 2> /dev/null | grep -q "2.16.03"; then
  (
    cd "$BASE"
    curl -fsSL -o nasm.zip https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/macosx/nasm-2.16.03-macosx.zip
    echo "0d29bcd8a5fc617333f4549c7c1f93d1866a4a0915c40359e0a8585bb1a5aa75  nasm.zip" | shasum -a 256 -c -
    unzip -qo nasm.zip
    cp nasm-2.16.03/nasm bin/nasm
  )
fi
export PATH="$BASE/bin:$PATH"
nasm --version

# ---------------------------------------------------------------------------
passo "3/9 Baixando o código do InfraDev Remote ($BRANCH)"
SRC="$BASE/rustdesk"
if [ ! -d "$SRC/.git" ]; then
  git clone "https://github.com/$REPO_APP.git" "$SRC"
fi
cd "$SRC"
git fetch --prune origin "$BRANCH"
git checkout -q --force -B "$BRANCH" "origin/$BRANCH"
git submodule sync --recursive > /dev/null
git submodule update --init --recursive --force
git submodule foreach --recursive -q 'git reset -q --hard && git clean -qffdx'
# Limpa sobras do build anterior, mas mantém a pasta target (deixa os próximos builds mais rápidos).
git clean -qffdx -e target
SHA=$(git rev-parse HEAD)
echo "commit $SHA"

# Versões iguais às do GitHub Actions (lidas do próprio workflow, para nunca ficarem diferentes).
WF=.github/workflows/flutter-build.yml
ler_env() { sed -n "s/^  $1: \"\([^\"]*\)\".*/\1/p" "$WF" | head -n1; }
VERSION=$(ler_env VERSION)
RUST_VERSION=$(ler_env MAC_RUST_VERSION)
VCPKG_COMMIT_ID=$(ler_env VCPKG_COMMIT_ID)
if [ "$ARCH" = aarch64 ]; then
  FLUTTER_VERSION=$(ler_env FLUTTER_MACOS_ARM_VERSION)
  BRIDGE_ARTIFACT=bridge-artifact-flutter-3.44
  EXTRA_BUILD_ARGS="--screencapturekit"
else
  FLUTTER_VERSION=$(ler_env FLUTTER_VERSION)
  BRIDGE_ARTIFACT=bridge-artifact
  EXTRA_BUILD_ARGS=""
fi
[ -n "$VERSION" ] && [ -n "$RUST_VERSION" ] && [ -n "$VCPKG_COMMIT_ID" ] && [ -n "$FLUTTER_VERSION" ] \
  || erro "não consegui ler as versões de $WF."
echo "versão $VERSION, Rust $RUST_VERSION, Flutter $FLUTTER_VERSION"

# ---------------------------------------------------------------------------
passo "4/9 Pegando os arquivos do build do GitHub para este commit"
# O GitHub gera o "bridge" (ligação entre Flutter e Rust) no começo do Run workflow.
# Usamos o do build feito com este mesmo commit, e o número dele vira o número desta versão.
RUN_INFO=$(gh api "repos/$REPO_APP/actions/workflows/$WORKFLOW/runs?head_sha=$SHA&per_page=20" \
  --jq '[.workflow_runs[] | select(.conclusion != "cancelled")] | .[0] | select(. != null) | "\(.id) \(.run_number)"' \
  2> /dev/null || true)
[ -n "$RUN_INFO" ] || erro "não achei nenhum 'Run workflow' do GitHub para o commit atual (${SHA:0:7}).
   Abra https://github.com/$REPO_APP/actions/workflows/$WORKFLOW, clique em 'Run workflow',
   espere uns 20 minutos (até o job 'generate-bridge' ficar verde) e rode este script de novo."
RUN_ID=${RUN_INFO% *}
RUN_NUMBER=${RUN_INFO#* }
echo "usando o build #$RUN_NUMBER do GitHub (run $RUN_ID)"
BRIDGE_DIR="$BASE/bridge-$RUN_ID"
if [ ! -f "$BRIDGE_DIR/src/bridge_generated.rs" ]; then
  mkdir -p "$BRIDGE_DIR"
  gh run download "$RUN_ID" -R "$REPO_APP" -n "$BRIDGE_ARTIFACT" -D "$BRIDGE_DIR" \
    || erro "o build #$RUN_NUMBER ainda não gerou o '$BRIDGE_ARTIFACT'. Espere o job 'generate-bridge' ficar verde e rode de novo."
fi
cp -R "$BRIDGE_DIR/." "$SRC/"
[ -f src/bridge_generated.rs ] || erro "arquivos do bridge incompletos."

# ---------------------------------------------------------------------------
passo "5/9 Aplicando a configuração InfraDev"
GITHUB_RUN_NUMBER="$RUN_NUMBER" bash infradev/apply-branding.sh
if [ "$ARCH" = aarch64 ]; then
  PATH="$(brew --prefix gnu-sed)/libexec/gnubin:$PATH" bash .github/patches/apply_flutter_3.44_source_patches.sh
fi

# ---------------------------------------------------------------------------
passo "6/9 Preparando Rust $RUST_VERSION e Flutter $FLUTTER_VERSION"
export PATH="$HOME/.cargo/bin:$PATH"
if ! command -v rustup > /dev/null; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain none --no-modify-path
fi
rustup toolchain install "$RUST_VERSION" --profile minimal --component rustfmt --target "$TARGET"
export RUSTUP_TOOLCHAIN="$RUST_VERSION"
rustc -V

FLUTTER_DIR="$BASE/flutter-$FLUTTER_VERSION"
if [ ! -x "$FLUTTER_DIR/bin/flutter" ]; then
  git clone -q --depth 1 -b "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi
export PATH="$FLUTTER_DIR/bin:$PATH"
flutter config --no-analytics > /dev/null
if [ "$ARCH" = aarch64 ]; then
  flutter config --no-enable-swift-package-manager > /dev/null
fi
# Mesmos ajustes no Flutter que o GitHub Actions faz.
if [ "$FLUTTER_VERSION" = "3.24.5" ]; then
  PATCH="$SRC/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff"
  if git -C "$FLUTTER_DIR" apply --check "$PATCH" 2> /dev/null; then
    git -C "$FLUTTER_DIR" apply "$PATCH"
  fi
fi
perl -pi -e 's#(?<!//)_setFramesEnabledState\(false\);#//_setFramesEnabledState(false);#' \
  "$FLUTTER_DIR/packages/flutter/lib/src/scheduler/binding.dart"
flutter --version | head -n1
flutter precache --macos > /dev/null
(cd flutter && flutter pub get --enforce-lockfile)

# ---------------------------------------------------------------------------
passo "7/9 Bibliotecas de vídeo e áudio (vcpkg). Na primeira vez esta parte demora"
export VCPKG_ROOT="$BASE/vcpkg"
if [ ! -d "$VCPKG_ROOT/.git" ]; then
  git clone -q https://github.com/microsoft/vcpkg "$VCPKG_ROOT"
fi
if [ "$(git -C "$VCPKG_ROOT" rev-parse HEAD)" != "$VCPKG_COMMIT_ID" ] || [ ! -x "$VCPKG_ROOT/vcpkg" ]; then
  git -C "$VCPKG_ROOT" fetch -q origin
  git -C "$VCPKG_ROOT" checkout -q --force "$VCPKG_COMMIT_ID"
  "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics
fi
if ! "$VCPKG_ROOT/vcpkg" install --x-install-root="$VCPKG_ROOT/installed"; then
  find "$VCPKG_ROOT/buildtrees" -name "*-err.log" -mmin -240 -exec sh -c 'echo "== $1"; tail -n 40 "$1"' _ {} \; || true
  erro "falha ao compilar as bibliotecas do vcpkg."
fi

# ---------------------------------------------------------------------------
passo "8/9 Compilando o InfraDev Remote (demora)"
if [ "$ARCH" = aarch64 ]; then
  # Mesmo mínimo de macOS do GitHub Actions (12.3, por causa do ScreenCaptureKit).
  MIN_MACOS_VERSION="12.3"
  perl -pi -e "s/MACOSX_DEPLOYMENT_TARGET=[0-9]+\.[0-9]+/MACOSX_DEPLOYMENT_TARGET=${MIN_MACOS_VERSION}/" build.py
  perl -pi -e "s/platform :osx, '.*'/platform :osx, '${MIN_MACOS_VERSION}'/" flutter/macos/Podfile
  perl -pi -e "s/osx_minimum_system_version = \"[0-9]+\.[0-9]+\"/osx_minimum_system_version = \"${MIN_MACOS_VERSION}\"/" Cargo.toml
  perl -pi -e "s/MACOSX_DEPLOYMENT_TARGET = [0-9]+\.[0-9]+;/MACOSX_DEPLOYMENT_TARGET = ${MIN_MACOS_VERSION};/" flutter/macos/Runner.xcodeproj/project.pbxproj
  export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS_VERSION"
fi
# shellcheck disable=SC2086
python3 ./build.py --flutter --hwcodec --unix-file-copy-paste $EXTRA_BUILD_ARGS
APP="./flutter/build/macos/Build/Products/Release/RustDesk.app"
[ -d "$APP" ] || erro "o build terminou mas o app não foi gerado em $APP."

# ---------------------------------------------------------------------------
passo "9/9 Criando o instalador .dmg"
DMG_NOME="infradev-remote-${VERSION}-${ARCH}.dmg"
DMG_FINAL="$BASE/instaladores/$DMG_NOME"
rm -f -- "./${DMG_NOME:?}" "${DMG_FINAL:?}"
for tentativa in 1 2 3; do
  # O create-dmg às vezes falha ao desmontar a imagem; tenta de novo.
  if create-dmg --icon "RustDesk.app" 200 190 --hide-extension "RustDesk.app" --window-size 800 400 \
       --app-drop-link 600 185 "$DMG_NOME" "$APP"; then
    break
  fi
  [ "$tentativa" = 3 ] && erro "o create-dmg falhou 3 vezes."
  rm -f -- "./${DMG_NOME:?}"
  sleep 10
done
mv "$DMG_NOME" "$DMG_FINAL"
echo "Instalador: $DMG_FINAL ($(du -h "$DMG_FINAL" | cut -f1))"

if [ "$PUBLICAR" = 1 ]; then
  echo "Publicando no GitHub..."
  gh release upload "$TAG_FORK" -R "$REPO_APP" --clobber "$DMG_FINAL"
  if gh release view "$TAG_INSTALADORES" -R "$REPO_INSTALADORES" > /dev/null 2>&1; then
    gh release upload "$TAG_INSTALADORES" -R "$REPO_INSTALADORES" --clobber "$DMG_FINAL"
    echo "Publicado: https://github.com/$REPO_INSTALADORES/releases/tag/$TAG_INSTALADORES"
  else
    echo "Aviso: a release '$TAG_INSTALADORES' não existe em $REPO_INSTALADORES; publicado só no fork."
  fi
fi

trap - ERR
MIN=$(( ($(date +%s) - INICIO) / 60 ))
echo
echo "PRONTO em ${MIN} min. Instalador do Mac: $DMG_FINAL (build #$RUN_NUMBER)."
