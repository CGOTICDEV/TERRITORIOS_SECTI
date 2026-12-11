#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TARGET_SCRIPT="${REPO_ROOT}/audit-r14.13/package/remote-deploy.sh"

bash -n "$TARGET_SCRIPT"
echo "PASS_R13_BASH_SYNTAX"

ROOT_TMP="$(mktemp -d)"
trap 'rm -rf "$ROOT_TMP"' EXIT

MOCK_BIN="${ROOT_TMP}/bin"
mkdir -p "$MOCK_BIN"

cat > "$MOCK_BIN/flock" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$MOCK_BIN/flock"

cat > "$MOCK_BIN/mv" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${MOCK_FAIL_MV_SUBSTR:-}" && "$*" == *"${MOCK_FAIL_MV_SUBSTR}"* ]]; then exit 1; fi
exec /usr/bin/mv "$@"
EOF
chmod +x "$MOCK_BIN/mv"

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
        echo "territorios-web:$(awk -F= '/^WEB_TAG=/{print $2}' "${TERRITORIOS_BASE_DIR}/.env")" >> "${STATE_DIR}/images.txt"
      elif [[ "$svc" == "export" ]]; then
        echo "territorios-export:$(awk -F= '/^EXPORT_TAG=/{print $2}' "${TERRITORIOS_BASE_DIR}/.env")" >> "${STATE_DIR}/images.txt"
      fi
    done
    exit 0
  fi
  if [[ "$sub" == "up" ]]; then
    up_num=1
    [[ -f "${STATE_DIR}/up.count" ]] && up_num=$(( $(cat "${STATE_DIR}/up.count") + 1 ))
    echo "$up_num" > "${STATE_DIR}/up.count"
    if [[ "${MOCK_SLEEP_ON_UP_CALL:-}" == "$up_num" ]]; then
      touch "${STATE_DIR}/in_up_${up_num}"
      sleep 3
    fi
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
  png_num=1
  [[ -f "${MOCK_STATE_DIR}/png.count" ]] && png_num=$(( $(cat "${MOCK_STATE_DIR}/png.count") + 1 ))
  echo "$png_num" > "${MOCK_STATE_DIR}/png.count"
  if [[ "${MOCK_FAIL_PNG_ON_CALL:-}" == "$png_num" ]]; then printf '500|text/plain'; exit 0; fi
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
  mkdir -p "$base/web/dist" "$base/export" "$base/.staging" "$base/.deploy-history/contexts" "$state"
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
  export MOCK_STATE_DIR="$state"
}

make_staging() {
  local id="$1" tgt="$2"
  local sdir="${TERRITORIOS_BASE_DIR}/.staging/${id}"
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
  echo "$sdir"
}

# R13-A08: Idempotent cleanup_staging_self -> ZERO false warnings!
setup_env "a08"
S="$(make_staging "v1" "web")"
OUT_A08="$("$TARGET_SCRIPT" deploy --target web --staging "$S" 2>&1)"
if printf '%s' "$OUT_A08" | grep -q "Limpeza de staging ignorada"; then
  echo "FAIL_R13_A08_FALSE_WARNING: $OUT_A08"
  exit 1
fi
[[ ! -d "$S" ]] || exit 1
echo "PASS_R13_A08_IDEMPOTENT_STAGING_CLEANUP_NO_FALSE_WARNING"

# R13-A01: Second SIGTERM during active recovery (rollback_on_error & recover_manual_rollback) cannot abort recovery!
setup_env "a01_auto"
S="$(make_staging "v1" "web")"
export MOCK_FAIL_PNG_ON_CALL=1 MOCK_SLEEP_ON_UP_CALL=2
"$TARGET_SCRIPT" deploy --target web --staging "$S" >/dev/null 2>&1 &
DPID=$!
for _ in $(seq 1 200); do [[ -f "${MOCK_STATE_DIR}/in_up_2" ]] && break; sleep 0.1; done
[[ -f "${MOCK_STATE_DIR}/in_up_2" ]] || { kill "$DPID" 2>/dev/null || true; exit 1; }
kill -TERM "$DPID"
set +e; wait "$DPID"; rc=$?; set -e
unset MOCK_FAIL_PNG_ON_CALL MOCK_SLEEP_ON_UP_CALL
[[ $rc -ne 0 ]] || exit 1
grep -q "v0-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html" || exit 1
[[ "$(awk -F= '/^WEB_TAG=/{print $2}' "${TERRITORIOS_BASE_DIR}/.env")" == "t3" ]] || exit 1
tail -n 1 "${TERRITORIOS_BASE_DIR}/.deploy-history/history.log" | grep -q "AUTO_ROLLBACK_SUCCESS" || exit 1
echo "PASS_R13_A01_SECOND_SIGNAL_BLOCKED_IN_AUTO_RECOVERY"

