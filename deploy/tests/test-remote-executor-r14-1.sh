#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TARGET_SCRIPT="${REPO_ROOT}/audit-r14.13/package/remote-deploy.sh"
INSTALL_SCRIPT="${REPO_ROOT}/audit-r14.13/package/install.sh"

bash -n "$TARGET_SCRIPT"
bash -n "$INSTALL_SCRIPT"
echo "PASS_R14_1_SYNTAX"

ROOT_TMP="$(mktemp -d)"
trap 'rm -rf "$ROOT_TMP"' EXIT

MOCK_BIN="${ROOT_TMP}/bin"
mkdir -p "$MOCK_BIN"

cat > "$MOCK_BIN/flock" <<'EOF'
#!/usr/bin/env bash
if [[ "${MOCK_FLOCK_BUSY:-0}" == "1" ]]; then exit 1; fi
exit 0
EOF
chmod +x "$MOCK_BIN/flock"

cat > "$MOCK_BIN/docker" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
STATE_DIR="${MOCK_STATE_DIR}"
if [[ "${1:-}" == "info" ]]; then exit 0; fi
if [[ "${1:-}" == "image" && "${2:-}" == "inspect" ]]; then
  img="${3:-}"
  if [[ "$img" == "territorios-web:t3" || "$img" == "territorios-export:e1" ]] || grep -qxF "$img" "${STATE_DIR}/images.txt" 2>/dev/null; then
    exit 0
  fi
  exit 1
fi
if [[ "${1:-}" == "inspect" ]]; then echo "healthy"; exit 0; fi
if [[ "${1:-}" == "compose" ]]; then
  shift
  while [[ $# -gt 0 && "$1" == -* ]]; do
    if [[ "$1" == "-f" ]]; then shift 2; else shift; fi
  done
  sub="${1:-}"; shift || true
  if [[ "$sub" == "build" ]]; then
    for svc in "$@"; do
      if [[ "$svc" == "web" ]]; then
        echo "territorios-web:$(awk -F= '/^WEB_TAG=/{print $2}' "${TERRITORIOS_BASE_DIR:-$PWD}/.env")" >> "${STATE_DIR}/images.txt"
      elif [[ "$svc" == "export" ]]; then
        echo "territorios-export:$(awk -F= '/^EXPORT_TAG=/{print $2}' "${TERRITORIOS_BASE_DIR:-$PWD}/.env")" >> "${STATE_DIR}/images.txt"
      fi
    done
    exit 0
  fi
fi
exit 0
EOF
chmod +x "$MOCK_BIN/docker"

cat > "$MOCK_BIN/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
out_file=""; write_fmt=""; url=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) out_file="$2"; shift 2 ;;
    -w) write_fmt="$2"; shift 2 ;;
    --max-time) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
if [[ "$url" == *"/api/export-png"* ]]; then
  if [[ -n "$out_file" ]]; then
    printf '\x89PNG\r\n\x1a\n' > "$out_file"
    dd if=/dev/zero bs=1024 count=12 >> "$out_file" 2>/dev/null
  fi
  printf '200|image/png'; exit 0
fi
if [[ -n "$write_fmt" ]]; then printf '200'; fi
exit 0
EOF
chmod +x "$MOCK_BIN/curl"

export PATH="${MOCK_BIN}:$PATH"
export TERRITORIOS_PUBLIC_URL="http://mock.local/territorios/"
export TERRITORIOS_WEB_HEALTH_URL="http://mock.local/web/healthz"
export TERRITORIOS_EXPORT_HEALTH_URL="http://mock.local/export/healthz"
export TERRITORIOS_EXPORT_PNG_URL="http://mock.local/api/export-png?type=sintese&territorio=bahia&modo=normal&theme=light"

