#!/usr/bin/env bash
set -Eeuo pipefail

# Testes automatizados da politica ACL root-only do .env na copia de trabalho R14.14.
# Ambiente Linux descartavel, sem SSH, sem Docker e sem tocar audit-r14.13 original.

REPO_ROOT="/mnt/c/Users/gustavo.silva/TERRITORIOS_SECTI"
WORK_PKG="${REPO_ROOT}/audit-r14.14/audit-r14.13/package"
INSTALL_SH="${WORK_PKG}/install.sh"
REMOTE_SH="${WORK_PKG}/remote-deploy.sh"
LAB="/var/lib/territorios-r14-14-acl-test"

rm -rf "$LAB"
mkdir -p "$LAB"
cleanup() {
  rm -rf "$LAB"
}
trap cleanup EXIT

assert_env_root_only_no_acl() {
  local env_file="$1"
  local uid gid mode
  uid="$(stat -c '%u' "$env_file")"
  gid="$(stat -c '%g' "$env_file")"
  mode="$(stat -c '%a' "$env_file")"
  [[ "$uid" == "0" && "$gid" == "0" && "$mode" == "600" ]] || {
    echo "FAIL_STAT env=${env_file} uid=${uid} gid=${gid} mode=${mode}" >&2
    return 1
  }
  python3 - "$env_file" <<'PY'
import os, subprocess, sys
p = sys.argv[1]
acl_x = [k for k in os.listxattr(p, follow_symlinks=False) if k.startswith("system.posix_acl_")]
assert not acl_x, f"Residual posix ACL xattr: {acl_x}"
facl = subprocess.check_output(["getfacl", "-p", "--omit-header", "--numeric", p], text=True).splitlines()
entries = sorted(l.strip() for l in facl if l.strip() and not l.strip().startswith("#"))
assert entries == ["group::---", "other::---", "user::rw-"], f"Unexpected ACL entries: {entries}"
PY
}

setup_base_fixture() {
  local root="$1"
  rm -rf "$root"
  mkdir -p "${root}/base/web" "${root}/base/export" "${root}/dest" "${root}/sudoers.d" "${root}/backups"
  cat > "${root}/base/docker-compose.yml" <<'YAML'
name: territorios
services:
  web:
    image: territorios-web:${WEB_TAG}
  export:
    image: territorios-export:${EXPORT_TAG}
YAML
  printf 'WEB_TAG=t3\nEXPORT_TAG=e1\nTEST_SECRET=keep-me-intact\n' > "${root}/base/.env"
  echo '<h1>v1</h1>' > "${root}/base/web/index.html"
  echo 'ok' > "${root}/base/export/srv.js"
  chown -R 1000:1000 "${root}/base"
  chmod 0750 "${root}/base"
  chmod 0640 "${root}/base/.env"
  # Aplica ACL padrao herdada no diretorio e ACL nomeada no .env original
  setfacl -m d:u:nobody:rwx "${root}/base"
  setfacl -m u:nobody:r-- "${root}/base/.env"
}

load_remote_env_helpers() {
  local base="$1"
  local hist="$2"
  local extra_path="${3:-}"
  cat <<EOF
set -Eeuo pipefail
ENV_FILE="${base}/.env"
BASE_DIR="${base}"
HIST_DIR="${hist}"
TS="20261210-142000-000-deadbeef"
err() { printf '[ERR] %s\n' "\$*" >&2; }
warn() { printf '[WARN] %s\n' "\$*" >&2; }
log() { printf '[LOG] %s\n' "\$*"; }
read_env_var() {
  awk -F= -v k="\$1" '\$1 ~ "^[[:space:]]*" k "[[:space:]]*\$" { sub(/^[[:space:]]*/, "", \$2); print \$2; exit }' "\${2:-\$ENV_FILE}"
}
${extra_path}
eval "\$(sed -n '/^verify_env_root_only_policy()/,/^backup_env()/p' "${REMOTE_SH}" | sed '\$d')"
EOF
}

echo "=== 1. Verificacao sintatica (bash -n) ==="
bash -n "$INSTALL_SH" "$REMOTE_SH"
echo "PASS_SYNTAX_BOTH_SCRIPTS"