# R13-A01 (manual): Second SIGTERM during recover_manual_rollback cannot abort recovery!
setup_env "a01_man"
S="$(make_staging "v1" "web")"
"$TARGET_SCRIPT" deploy --target web --staging "$S" >/dev/null
W1="$(awk -F= '/^WEB_TAG=/{print $2}' "${TERRITORIOS_BASE_DIR}/.env")"
export MOCK_FAIL_PNG_ON_CALL=2 MOCK_SLEEP_ON_UP_CALL=3
"$TARGET_SCRIPT" rollback >/dev/null 2>&1 &
RPID=$!
for _ in $(seq 1 200); do [[ -f "${MOCK_STATE_DIR}/in_up_3" ]] && break; sleep 0.1; done
[[ -f "${MOCK_STATE_DIR}/in_up_3" ]] || { kill "$RPID" 2>/dev/null || true; exit 1; }
kill -TERM "$RPID"
set +e; wait "$RPID"; rc=$?; set -e
unset MOCK_FAIL_PNG_ON_CALL MOCK_SLEEP_ON_UP_CALL
[[ $rc -ne 0 && "$(awk -F= '/^WEB_TAG=/{print $2}' "${TERRITORIOS_BASE_DIR}/.env")" == "$W1" ]] || exit 1
grep -q "v1-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html" || exit 1
tail -n 1 "${TERRITORIOS_BASE_DIR}/.deploy-history/history.log" | grep -q "MANUAL_ROLLBACK_FAILED_RECOVERED" || exit 1
# R13-A09: Verify no orphan .env.pre_restore.* left after successful recovery!
! ls "${TERRITORIOS_BASE_DIR}/.deploy-history"/.env.pre_restore.* >/dev/null 2>&1 || { echo "FAIL_R13_A09_ORPHAN_PRE_RESTORE"; exit 1; }
echo "PASS_R13_A01_A09_SECOND_SIGNAL_MANUAL_RECOVERY_AND_NO_PRE_RESTORE_RESIDUE"

# R13-A02: Failure during append_stack_atomic (mv fails) -> restore_stack_snapshot keeps STACK_FILE coherent!
setup_env "a02"
S1="$(make_staging "v1" "web")"
"$TARGET_SCRIPT" deploy --target web --staging "$S1" >/dev/null
ORIG_STACK="$(cat "${TERRITORIOS_BASE_DIR}/.deploy-history/deploy_stack.log")"
S2="$(make_staging "v2" "web")"
export MOCK_FAIL_MV_SUBSTR="deploy_stack.log"
set +e; "$TARGET_SCRIPT" deploy --target web --staging "$S2" >/dev/null 2>&1; rc=$?; set -e
unset MOCK_FAIL_MV_SUBSTR
[[ $rc -ne 0 ]] || exit 1
[[ "$(cat "${TERRITORIOS_BASE_DIR}/.deploy-history/deploy_stack.log")" == "$ORIG_STACK" ]] || exit 1
grep -q "v1-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html" || exit 1
echo "PASS_R13_A02_STACK_COMMIT_FAILURE_KEEPS_STACK_COHERENT"

# R13-A03: Special file inside staging (FIFO) rejected by validate_staging_tree before any mutation!
setup_env "a03_fifo"
S="$(make_staging "v1" "web")"
if mkfifo "${S}/web/dist/bad.fifo" 2>/dev/null; then
  set +e; "$TARGET_SCRIPT" deploy --target web --staging "$S" >/dev/null 2>&1; rc=$?; set -e
  [[ $rc -ne 0 ]] || exit 1
  grep -q "v0-web" "${TERRITORIOS_BASE_DIR}/web/dist/index.html" || exit 1
  echo "PASS_R13_A03_STAGING_FIFO_REJECTED"