setup_env() {
  local name="$1"
  local base="${ROOT_TMP}/env_${name}"
  local state="${ROOT_TMP}/state_${name}"
  mkdir -p "$base/web/dist" "$base/export" "$base/.staging-incoming" "$base/.deploy-history/contexts" "$state"
  touch "${state}/images.txt"
  cat > "$base/docker-compose.yml" <<'EOF'
services:
  web:
    image: territorios-web:${WEB_TAG}
  export:
    image: territorios-export:${EXPORT_TAG}
EOF
  printf 'WEB_TAG=t3\nEXPORT_TAG=e1\n' > "$base/.env"
  echo "v0-web" > "$base/web/dist/index.html"
  echo "FROM nginx" > "$base/web/Dockerfile"
  echo "server {}" > "$base/web/nginx.conf"
  for f in Dockerfile .dockerignore package.json package-lock.json server.js captureReports.mjs; do
    echo "v0-$f" > "$base/export/$f"
  done
  export TERRITORIOS_BASE_DIR="$base"
  export TERRITORIOS_STAGING_INCOMING_DIR="$base/.staging-incoming"
  export MOCK_STATE_DIR="$state"
}

make_incoming_staging() {
  local id="$1" tgt="$2"
  local sdir="${TERRITORIOS_STAGING_INCOMING_DIR}/${id}"
  mkdir -p "$sdir"
  if [[ "$tgt" == "web" || "$tgt" == "both" ]]; then
    mkdir -p "$sdir/web/dist"
    echo "${id}-web" > "$sdir/web/dist/index.html"
    echo "FROM nginx" > "$sdir/web/Dockerfile"
    echo "server {}" > "$sdir/web/nginx.conf"
  fi
  if [[ "$tgt" == "export" || "$tgt" == "both" ]]; then
    mkdir -p "$sdir/export"
    for f in Dockerfile .dockerignore package.json package-lock.json server.js captureReports.mjs; do
      echo "${id}-$f" > "$sdir/export/$f"
    done
  fi
}

# 1. Argumentos válidos: deploy web, export, both com --staging-id + rollback
setup_env "valid_ops"
ID_W="20261203-155000-001-deadbeef"
ID_E="20261203-155001-002-deadbeef"
ID_B="20261203-155002-003-deadbeef"
make_incoming_staging "$ID_W" "web"
"$TARGET_SCRIPT" deploy --target web --staging-id "$ID_W" >/dev/null
grep -q "${ID_W}-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html"
make_incoming_staging "$ID_E" "export"
"$TARGET_SCRIPT" deploy --target export --staging-id "$ID_E" >/dev/null
grep -q "${ID_E}-server.js" "${TERRITORIOS_BASE_DIR}/export/server.js"
make_incoming_staging "$ID_B" "both"
"$TARGET_SCRIPT" deploy --target both --staging-id "$ID_B" >/dev/null
grep -q "${ID_B}-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html"
"$TARGET_SCRIPT" rollback >/dev/null
grep -q "${ID_E}-server.js" "${TERRITORIOS_BASE_DIR}/export/server.js"
echo "PASS_R14_1_VALID_DEPLOY_AND_ROLLBACK_WITH_STAGING_ID"

# 2. Argumentos inválidos, comandos arbitrários e IDs inválidos
setup_env "invalid_args"
for bad_cmd in \
  "deploy --target web --staging-id 20261203-155000-001-deadbeef --evil" \
  "deploy --target web --staging-id 20261203-155000-001-deadbeef extra_arg" \
  "rollback --target web" \
  "rollback --staging-id 20261203-155000-001-deadbeef" \
  "deploy --target all --staging-id 20261203-155000-001-deadbeef" \
  "deploy --target web;id --staging-id 20261203-155000-001-deadbeef" \
  "deploy --target web --staging-id ../../etc" \
  "deploy --target web --staging-id bad/id" \
  "deploy --target web --staging-id 20261203-155000-001-zzzzzzzz" \
  "bash -c id"
do
  set +e
  # shellcheck disable=SC2086
  "$TARGET_SCRIPT" $bad_cmd >/dev/null 2>&1
  rc=$?
  set -e
  [[ $rc -ne 0 ]] || { echo "FAIL_ACCEPTED_BAD_CMD: $bad_cmd"; exit 1; }