echo "=== 2. install.sh remove ACL nomeada e bloqueia heranca padrao sem perder backup ACL ==="
T1="${LAB}/t1_install"
setup_base_fixture "$T1"
TERRITORIOS_INSTALL_DEST_DIR="${T1}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${T1}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${T1}/base" \
TERRITORIOS_INSTALL_LAB_CONF="${T1}/no_lab" \
TERRITORIOS_INSTALL_BACKUP_ROOT="${T1}/backups" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "$INSTALL_SH" > "${T1}/install.log" 2>&1
assert_env_root_only_no_acl "${T1}/base/.env"
grep -qxF "WEB_TAG=t3" "${T1}/base/.env"
grep -qxF "EXPORT_TAG=e1" "${T1}/base/.env"
grep -qxF "TEST_SECRET=keep-me-intact" "${T1}/base/.env"
BK1="$(find "${T1}/backups" -maxdepth 1 -type d -name 'territorios-r14-13-backup-*' | head -n1)"
grep -q "user:nobody:r--" "${BK1}/acls.facl"
echo "PASS_INSTALL_STRIPPED_ACL_AND_PRESERVED_BACKUP"

echo "=== 3. install.sh aborta e reverte se setfacl falhar ==="
T2="${LAB}/t2_install_fail"
setup_base_fixture "$T2"
mkdir -p "${T2}/wrap_bin"
REAL_SETFACL="$(command -v setfacl)"
cat > "${T2}/wrap_bin/setfacl" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-b" ]]; then
  echo "[TEST_FAULT] setfacl -b blocked" >&2
  exit 1
fi
exec "$REAL_SETFACL" "\$@"
EOF
chmod +x "${T2}/wrap_bin/setfacl"
set +e
PATH="${T2}/wrap_bin:$PATH" \
TERRITORIOS_INSTALL_DEST_DIR="${T2}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${T2}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${T2}/base" \
TERRITORIOS_INSTALL_LAB_CONF="${T2}/no_lab" \
TERRITORIOS_INSTALL_BACKUP_ROOT="${T2}/backups" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "$INSTALL_SH" > "${T2}/install.log" 2>&1
rc_t2=$?
set -e
(( rc_t2 != 0 ))
! grep -q "INSTALL_OK" "${T2}/install.log"
[[ "$(stat -c '%u:%g %a' "${T2}/base/.env")" == "1000:1000 640" ]]
echo "PASS_INSTALL_SETFACL_FAILURE_ROLLED_BACK"

echo "=== 4. update_env_atomic() sob diretorio com ACL default herdada ==="
T3="${LAB}/t3_update"
mkdir -p "${T3}/base/.deploy-history"
printf 'WEB_TAG=t3\nEXPORT_TAG=e1\nTEST_SECRET=keep-me-intact\n' > "${T3}/base/.env"
chown 0:0 "${T3}/base/.env"
chmod 600 "${T3}/base/.env"
setfacl -m d:u:nobody:rwx "${T3}/base"
bash -c "$(load_remote_env_helpers "${T3}/base" "${T3}/base/.deploy-history")
update_env_atomic 'w-new-1' ''"
assert_env_root_only_no_acl "${T3}/base/.env"
grep -qxF "WEB_TAG=w-new-1" "${T3}/base/.env"
grep -qxF "EXPORT_TAG=e1" "${T3}/base/.env"
grep -qxF "TEST_SECRET=keep-me-intact" "${T3}/base/.env"
echo "PASS_UPDATE_ENV_ATOMIC_NO_INHERITED_ACL"

echo "=== 5. update_env_atomic() aborta em falha de setfacl preservando .env anterior ==="
mkdir -p "${T3}/wrap_bin"
cat > "${T3}/wrap_bin/setfacl" <<'EOF'
#!/usr/bin/env bash
echo "[TEST_FAULT] setfacl fail on tmp_env" >&2
exit 1
EOF
chmod +x "${T3}/wrap_bin/setfacl"
set +e
bash -c "$(load_remote_env_helpers "${T3}/base" "${T3}/base/.deploy-history" "export PATH=\"${T3}/wrap_bin:\$PATH\"")
update_env_atomic 'w-bad-should-not-apply' ''" > "${T3}/fail.log" 2>&1
rc_t3_fail=$?
set -e
(( rc_t3_fail != 0 ))
grep -qxF "WEB_TAG=w-new-1" "${T3}/base/.env"
grep -qxF "EXPORT_TAG=e1" "${T3}/base/.env"
[[ -z "$(find "${T3}/base" -maxdepth 1 -name '.env.tmp.*')" ]]
assert_env_root_only_no_acl "${T3}/base/.env"
echo "PASS_UPDATE_ENV_ATOMIC_SETFACL_FAIL_PRESERVED"