else
  echo "PENDENTE_R13_A03_MKFIFO_UNSUPPORTED"
fi

# R13-A05: STACK_FILE replaced by directory or FIFO -> rejected by validate_stack_file_target!
setup_env "a05_dir"
S="$(make_staging "v1" "web")"
mkdir -p "${TERRITORIOS_BASE_DIR}/.deploy-history/deploy_stack.log"
set +e; "$TARGET_SCRIPT" deploy --target web --staging "$S" >/dev/null 2>&1; rc=$?; set -e
[[ $rc -ne 0 ]] || exit 1
[[ -d "${TERRITORIOS_BASE_DIR}/.deploy-history/deploy_stack.log" ]] || exit 1
echo "PASS_R13_A05_STACK_DIR_REJECTED"

setup_env "a05_fifo"
if mkfifo "${TERRITORIOS_BASE_DIR}/.deploy-history/deploy_stack.log" 2>/dev/null; then
  S="$(make_staging "v1" "web")"
  set +e; "$TARGET_SCRIPT" deploy --target web --staging "$S" >/dev/null 2>&1; rc=$?; set -e
  [[ $rc -ne 0 ]] || exit 1
  echo "PASS_R13_A05_STACK_FIFO_REJECTED"
else
  echo "PENDENTE_R13_A05_MKFIFO_UNSUPPORTED"
fi

# ==============================================================================
# R13.1: Testes unitários exaustivos de R13-A05 em append, pop e restore
# (ausente, regular, diretório, symlink normal, symlink dangling, FIFO, falha mv, corrida)
# ==============================================================================
LIB_SH="${ROOT_TMP}/remote_lib.sh"
sed '/^check_docker_access$/,$d' "$TARGET_SCRIPT" > "$LIB_SH"

run_stack_unit() {
  local sub="$1"
  bash -c '
    set -euo pipefail
    export TERRITORIOS_BASE_DIR="'"${ROOT_TMP}/u_${sub}"'"
    mkdir -p "$TERRITORIOS_BASE_DIR/.deploy-history" "$TERRITORIOS_BASE_DIR/web" "$TERRITORIOS_BASE_DIR/export"
    touch "$TERRITORIOS_BASE_DIR/docker-compose.yml" "$TERRITORIOS_BASE_DIR/.env"
    set -- rollback
    source "'"$LIB_SH"'"
    trap - EXIT INT TERM HUP
    HIST_DIR="$TERRITORIOS_BASE_DIR/.deploy-history"
    STACK_FILE="$HIST_DIR/deploy_stack.log"
    '"$2"'
  '
}

# 1. Destino ausente (append cria arquivo regular e valida pós-substituição)
run_stack_unit "missing" '
  rec="20261203-120000-000-deadbeef|web|t0|t1|e0|e1"
  append_stack_atomic "$rec"
  [[ ! -L "$STACK_FILE" && -f "$STACK_FILE" ]]
  [[ "$(cat "$STACK_FILE")" == "$rec" ]]
'
echo "PASS_R13_1_A05_APPEND_MISSING_DEST"

# 2. Arquivo regular: append, pop e restore funcionam e validam conteúdo
run_stack_unit "regular" '
  rec1="20261203-120001-000-deadbeef|web|t0|t1|e0|e1"
  rec2="20261203-120002-000-deadbeef|web|t1|t2|e0|e1"
  append_stack_atomic "$rec1"
  append_stack_atomic "$rec2"
  [[ "$(wc -l < "$STACK_FILE" | tr -d "[:space:]")" == "2" ]]
  cp -p "$STACK_FILE" "$HIST_DIR/bak_two"
  pop_stack_atomic
  [[ "$(cat "$STACK_FILE")" == "$rec1" ]]
  restore_stack_atomic "$HIST_DIR/bak_two"
  cmp -s "$HIST_DIR/bak_two" "$STACK_FILE"
'
echo "PASS_R13_1_A05_APPEND_POP_RESTORE_REGULAR"