done
echo "PASS_R14_1_INVALID_ARGS_IDS_AND_ARBITRARY_COMMANDS_REJECTED"

# 3. Modo estrito (EUID=0 / TERRITORIOS_FORCE_STRICT=1): ignora env maliciosas e rejeita --staging
LIB_SH="${ROOT_TMP}/strict_lib.sh"
sed '/^check_docker_access$/,$d' "$TARGET_SCRIPT" > "$LIB_SH"
OUT_STRICT="$(
  TERRITORIOS_FORCE_STRICT=1 \
  TERRITORIOS_BASE_DIR="/tmp/evil_base" \
  TERRITORIOS_STAGING_INCOMING_DIR="/tmp/evil_stg" \
  TERRITORIOS_PUBLIC_URL="http://evil.invalid/" \
  TERRITORIOS_WEB_HEALTH_URL="http://evil.invalid/w" \
  TERRITORIOS_EXPORT_HEALTH_URL="http://evil.invalid/e" \
  TERRITORIOS_EXPORT_PNG_URL="http://evil.invalid/p" \
  PATH="/tmp/evil_bin:$PATH" \
  bash -c '
    set -- rollback
    # Intercepta cd "$BASE_DIR" porque /opt/territorios pode não existir no host Windows de teste
    sed "s#^cd \"\$BASE_DIR\"\$#:#; s#^if \[\[ -L \"\$BASE_DIR\" || ! -d \"\$BASE_DIR\" \]\]; then\$#if false; then#; s#^if \[\[ -L \"\$HIST_DIR\" \]\] ||.*#if false; then#; s#^if \[\[ -L \"\$HIST_DIR\" || ! -d \"\$HIST_DIR\".*#if false; then#; s#^mkdir -p \"\$HIST_DIR\" \"\$CTX_HIST_DIR\"\$#:#; s#^if \[\[ ! -f \"\$COMPOSE_FILE\" \]\]; then\$#if false; then#; s#^if \[\[ ! -f \"\$ENV_FILE\" \]\]; then\$#if false; then#; s#^exec 9>\"\$LOCK_FILE\"\$#:#; s#^if ! flock -n 9; then\$#if false; then#" "'"$LIB_SH"'" > "'"${ROOT_TMP}/strict_eval.sh"'"
    source "'"${ROOT_TMP}/strict_eval.sh"'"
    trap - EXIT INT TERM HUP
    printf "STRICT=%s|BASE=%s|INCOMING=%s|PUB=%s|PATH=%s\n" "$STRICT_PRIVILEGED" "$BASE_DIR" "$STAGING_INCOMING_DIR" "$PUBLIC_URL" "$PATH"
  '
)"
[[ "$OUT_STRICT" == "STRICT=1|BASE=/opt/territorios|INCOMING=/opt/territorios/.staging-incoming|PUB=https://observatoriocti.secti.ba.gov.br/territorios/|PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" ]] || { echo "FAIL_STRICT_ENV: $OUT_STRICT"; exit 1; }

set +e
TERRITORIOS_FORCE_STRICT=1 "$TARGET_SCRIPT" deploy --target web --staging /tmp/evil >/dev/null 2>&1
rc_strict_stg=$?
set -e
[[ $rc_strict_stg -ne 0 ]] || exit 1
echo "PASS_R14_1_STRICT_MODE_IGNORES_MALICIOUS_ENV_AND_REJECTS_STAGING_FLAG"