echo "=== 6. restore_env_from_backup() sob ACL default herdada ==="
cp -p "${T3}/base/.env" "${T3}/base/.deploy-history/env.bak.prev"
bash -c "$(load_remote_env_helpers "${T3}/base" "${T3}/base/.deploy-history")
update_env_atomic 'w-new-2' ''"
grep -qxF "WEB_TAG=w-new-2" "${T3}/base/.env"
bash -c "$(load_remote_env_helpers "${T3}/base" "${T3}/base/.deploy-history")
restore_env_from_backup '${T3}/base/.deploy-history/env.bak.prev' 'w-new-1' 'e1' 0"
assert_env_root_only_no_acl "${T3}/base/.env"
grep -qxF "WEB_TAG=w-new-1" "${T3}/base/.env"
grep -qxF "EXPORT_TAG=e1" "${T3}/base/.env"
echo "PASS_RESTORE_ENV_BACKUP_NO_INHERITED_ACL"

echo "=== 7. restore_env_from_backup() aborta em falha de setfacl mantendo .env anterior ==="
set +e
bash -c "$(load_remote_env_helpers "${T3}/base" "${T3}/base/.deploy-history" "export PATH=\"${T3}/wrap_bin:\$PATH\"")
restore_env_from_backup '${T3}/base/.deploy-history/env.bak.prev' 'w-new-1' 'e1' 0" > "${T3}/rest_fail.log" 2>&1
rc_rest_fail=$?
set -e
(( rc_rest_fail != 0 ))
[[ -z "$(find "${T3}/base" -maxdepth 1 -name '.env.restore.*')" ]]
assert_env_root_only_no_acl "${T3}/base/.env"
echo "PASS_RESTORE_ENV_SETFACL_FAIL_ABORTED"

echo "=== 8. restore_env_from_backup() rejeita tag divergente pre-mv e recupera via tmp_rec em falha pos-mv ==="
# 8a: tag divergente rejeitada antes de alterar .env ativo
set +e
bash -c "$(load_remote_env_helpers "${T3}/base" "${T3}/base/.deploy-history")
restore_env_from_backup '${T3}/base/.deploy-history/env.bak.prev' 'w-mismatched-tag' 'e1' 0" > "${T3}/rec_pre.log" 2>&1
rc_rec_pre=$?
set -e
(( rc_rec_pre != 0 ))
grep -q "Validação pré-substituição do backup do .env falhou" "${T3}/rec_pre.log"
assert_env_root_only_no_acl "${T3}/base/.env"
grep -qxF "WEB_TAG=w-new-1" "${T3}/base/.env"

# 8b: falha simulada na validacao pos-mv sobre ENV_FILE aciona recuperacao por tmp_rec pre-endurecido
T8B="${LAB}/t8b_post_mv_recover"
mkdir -p "${T8B}/base/.deploy-history"
printf 'WEB_TAG=w-curr-8b\nEXPORT_TAG=e1\nTEST_SECRET=keep-8b\n' > "${T8B}/base/.env"
chown 0:0 "${T8B}/base/.env" && chmod 600 "${T8B}/base/.env"
printf 'WEB_TAG=w-bak-8b\nEXPORT_TAG=e1\nTEST_SECRET=keep-8b\n' > "${T8B}/base/.deploy-history/env.bak.8b"
chown 0:0 "${T8B}/base/.deploy-history/env.bak.8b" && chmod 600 "${T8B}/base/.deploy-history/env.bak.8b"
setfacl -m d:u:nobody:rwx "${T8B}/base"

