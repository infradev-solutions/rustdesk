#!/usr/bin/env bash
# Aplica a configuração InfraDev Remote no código antes do build.
# Roda no CI logo depois do checkout (Windows, macOS, Linux, Android e iOS).
# Usa "sed -i.bak" porque funciona igual no sed do GNU e do macOS.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/infradev/branding.env"

CONFIG="$ROOT/libs/hbb_common/src/config.rs"

sed -i.bak \
  -e "s|^pub const RENDEZVOUS_SERVERS: &\[&str\] = &\[.*\];|pub const RENDEZVOUS_SERVERS: \&[\&str] = \&[\"${INFRADEV_HOST}\"];|" \
  -e "s|^pub const RS_PUB_KEY: &str = \".*\";|pub const RS_PUB_KEY: \&str = \"${INFRADEV_KEY}\";|" \
  "$CONFIG"
rm -f "$CONFIG.bak"

# Falha o build se a troca não aconteceu (por exemplo, se o código do RustDesk mudar).
grep -q "RENDEZVOUS_SERVERS: &\[&str\] = &\[\"${INFRADEV_HOST}\"\];" "$CONFIG" \
  || { echo "InfraDev: não consegui embutir o servidor em $CONFIG" >&2; exit 1; }
grep -qF "RS_PUB_KEY: &str = \"${INFRADEV_KEY}\";" "$CONFIG" \
  || { echo "InfraDev: não consegui embutir a chave em $CONFIG" >&2; exit 1; }

# Nome interno no Windows (pasta de instalação, atalhos, serviço, .exe, %AppData%).
# Nos outros sistemas continua "RustDesk" por enquanto.
replace_app_name() {
  OLD='pub static ref APP_NAME: RwLock<String> = RwLock::new("RustDesk".to_owned());' \
  NEW="pub static ref APP_NAME: RwLock<String> = RwLock::new(if cfg!(windows) { \"${INFRADEV_INTERNAL_NAME}\" } else { \"RustDesk\" }.to_owned());" \
    perl -0pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/' "$CONFIG"
  grep -qF "\"${INFRADEV_INTERNAL_NAME}\" } else" "$CONFIG" \
    || { echo "InfraDev: não consegui trocar o nome interno em $CONFIG" >&2; exit 1; }
}
replace_app_name

# Servidor de API (login e catálogo de endereços): sem isso o app usaria o admin.rustdesk.com.
COMMON="$ROOT/src/common.rs"
sed -i.bak \
  -e "s|^    \"https://admin.rustdesk.com\".to_owned()$|    \"${INFRADEV_API}\".to_owned()|" \
  "$COMMON"