# 4. Tentativa de substituir .env, docker-compose.yml, .deploy-history, .deploy.lock
setup_env "protected_files"
ORIG_ENV="$(cat "${TERRITORIOS_BASE_DIR}/.env")"
ORIG_COMPOSE="$(cat "${TERRITORIOS_BASE_DIR}/docker-compose.yml")"
for pfile in .env docker-compose.yml .deploy-history .deploy.lock; do
  ID_P="20261203-155010-001-deadbeef"
  rm -rf "${TERRITORIOS_STAGING_INCOMING_DIR:?}/${ID_P}"
  make_incoming_staging "$ID_P" "web"
  echo "PWNED" > "${TERRITORIOS_STAGING_INCOMING_DIR}/${ID_P}/${pfile}"
  set +e
  "$TARGET_SCRIPT" deploy --target web --staging-id "$ID_P" >/dev/null 2>&1
  rc=$?
  set -e
  [[ $rc -ne 0 ]] || { echo "FAIL_PROTECTED_FILE_ACCEPTED: $pfile"; exit 1; }
  [[ "$(cat "${TERRITORIOS_BASE_DIR}/.env")" == "$ORIG_ENV" ]]
  [[ "$(cat "${TERRITORIOS_BASE_DIR}/docker-compose.yml")" == "$ORIG_COMPOSE" ]]
done
echo "PASS_R14_1_PROTECTED_OPERATIONAL_FILES_REJECTED"

# 5. Arquivo especial (FIFO) no staging-incoming
setup_env "fifo_incoming"
ID_F="20261203-155020-001-deadbeef"
make_incoming_staging "$ID_F" "web"
mkfifo "${TERRITORIOS_STAGING_INCOMING_DIR}/${ID_F}/web/dist/evil.fifo"
set +e
"$TARGET_SCRIPT" deploy --target web --staging-id "$ID_F" >/dev/null 2>&1
rc=$?
set -e
[[ $rc -ne 0 ]] || exit 1
echo "PASS_R14_1_SPECIAL_FILE_REJECTED"

# 6. Concorrência: flock ocupado rejeita segunda execução
setup_env "flock_busy"
ID_L="20261203-155030-001-deadbeef"
make_incoming_staging "$ID_L" "web"
set +e
MOCK_FLOCK_BUSY=1 "$TARGET_SCRIPT" deploy --target web --staging-id "$ID_L" >/dev/null 2>&1
rc=$?
set -e
[[ $rc -ne 0 ]] || exit 1
echo "PASS_R14_1_CONCURRENT_LOCK_REJECTED"

# 7. Alteração concorrente no staging durante a cópia (detectada por manifesto pré vs pós-cópia)
setup_env "concurrent_mutate"
ID_M="20261203-155040-001-deadbeef"
make_incoming_staging "$ID_M" "web"
# Wrapper cp que altera um arquivo no staging exatamente durante a cópia
cat > "$MOCK_BIN/cp" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"/.claim."*"/web/nginx.conf"* ]]; then
  for arg in "$@"; do
    if [[ "$arg" == *"/.claim."*"/web/nginx.conf" ]]; then
      echo "MUTATED_CONCURRENTLY" > "$arg"
      break
    fi
  done
fi
exec /usr/bin/cp "$@"
EOF
chmod +x "$MOCK_BIN/cp"
set +e
"$TARGET_SCRIPT" deploy --target web --staging-id "$ID_M" >/dev/null 2>&1
rc=$?
set -e
rm -f "$MOCK_BIN/cp"
[[ $rc -ne 0 ]] || { echo "FAIL_CONCURRENT_MUTATION_NOT_DETECTED"; exit 1; }
grep -q "v0-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html"
echo "PASS_R14_1_CONCURRENT_STAGING_MUTATION_DETECTED"

# 8. Symlinks de caminho externo e escape (em MSYS2 Windows reporta pendente se symlink não nativo; validado no Linux WSL2)
setup_env "sym_escape"
mkdir -p "${ROOT_TMP}/outside_dir"
echo "OUTSIDE_SECRET" > "${ROOT_TMP}/outside_dir/secret.txt"
ID_S="20261203-155050-001-deadbeef"
make_incoming_staging "$ID_S" "web"
if MSYS=winsymlinks:nativestrict ln -s "${ROOT_TMP}/outside_dir/secret.txt" "${TERRITORIOS_STAGING_INCOMING_DIR}/${ID_S}/web/dist/escape.txt" 2>/dev/null && [[ -L "${TERRITORIOS_STAGING_INCOMING_DIR}/${ID_S}/web/dist/escape.txt" ]]; then
  set +e
  "$TARGET_SCRIPT" deploy --target web --staging-id "$ID_S" >/dev/null 2>&1
  rc=$?
  set -e
  [[ $rc -ne 0 ]] || exit 1
  echo "PASS_R14_1_SYMLINK_ESCAPE_REJECTED"