set +e
bash -c "$(load_remote_env_helpers "${T8B}/base" "${T8B}/base/.deploy-history")
ORIG_VERIFY=\"\$(declare -f verify_env_root_only_policy)\"
eval \"\${ORIG_VERIFY/verify_env_root_only_policy/_orig_verify_env_root_only_policy}\"
V_POST_FLAG='${T8B}/post_failed_once'
verify_env_root_only_policy() {
  if [[ \"\$1\" == \"\$ENV_FILE\" && ! -e \"\$V_POST_FLAG\" ]]; then
    : > \"\$V_POST_FLAG\"
    return 1
  fi
  _orig_verify_env_root_only_policy \"\$@\"
}
restore_env_from_backup '${T8B}/base/.deploy-history/env.bak.8b' 'w-bak-8b' 'e1' 0" > "${T8B}/rec_post.log" 2>&1
rc_rec=$?
set -e
(( rc_rec != 0 ))
grep -q "imediatamente anterior recuperado e verificado" "${T8B}/rec_post.log"
assert_env_root_only_no_acl "${T8B}/base/.env"
grep -qxF "WEB_TAG=w-curr-8b" "${T8B}/base/.env"
[[ -z "$(find "${T8B}/base" -maxdepth 1 -name '.env.recover.*' -o -name '.env.restore.*')" ]]
echo "PASS_RESTORE_ENV_TMP_REC_RECOVERY_NO_ACL"

echo "=== 9. restore_env_from_backup() falha controlada de setfacl -b durante tmp_rec mantem .env original ==="
T9="${LAB}/t9_tmp_rec_setfacl_fail"
mkdir -p "${T9}/base/.deploy-history" "${T9}/wrap_bin"
printf 'WEB_TAG=w-curr\nEXPORT_TAG=e1\nTEST_SECRET=fixture-val\n' > "${T9}/base/.env"
chown 0:0 "${T9}/base/.env"
chmod 600 "${T9}/base/.env"
printf 'WEB_TAG=w-bak\nEXPORT_TAG=e1\nTEST_SECRET=fixture-val\n' > "${T9}/base/.deploy-history/env.bak.prev"
chown 0:0 "${T9}/base/.deploy-history/env.bak.prev"
chmod 600 "${T9}/base/.deploy-history/env.bak.prev"
setfacl -m d:u:nobody:rwx "${T9}/base"

REAL_SETFACL_T9="$(command -v setfacl)"
cat > "${T9}/wrap_bin/setfacl" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "-b" && "\${2:-}" == *".env.recover."* ]]; then
  echo "[TEST_FAULT] setfacl -b falhou propositalmente em tmp_rec: \${2:-}" >&2
  exit 1
fi
exec "$REAL_SETFACL_T9" "\$@"
EOF
chmod +x "${T9}/wrap_bin/setfacl"

set +e
bash -c "$(load_remote_env_helpers "${T9}/base" "${T9}/base/.deploy-history" "export PATH=\"${T9}/wrap_bin:\$PATH\"")
restore_env_from_backup '${T9}/base/.deploy-history/env.bak.prev' 'w-bak' 'e1' 0" > "${T9}/t9.log" 2>&1
rc_t9=$?
set -e

echo "T9_EXIT_CODE=${rc_t9}"
(( rc_t9 != 0 ))
if grep -qE "imediatamente anterior recuperado e verificado|RESTORE_OK|RESTAURADO_OK" "${T9}/t9.log"; then
  echo "FAIL_T9_UNEXPECTED_SUCCESS_MSG" >&2
  cat "${T9}/t9.log" >&2
  exit 1
fi
grep -q "CRÍTICO: Falha ao preparar ou aplicar política root-only em" "${T9}/t9.log"
[[ -z "$(find "${T9}/base" -maxdepth 1 -name '.env.recover.*' -o -name '.env.restore.*')" ]]

pre_restore_bak="$(find "${T9}/base/.deploy-history" -maxdepth 1 -type f -name '.env.pre_restore.*' | head -n1)"
[[ -s "${T9}/base/.deploy-history/env.bak.prev" && -n "$pre_restore_bak" && -s "$pre_restore_bak" ]]
echo "T9_BACKUP_PRESERVED_ORIG=${T9}/base/.deploy-history/env.bak.prev ($(wc -c < "${T9}/base/.deploy-history/env.bak.prev") bytes)"
echo "T9_PRE_RESTORE_PRESERVED=${pre_restore_bak} ($(wc -c < "$pre_restore_bak") bytes)"
echo "--- T9 .env final stat & ACL ---"
stat -c 'uid=%u gid=%g mode=%a file=%n' "${T9}/base/.env"
getfacl -p "${T9}/base/.env"
echo "--- T9 .env final content (fixture) ---"
cat "${T9}/base/.env"
grep -qxF "WEB_TAG=w-curr" "${T9}/base/.env"
grep -qxF "EXPORT_TAG=e1" "${T9}/base/.env"
assert_env_root_only_no_acl "${T9}/base/.env"
echo "PASS_RESTORE_ENV_TMP_REC_SETFACL_FAILURE_PRESERVED_ORIGINAL_ENV"

echo "ALL_ENV_ACL_HARDENING_TESTS_PASSED"