# 3. Diretório no destino -> rejeitado em append, pop e restore (nunca move para dentro)
run_stack_unit "dir" '
  mkdir -p "$STACK_FILE"
  printf "20261203-120001-000-deadbeef|web|t0|t1|e0|e1\n" > "$HIST_DIR/bak"
  ! append_stack_atomic "20261203-120002-000-deadbeef|web|t1|t2|e0|e1" 2>/dev/null
  ! pop_stack_atomic 2>/dev/null
  ! restore_stack_atomic "$HIST_DIR/bak" 2>/dev/null
  [[ -d "$STACK_FILE" && -z "$(ls -A "$STACK_FILE")" ]]
'
echo "PASS_R13_1_A05_DIR_REJECTED_ALL_OPS"

# 4. Symlink normal -> rejeitado em append, pop e restore (alvo intacto)
if run_stack_unit "symlink_normal" '
  printf "TARGET_INTACT\n" > "$HIST_DIR/real_target"
  if MSYS=winsymlinks:nativestrict ln -s "$HIST_DIR/real_target" "$STACK_FILE" 2>/dev/null && [[ -L "$STACK_FILE" ]]; then
    printf "20261203-120001-000-deadbeef|web|t0|t1|e0|e1\n" > "$HIST_DIR/bak"
    ! append_stack_atomic "20261203-120002-000-deadbeef|web|t1|t2|e0|e1" 2>/dev/null
    ! pop_stack_atomic 2>/dev/null
    ! restore_stack_atomic "$HIST_DIR/bak" 2>/dev/null
    [[ "$(cat "$HIST_DIR/real_target")" == "TARGET_INTACT" ]]
    exit 0
  fi
  exit 42
'; then
  echo "PASS_R13_1_A05_SYMLINK_NORMAL_REJECTED_ALL_OPS"
else
  rc_symn=$?
  if [[ $rc_symn -eq 42 ]]; then
    echo "PENDENTE_R13_1_A05_NORMAL_SYMLINK_MSYS_WINDOWS (validado em Linux WSL2)"
  else
    exit $rc_symn
  fi
fi

# 5. Symlink dangling -> rejeitado em append, pop e restore
if run_stack_unit "symlink_dangling" '
  touch "$HIST_DIR/temp_target"
  if MSYS=winsymlinks:nativestrict ln -s "$HIST_DIR/temp_target" "$STACK_FILE" 2>/dev/null; then
    rm -f "$HIST_DIR/temp_target"
    printf "20261203-120001-000-deadbeef|web|t0|t1|e0|e1\n" > "$HIST_DIR/bak"
    ! append_stack_atomic "20261203-120002-000-deadbeef|web|t1|t2|e0|e1" 2>/dev/null
    ! pop_stack_atomic 2>/dev/null
    ! restore_stack_atomic "$HIST_DIR/bak" 2>/dev/null
    [[ -L "$STACK_FILE" ]]
    exit 0
  fi
  exit 42
'; then
  echo "PASS_R13_1_A05_SYMLINK_DANGLING_REJECTED_ALL_OPS"
else
  rc_sym=$?
  if [[ $rc_sym -eq 42 ]]; then
    echo "PENDENTE_R13_1_A05_DANGLING_SYMLINK_MSYS_WINDOWS (validado em Linux WSL2)"
  else
    exit $rc_sym
  fi
fi

# 6. FIFO -> rejeitado em append, pop e restore
run_stack_unit "fifo" '
  mkfifo "$STACK_FILE"
  printf "20261203-120001-000-deadbeef|web|t0|t1|e0|e1\n" > "$HIST_DIR/bak"
  ! append_stack_atomic "20261203-120002-000-deadbeef|web|t1|t2|e0|e1" 2>/dev/null
  ! pop_stack_atomic 2>/dev/null
  ! restore_stack_atomic "$HIST_DIR/bak" 2>/dev/null
  [[ -p "$STACK_FILE" ]]
'
echo "PASS_R13_1_A05_FIFO_REJECTED_ALL_OPS"