else
  echo "PENDENTE_R14_1_SYMLINK_ESCAPE_MSYS_WINDOWS (validado em Linux WSL2)"
fi

# ==============================================================================
# R14.1.1: Isolamento Laboratório vs Produção, Permissões/Proprietário e Ingestão
# ==============================================================================

# 9. Isolamento: configuração de laboratório apontando para /opt/territorios é rejeitada
LAB_BAD_PROD="${ROOT_TMP}/lab_bad_prod.conf"
printf 'LAB_BASE_DIR=/opt/territorios\n' > "$LAB_BAD_PROD"
set +e
TERRITORIOS_LAB_CONF="$LAB_BAD_PROD" "$TARGET_SCRIPT" rollback >/dev/null 2>&1
rc=$?
set -e
[[ $rc -ne 0 ]] || { echo "FAIL_R14_1_1_LAB_REDIRECT_PROD_ALLOWED"; exit 1; }
echo "PASS_R14_1_1_LAB_CANNOT_REDIRECT_TO_PROD"

# 10. Isolamento: chave não permitida ou symlink em TERRITORIOS_LAB_CONF é rejeitado
LAB_BAD_KEY="${ROOT_TMP}/lab_bad_key.conf"
printf 'LAB_BASE_DIR=%s\nPATH=/tmp/evil\n' "${ROOT_TMP}/x" > "$LAB_BAD_KEY"
set +e
TERRITORIOS_LAB_CONF="$LAB_BAD_KEY" "$TARGET_SCRIPT" rollback >/dev/null 2>&1
rc=$?
set -e
[[ $rc -ne 0 ]] || exit 1
echo "PASS_R14_1_1_LAB_CONF_REJECTS_UNLISTED_KEYS"

# 11. Isolamento: modo estrito (TERRITORIOS_FORCE_STRICT=1) ignora TERRITORIOS_LAB_CONF e TERRITORIOS_BASE_DIR
OUT_STRICT_LAB="$(
  TERRITORIOS_FORCE_STRICT=1 \
  TERRITORIOS_LAB_CONF="$LAB_BAD_KEY" \
  TERRITORIOS_BASE_DIR="${ROOT_TMP}/evil" \
  bash -c '
    set -- rollback
    sed "s#^cd \"\$BASE_DIR\"\$#:#; s#^if \[\[ -L \"\$BASE_DIR\" || ! -d \"\$BASE_DIR\" \]\]; then\$#if false; then#; s#^if \[\[ -L \"\$HIST_DIR\" \]\] ||.*#if false; then#; s#^if \[\[ -L \"\$HIST_DIR\" || ! -d \"\$HIST_DIR\".*#if false; then#; s#^mkdir -p \"\$HIST_DIR\" \"\$CTX_HIST_DIR\"\$#:#; s#^if \[\[ ! -f \"\$COMPOSE_FILE\" \]\]; then\$#if false; then#; s#^if \[\[ ! -f \"\$ENV_FILE\" \]\]; then\$#if false; then#; s#^exec 9>\"\$LOCK_FILE\"\$#:#; s#^if ! flock -n 9; then\$#if false; then#" "'"$LIB_SH"'" > "'"${ROOT_TMP}/strict_eval2.sh"'"
    source "'"${ROOT_TMP}/strict_eval2.sh"'"
    trap - EXIT INT TERM HUP
    printf "CTX=%s|BASE=%s\n" "$EXECUTION_CONTEXT" "$BASE_DIR"
  '
)"
[[ "$OUT_STRICT_LAB" == "CTX=production|BASE=/opt/territorios" ]] || { echo "FAIL_STRICT_LAB_ISOLATION: $OUT_STRICT_LAB"; exit 1; }
echo "PASS_R14_1_1_STRICT_PRIVILEGED_IGNORES_LAB_CONF_AND_ENV"