rm -f "$COMMON.bak"
grep -qF "\"${INFRADEV_API}\".to_owned()" "$COMMON" \
  || { echo "InfraDev: não consegui embutir o servidor de API em $COMMON" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Marca visual: ícones, logos e nome mostrado ao usuário.
# ---------------------------------------------------------------------------

# Troca a primeira ocorrência de um texto exato; falha se o texto não existir.
replace_once() {
  local file="$ROOT/$1"
  grep -qF -- "$2" "$file" || { echo "InfraDev: texto não encontrado em $1: $2" >&2; exit 1; }
  OLD="$2" NEW="$3" perl -0pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/' "$file"
}

# Ícones e logos gerados por infradev/gerar-icones.py
cp -R "$ROOT/infradev/assets/." "$ROOT/"

# Textos traduzidos que citam "RustDesk" passam a mostrar o nome da InfraDev.
replace_once src/lang.rs 'if !crate::is_rustdesk() {' 'if true {'
replace_once src/lang.rs 'let app_name = crate::get_app_name();' "let app_name = \"${INFRADEV_APP_NAME}\".to_owned();"

# Android: nome do app, nome do serviço de acessibilidade e fundo do ícone
replace_once flutter/android/app/src/main/AndroidManifest.xml 'android:label="RustDesk"' "android:label=\"${INFRADEV_APP_NAME}\""
replace_once flutter/android/app/src/main/AndroidManifest.xml 'android:label="RustDesk Input"' "android:label=\"${INFRADEV_APP_NAME} Input\""
replace_once flutter/android/app/src/main/res/values/ic_launcher_background.xml '#ffffff' "${INFRADEV_ICON_BG}"
replace_once flutter/lib/mobile/pages/home_page.dart 'Text(bind.mainGetAppNameSync())' "Text('${INFRADEV_APP_NAME}')"
replace_once flutter/lib/main.dart ': bind.mainGetAppNameSync(),' ": '${INFRADEV_APP_NAME}',"

# Windows: descrição e nome do produto nas propriedades do .exe
replace_once flutter/windows/runner/Runner.rc '"FileDescription", "RustDesk Remote Desktop"' "\"FileDescription\", \"${INFRADEV_APP_NAME}\""
replace_once flutter/windows/runner/Runner.rc '"ProductName", "RustDesk"' "\"ProductName\", \"${INFRADEV_APP_NAME}\""

# Linux: nome no menu de aplicativos
replace_once res/rustdesk.desktop 'Name=RustDesk' "Name=${INFRADEV_APP_NAME}"

# Troca todas as ocorrências de um texto exato nos arquivos Dart; falha se não achar nenhuma.
replace_all_dart() {
  local files
  files=$(grep -rlF --include='*.dart' -- "$1" "$ROOT/flutter/lib" | grep -v '/web/' || true)
  [ -n "$files" ] || { echo "InfraDev: texto não encontrado no Flutter: $1" >&2; exit 1; }
  for f in $files; do
    OLD="$1" NEW="$2" perl -0pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/g' "$f"
  done
}

# Links do site e de download apontam para a InfraDev.
# O aviso de privacidade e a documentação técnica continuam apontando para o RustDesk.
replace_all_dart "https://rustdesk.com/download" "${INFRADEV_DOWNLOAD}"
replace_all_dart "'https://rustdesk.com'" "'${INFRADEV_SITE}'"
replace_all_dart "'https://rustdesk.com/'" "'${INFRADEV_SITE}'"
replace_all_dart "Text('rustdesk.com'" "Text('${INFRADEV_SITE_LABEL}'"

# Não procurar atualização do RustDesk oficial: ela trocaria o app por uma versão
# sem a marca e sem o servidor da InfraDev. Atualizações vêm deste fork.
# No lugar, o app compara o número do próprio build com o arquivo versao.txt da release
# "instaladores" e, se houver build mais novo, mostra o aviso com link para a página de download.
INFRADEV_BUILD="${GITHUB_RUN_NUMBER:-0}"
# Troca ".../releases/tag/X" por ".../releases/download/X". Sem "${var/\/a\//\/b\/}" de propósito:
# o bash 3.2 do macOS mantém as barras invertidas e o código Rust deixava de compilar no Mac e no iOS.
INFRADEV_VERSION_URL="${INFRADEV_DOWNLOAD%%/tag/*}/download/${INFRADEV_DOWNLOAD#*/tag/}/versao.txt"
case "$INFRADEV_VERSION_URL" in
  *\\*|*/tag/*|*/download//*) echo "InfraDev: URL do versao.txt inválida: $INFRADEV_VERSION_URL" >&2; exit 1 ;;
esac
replace_once src/common.rs 'pub fn check_software_update() {' 'pub fn check_software_update() {
    if true {
        std::thread::spawn(|| allow_err!(infradev_check_update()));
        return;
    }'
cat >> "$ROOT/src/common.rs" <<EOF_RS

fn infradev_check_update() -> ResultType<()> {
    let url = "${INFRADEV_VERSION_URL}";
    let client = crate::hbbs_http::create_http_client_with_url_strict(url)?;
    let response = client.get(url).timeout(std::time::Duration::from_secs(30)).send()?;
    if !response.status().is_success() {
        bail!("InfraDev: falha ao buscar versao.txt: {}", response.status());
    }
    let latest: u64 = response.text()?.trim().parse()?;
    if latest <= ${INFRADEV_BUILD} {
        return Ok(());
    }
    let download = "${INFRADEV_DOWNLOAD}".to_owned();
    #[cfg(feature = "flutter")]
    {
        let mut m = HashMap::new();
        m.insert("name", "check_software_update_finish");
        m.insert("url", &download);
        if let Ok(data) = serde_json::to_string(&m) {
            let _ = crate::flutter::push_global_event(crate::flutter::APP_TYPE_MAIN, data);
        }
    }
    *SOFTWARE_UPDATE_URL.lock().unwrap() = download;
    Ok(())
}
EOF_RS

# O aviso de versão nova abre a página de download (sem baixar e instalar sozinho,
# que exigiria atualizações assinadas) e aparece mesmo com o nome interno trocado.
replace_once flutter/lib/desktop/pages/desktop_home_page.dart "bind.mainUriPrefixSync().contains('rustdesk')) {" 'true) {'
replace_once flutter/lib/desktop/pages/desktop_home_page.dart 'final isToUpdate = (isWindows || isMacOS) && bind.mainIsInstalled();' 'final isToUpdate = false;'
replace_once flutter/lib/desktop/pages/desktop_home_page.dart '-tip")} (${bind.mainGetNewVersion()}).",' '-tip")}.",'

# Cores da InfraDev nos modos claro e escuro (definidas em branding.env).
replace_once flutter/lib/common.dart 'static const Color accent = Color(0xFF0071FF);' "static const Color accent = Color(0xFF${INFRADEV_COR_DESTAQUE});"
replace_once flutter/lib/common.dart 'static const Color accent50 = Color(0x770071FF);' "static const Color accent50 = Color(0x77${INFRADEV_COR_DESTAQUE});"
replace_once flutter/lib/common.dart 'static const Color accent80 = Color(0xAA0071FF);' "static const Color accent80 = Color(0xAA${INFRADEV_COR_DESTAQUE});"
replace_once flutter/lib/common.dart 'static const Color button = Color(0xFF2C8CFF);' "static const Color button = Color(0xFF${INFRADEV_COR_BOTAO});"
replace_once flutter/lib/common.dart 'static const Color idColor = Color(0xFF00B6F0);' "static const Color idColor = Color(0xFF${INFRADEV_COR_ID});"
replace_once flutter/lib/common.dart '    scaffoldBackgroundColor: Color(0xFF18191E),
    dialogBackgroundColor: Color(0xFF18191E),' "    scaffoldBackgroundColor: Color(0xFF${INFRADEV_FUNDO_ESCURO}),
    dialogBackgroundColor: Color(0xFF${INFRADEV_FUNDO_ESCURO}),"

# App "Suporte" (Windows): o mesmo instalador, com "suporte" no nome do arquivo, roda sem instalar
# e mostra só o ID e a senha para ser acessado (modo "só receber conexões").
replace_once libs/portable/src/main.rs 'exe.contains("-qs-") || exe.contains("-qs.exe")' 'exe.contains("suporte") || exe.contains("-qs-") || exe.contains("-qs.exe")'
replace_once src/core_main.rs 'exe.contains("-qs-") || exe.contains("-qs.exe")' 'exe.contains("suporte") || exe.contains("-qs-") || exe.contains("-qs.exe")'
replace_once src/core_main.rs '} else if arg == "--quick_support" {
                _is_quick_support = true;' '} else if arg == "--quick_support" {
                _is_quick_support = true;
                hbb_common::config::HARD_SETTINGS
                    .write()
                    .unwrap()
                    .insert("conn-type".to_owned(), "incoming".to_owned());'

echo "InfraDev: marca visual aplicada (${INFRADEV_APP_NAME})."

echo "InfraDev: servidor ${INFRADEV_HOST} e chave embutidos."