# 7. Falha de substituição (mv falha) -> preserva conteúdo anterior em append, pop e restore
run_stack_unit "mv_fail" '
  rec1="20261203-120001-000-deadbeef|web|t0|t1|e0|e1"
  rec2="20261203-120002-000-deadbeef|web|t1|t2|e0|e1"
  printf "%s\n%s\n" "$rec1" "$rec2" > "$STACK_FILE"
  cp -p "$STACK_FILE" "$HIST_DIR/orig"
  printf "%s\n" "$rec1" > "$HIST_DIR/bak_one"
  export MOCK_FAIL_MV_SUBSTR="deploy_stack.log"
  ! append_stack_atomic "20261203-120003-000-deadbeef|web|t2|t3|e0|e1" 2>/dev/null
  cmp -s "$HIST_DIR/orig" "$STACK_FILE"
  ! pop_stack_atomic 2>/dev/null
  cmp -s "$HIST_DIR/orig" "$STACK_FILE"
  ! restore_stack_atomic "$HIST_DIR/bak_one" 2>/dev/null
  cmp -s "$HIST_DIR/orig" "$STACK_FILE"
  unset MOCK_FAIL_MV_SUBSTR
'
echo "PASS_R13_1_A05_MV_FAILURE_PRESERVES_CONTENT_ALL_OPS"

# 8. Corrida de criação de diretório no destino antes do mv -fT -> rejeitado em append, pop e restore
run_stack_unit "race_dir" '
  rec1="20261203-120001-000-deadbeef|web|t0|t1|e0|e1"
  rec2="20261203-120002-000-deadbeef|web|t1|t2|e0|e1"
  printf "%s\n%s\n" "$rec1" "$rec2" > "$STACK_FILE"
  printf "%s\n" "$rec1" > "$HIST_DIR/bak_one"
  mv() {
    if [[ "${1:-}" == "-fT" ]]; then
      rm -f "$STACK_FILE" && mkdir -p "$STACK_FILE"
    fi
    command mv "$@"
  }
  ! append_stack_atomic "20261203-120003-000-deadbeef|web|t2|t3|e0|e1" 2>/dev/null
  [[ -d "$STACK_FILE" && -z "$(ls -A "$STACK_FILE")" ]]
  rm -rf "$STACK_FILE" && printf "%s\n%s\n" "$rec1" "$rec2" > "$STACK_FILE"
  ! pop_stack_atomic 2>/dev/null
  [[ -d "$STACK_FILE" && -z "$(ls -A "$STACK_FILE")" ]]
  rm -rf "$STACK_FILE" && printf "%s\n%s\n" "$rec1" "$rec2" > "$STACK_FILE"
  ! restore_stack_atomic "$HIST_DIR/bak_one" 2>/dev/null
  [[ -d "$STACK_FILE" && -z "$(ls -A "$STACK_FILE")" ]]
  unset -f mv
'
echo "PASS_R13_1_A05_RACE_DIR_CREATION_REJECTED_ALL_OPS"

# 9. Symlinks com espaços em nomes e destinos (validate_staging_tree com 2 args + build_tree_manifest)
if run_stack_unit "sym_spaces" '
  mkdir -p "$TERRITORIOS_BASE_DIR/stg/web/dist"
  echo "ok" > "$TERRITORIOS_BASE_DIR/stg/web/dist/file with spaces.txt"
  if MSYS=winsymlinks:nativestrict ln -s "file with spaces.txt" "$TERRITORIOS_BASE_DIR/stg/web/dist/link with spaces" 2>/dev/null && [[ -L "$TERRITORIOS_BASE_DIR/stg/web/dist/link with spaces" ]]; then
    validate_staging_tree "$TERRITORIOS_BASE_DIR/stg/web" "web"
    mfile="$HIST_DIR/manifest.bin"
    build_tree_manifest "$TERRITORIOS_BASE_DIR/stg/web" 0 > "$mfile"
    [[ -s "$mfile" ]]
    exit 0
  fi
  exit 42
'; then
  echo "PASS_R13_2_SYMLINK_SPACES_VALIDATED_AND_MANIFEST"
else
  rc_sp=$?
  if [[ $rc_sp -eq 42 ]]; then
    echo "PENDENTE_R13_2_SYMLINK_SPACES_MSYS_WINDOWS (validado em Linux WSL2)"
  else
    exit $rc_sp
  fi
fi

echo "ALL_R13_2_BASH_TESTS_COMPLETED"