# 12. Isolamento: configuração de laboratório válida executa isolada
setup_env "lab_conf_ok"
LAB_OK="${ROOT_TMP}/lab_ok.conf"
printf 'LAB_BASE_DIR=%s\nLAB_STAGING_INCOMING_DIR=%s\nLAB_PUBLIC_URL=http://mock.local/territorios/\nLAB_WEB_HEALTH_URL=http://mock.local/web/healthz\nLAB_EXPORT_HEALTH_URL=http://mock.local/export/healthz\nLAB_EXPORT_PNG_URL=http://mock.local/api/export-png?type=sintese&territorio=bahia&modo=normal&theme=light\n' \
  "$TERRITORIOS_BASE_DIR" "$TERRITORIOS_STAGING_INCOMING_DIR" > "$LAB_OK"
ID_LAB="20261203-155900-001-deadbeef"
make_incoming_staging "$ID_LAB" "web"
(
  unset TERRITORIOS_BASE_DIR TERRITORIOS_STAGING_INCOMING_DIR TERRITORIOS_PUBLIC_URL TERRITORIOS_WEB_HEALTH_URL TERRITORIOS_EXPORT_HEALTH_URL TERRITORIOS_EXPORT_PNG_URL
  TERRITORIOS_LAB_CONF="$LAB_OK" "$TARGET_SCRIPT" deploy --target web --staging-id "$ID_LAB" >/dev/null
)
grep -q "${ID_LAB}-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html"
echo "PASS_R14_1_1_TRUSTED_LAB_CONF_ISOLATED_DEPLOY_OK"

# 13. Proprietário inválido em .staging-incoming rejeitado (TERRITORIOS_CHECK_STAGING_PERMS=1)
setup_env "bad_owner"
ID_OWN="20261203-155910-001-deadbeef"
make_incoming_staging "$ID_OWN" "web"
set +e
TERRITORIOS_CHECK_STAGING_PERMS=1 TERRITORIOS_EXPECTED_STAGING_OWNER=99999 "$TARGET_SCRIPT" deploy --target web --staging-id "$ID_OWN" >/dev/null 2>&1
rc=$?
set -e
[[ $rc -ne 0 ]] || { echo "FAIL_BAD_OWNER_ALLOWED"; exit 1; }
echo "PASS_R14_1_1_WRONG_STAGING_OWNER_REJECTED"

# 14. Ingestão protegida: arquivo especial/symlink injetado em corrida durante cp é capturado em INGEST_DIR antes do build
setup_env "ingest_race_sym"
ID_RS="20261203-155920-001-deadbeef"
make_incoming_staging "$ID_RS" "web"
cat > "$MOCK_BIN/cp" <<'EOF'
#!/usr/bin/env bash
/usr/bin/cp "$@"
# Simula artefato malicioso (FIFO) injetado no destino de ingestão durante a cópia concorrente
for a in "$@"; do last="$a"; done
if [[ "$last" == *"/.ingest."*"/web/dist/"* ]]; then
  mkfifo "${last}/raced.fifo"
fi
EOF
chmod +x "$MOCK_BIN/cp"
set +e
"$TARGET_SCRIPT" deploy --target web --staging-id "$ID_RS" >/dev/null 2>&1
rc=$?
set -e
rm -f "$MOCK_BIN/cp"
[[ $rc -ne 0 ]] || { echo "FAIL_INGEST_RACED_SYMLINK_ALLOWED"; exit 1; }
grep -q "v0-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html"
echo "PASS_R14_1_1_INGEST_DIR_BLOCKS_RACED_SYMLINK"

echo "ALL_R14_1_EXECUTOR_TESTS_COMPLETED"
echo "ALL_R14_1_1_EXECUTOR_TESTS_COMPLETED"
