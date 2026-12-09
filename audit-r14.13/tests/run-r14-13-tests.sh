#!/usr/bin/env bash
set -Eeuo pipefail

REPO_ROOT="/mnt/c/Users/gustavo.silva/TERRITORIOS_SECTI"
PKG_DIR="${REPO_ROOT}/audit-r14.13/package"
TAR_PKG="${REPO_ROOT}/audit-r14.13/territorios-r14-13-install-pkg.tar.gz"
HASH_FILE="${REPO_ROOT}/audit-r14.13/COMPONENT_HASHES.sha256"
LAB_ROOT="/var/lib/territorios-r14-13-lab"

rm -rf "$LAB_ROOT"
mkdir -p "$LAB_ROOT"
cleanup() {
  umount "${LAB_ROOT}/c_enospc/mnt" 2>/dev/null || true
  rm -rf "$LAB_ROOT"
}
trap cleanup EXIT

build_rich_tree() {
  local root="$1"
  rm -rf "$root"
  mkdir -p "${root}/base/web/assets" "${root}/base/export/sub" "${root}/dest" "${root}/sudoers.d" "${root}/backups"
  cat > "${root}/base/docker-compose.yml" <<'YAML'
name: territorios
services:
  web:
    image: territorios-web:1
  export:
    image: territorios-export:1
YAML
  printf 'WEB_TAG=t3\nEXPORT_TAG=e1\n' > "${root}/base/.env"
  printf '<html>original-v1</html>\n' > "${root}/base/web/index.html"
  printf 'body{color:#111;}\n' > "${root}/base/web/assets/app.css"
  touch "${root}/base/web/.hidden_empty"
  printf 'hello world\n' > "${root}/base/web/file with spaces.txt"
  printf 'export-server-original\n' > "${root}/base/export/server.js"
  printf 'helper\n' > "${root}/base/export/sub/helper.txt"
  ln -s "index.html" "${root}/base/web/current.html"
  touch -d "2025-07-01 12:00:00 UTC" "${root}/base/web/index.html"

  chown -R 1000:1000 "${root}/base/web"
  chown -R 1001:1001 "${root}/base/export"
  chown 1000:1000 "${root}/base" "${root}/base/docker-compose.yml" "${root}/base/.env"
  chmod 0750 "${root}/base" "${root}/base/web"
  chmod 0640 "${root}/base/.env"
  chmod 0664 "${root}/base/docker-compose.yml"
  chmod 1775 "${root}/base/export/sub"
  chmod 0755 "${root}/base/export/server.js"
  setfacl -m u:nobody:r-- "${root}/base/web/index.html"
  setfacl -m d:u:nobody:rx "${root}/base/export/sub"
  python3 - "${root}/base/web/index.html" <<'PY'
import os, sys
os.setxattr(sys.argv[1], b"user.r14_13", b"orig-xattr")
PY

  printf '#!/usr/bin/env bash\necho old-exec\n' > "${root}/dest/remote-deploy.sh"
  chmod 0755 "${root}/dest/remote-deploy.sh"
  printf 'secti-gustavo ALL=(root) NOPASSWD: /bin/true\n' > "${root}/sudoers.d/territorios-deploy"
  chmod 0440 "${root}/sudoers.d/territorios-deploy"
}

snapshot_tree() {
  local base="$1"
  local out_json="$2"
  python3 - "$base" "$out_json" <<'PY'
import base64, hashlib, json, os, stat, subprocess, sys

base, out_json = sys.argv[1:3]
def get_xattrs(p):
    out = {}
    for k in os.listxattr(p, follow_symlinks=False):
        if k in ("system.posix_acl_access", "system.posix_acl_default"):
            continue
        out[base64.b64encode(k.encode()).decode()] = base64.b64encode(os.getxattr(p, k, follow_symlinks=False)).decode()
    return dict(sorted(out.items()))

def sha256_f(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        while True:
            b = f.read(65536)
            if not b: break
            h.update(b)
    return h.hexdigest()

items = []
for root, dirs, files in os.walk(base, topdown=True, followlinks=False):
    dirs.sort()
    files.sort()
    for name in dirs + files:
        full = os.path.join(root, name)
        rel = os.path.relpath(full, base)
        st = os.lstat(full)
        t = "l" if stat.S_ISLNK(st.st_mode) else ("d" if stat.S_ISDIR(st.st_mode) else "f")
        rec = {
            "rel": rel, "t": t, "uid": st.st_uid, "gid": st.st_gid,
            "mode": oct(stat.S_IMODE(st.st_mode)), "xattrs": get_xattrs(full),
        }
        if t == "f":
            rec["sha256"] = sha256_f(full)
        elif t == "l":
            rec["link"] = os.readlink(full)
        items.append(rec)

st_b = os.lstat(base)
facl_raw = subprocess.check_output(["getfacl", "-R", "-p", "."], cwd=base, text=True)
doc = {
    "base": {"uid": st_b.st_uid, "gid": st_b.st_gid, "mode": oct(stat.S_IMODE(st_b.st_mode)), "xattrs": get_xattrs(base)},
    "items": sorted(items, key=lambda x: x["rel"]),
    "facl_lines": sorted(l for l in facl_raw.splitlines() if l and not l.startswith("# flags:")),
}
with open(out_json, "w", encoding="utf-8") as fh:
    json.dump(doc, fh, indent=2, sort_keys=True)
PY
}

REAL_CHOWN="$(command -v chown)"

echo "=== T13: Verificando permissoes POSIX seguras do pacote TAR ==="
python3 - "$TAR_PKG" "$HASH_FILE" <<'PY'
import os, pathlib, sys, tarfile

tar_path, hash_file = sys.argv[1:3]
expected_modes = {
    ".": 0o755,
    "./install.sh": 0o755,
    "./restore.sh": 0o755,
    "./restore-lib.sh": 0o755,
    "./remote-deploy.sh": 0o755,
    "./uninstall.sh": 0o755,
    "./territorios-deploy.sudoers": 0o440,
    "./docker-compose.yml": 0o644,
    "./VALIDATION_CHECKLIST.md": 0o644,
    "./REVERSION_PLAN.md": 0o644,
}
seen = {}
with tarfile.open(tar_path, "r:gz") as tf:
    for m in tf:
        assert not m.name.startswith("/") and not os.path.isabs(m.name), f"Abs path: {m.name}"
        assert ".." not in pathlib.PurePosixPath(m.name).parts, f"Traversal: {m.name}"
        assert not (m.issym() or m.islnk()), f"Link in pkg: {m.name}"
        assert (m.mode & 0o022) == 0, f"Excessive write mode on {m.name}: {oct(m.mode)}"
        assert m.uid == 0 and m.gid == 0, f"Non-root owner in TAR on {m.name}: {m.uid}:{m.gid}"
        seen[m.name] = m.mode & 0o777
assert seen == expected_modes, f"TAR modes mismatch: got={seen}"
print("PASS_T13_TAR_MODES_STRICT_POSIX")
PY

echo "=== T3 & T14: Restauracao integral de conteudo e metadados ==="
T3="${LAB_ROOT}/t3_full_restore"
build_rich_tree "$T3"
snapshot_tree "${T3}/base" "${T3}/before.json"
TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" \
TERRITORIOS_INSTALL_LAB_CONF="${T3}/no_lab" \
TERRITORIOS_INSTALL_BACKUP_ROOT="${T3}/backups" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/install.sh" > "${T3}/install.log" 2>&1
BK3="$(find "${T3}/backups" -maxdepth 1 -type d -name 'territorios-r14-13-backup-*' | head -n1)"

# Corrompe conteudos, apaga arquivo e muda permissoes
printf 'CORRUPTED_HTML' > "${T3}/base/web/index.html"
printf 'CORRUPTED_COMPOSE' > "${T3}/base/docker-compose.yml"
printf 'CORRUPTED_ENV' > "${T3}/base/.env"
rm -f "${T3}/base/export/server.js"
chown -R 0:0 "${T3}/base"

TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "$BK3" > "${T3}/restore.log" 2>&1
snapshot_tree "${T3}/base" "${T3}/after.json"
diff -u "${T3}/before.json" "${T3}/after.json"
grep -qxF "secti-gustavo ALL=(root) NOPASSWD: /bin/true" "${T3}/sudoers.d/territorios-deploy"
grep -qxF "echo old-exec" "${T3}/dest/remote-deploy.sh"
[[ ! -e "${T3}/base/.deploy-history" ]]
echo "PASS_T3_AND_T14_FULL_CONTENT_AND_METADATA_RESTORED"

echo "=== T1: Sinais SIGINT, SIGTERM, SIGHUP em etapas criticas ==="
for sig_spec in "INT:130:2" "TERM:143:4" "HUP:129:6"; do
  IFS=':' read -r sig_name expected_rc step_n <<< "$sig_spec"
  TSIG="${LAB_ROOT}/t1_sig_${sig_name}"
  build_rich_tree "$TSIG"
  snapshot_tree "${TSIG}/base" "${TSIG}/before.json"
  mkdir -p "${TSIG}/wrap_bin"
  echo "0" > "${TSIG}/cnt"
  cat > "${TSIG}/wrap_bin/chown" <<EOF
#!/usr/bin/env bash
c=\$(cat "${TSIG}/cnt"); c=\$((c+1)); echo "\$c" > "${TSIG}/cnt"
if (( c == ${step_n} )); then
  kill -${sig_name} \$PPID
  sleep 1
  exit 1
fi
exec "$REAL_CHOWN" "\$@"
EOF
  chmod +x "${TSIG}/wrap_bin/chown"
  set +e
  PATH="${TSIG}/wrap_bin:$PATH" \
  TERRITORIOS_INSTALL_DEST_DIR="${TSIG}/dest" \
  TERRITORIOS_INSTALL_SUDOERS_FILE="${TSIG}/sudoers.d/territorios-deploy" \
  TERRITORIOS_INSTALL_BASE_DIR="${TSIG}/base" \
  TERRITORIOS_INSTALL_LAB_CONF="${TSIG}/no_lab" \
  TERRITORIOS_INSTALL_BACKUP_ROOT="${TSIG}/backups" \
  TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
    bash "${PKG_DIR}/install.sh" > "${TSIG}/inst.log" 2>&1
  rc_s=$?
  set -e
  (( rc_s == expected_rc )) || { echo "FAIL_T1_${sig_name}_RC=$rc_s"; cat "${TSIG}/inst.log"; exit 1; }
  snapshot_tree "${TSIG}/base" "${TSIG}/after.json"
  diff -u "${TSIG}/before.json" "${TSIG}/after.json"
  BK_S="$(find "${TSIG}/backups" -maxdepth 1 -type d -name 'territorios-r14-13-backup-*' | head -n1)"
  grep -q "SIGNAL=${sig_name}" "${BK_S}/install-state.log"
  grep -q "RESTORE_SUCCEEDED orig_rc=${expected_rc}" "${BK_S}/install-state.log"
  echo "PASS_T1_SIG${sig_name}_RC_${rc_s}_AUTO_RESTORED"
done

echo "=== T2: Simulacao SIGKILL e recuperacao administrativa posterior ==="
TK="${LAB_ROOT}/t2_sigkill"
build_rich_tree "$TK"
snapshot_tree "${TK}/base" "${TK}/before.json"
mkdir -p "${TK}/wrap_bin"
echo "0" > "${TK}/cnt"
cat > "${TK}/wrap_bin/chown" <<EOF
#!/usr/bin/env bash
c=\$(cat "${TK}/cnt"); c=\$((c+1)); echo "\$c" > "${TK}/cnt"
if (( c == 5 )); then
  kill -KILL \$PPID
  sleep 1
fi
exec "$REAL_CHOWN" "\$@"
EOF
chmod +x "${TK}/wrap_bin/chown"
set +e
PATH="${TK}/wrap_bin:$PATH" \
TERRITORIOS_INSTALL_DEST_DIR="${TK}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${TK}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${TK}/base" \
TERRITORIOS_INSTALL_LAB_CONF="${TK}/no_lab" \
TERRITORIOS_INSTALL_BACKUP_ROOT="${TK}/backups" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/install.sh" > "${TK}/inst.log" 2>&1
rc_k=$?
set -e
(( rc_k != 0 ))
[[ "$(stat -c '%u' "${TK}/base")" == "0" ]]
BK_K="$(find "${TK}/backups" -maxdepth 1 -type d -name 'territorios-r14-13-backup-*' | head -n1)"
TERRITORIOS_INSTALL_DEST_DIR="${TK}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${TK}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${TK}/base" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "$BK_K" > "${TK}/restore.log" 2>&1
snapshot_tree "${TK}/base" "${TK}/after.json"
diff -u "${TK}/before.json" "${TK}/after.json"
echo "PASS_T2_SIGKILL_RECOVERED_BY_RESTORE_SH"

echo "=== T4 & T5: Falha DURANTE a restauracao + segunda tentativa ==="
T4="${LAB_ROOT}/t4_double_fail"
build_rich_tree "$T4"
snapshot_tree "${T4}/base" "${T4}/before.json"
mkdir -p "${T4}/wrap_bin"
echo "0" > "${T4}/cnt"
cat > "${T4}/wrap_bin/chown" <<EOF
#!/usr/bin/env bash
c=\$(cat "${T4}/cnt"); c=\$((c+1)); echo "\$c" > "${T4}/cnt"
if (( c == 3 )); then exit 1; fi
exec "$REAL_CHOWN" "\$@"
EOF
cat > "${T4}/wrap_bin/setfacl" <<'EOF'
#!/usr/bin/env bash
echo "[TEST_FAULT] setfacl failed during restore" >&2
exit 1
EOF
chmod +x "${T4}/wrap_bin/chown" "${T4}/wrap_bin/setfacl"
set +e
PATH="${T4}/wrap_bin:$PATH" \
TERRITORIOS_INSTALL_DEST_DIR="${T4}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${T4}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${T4}/base" \
TERRITORIOS_INSTALL_LAB_CONF="${T4}/no_lab" \
TERRITORIOS_INSTALL_BACKUP_ROOT="${T4}/backups" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/install.sh" > "${T4}/inst.log" 2>&1
rc_4=$?
set -e
(( rc_4 != 0 ))
! grep -q "RESTORE_OK" "${T4}/inst.log"
BK4="$(find "${T4}/backups" -maxdepth 1 -type d -name 'territorios-r14-13-backup-*' | head -n1)"
[[ -f "${BK4}/BACKUP_COMPLETE" ]]
# Segunda tentativa com ambiente normal:
TERRITORIOS_INSTALL_DEST_DIR="${T4}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${T4}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${T4}/base" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "$BK4" > "${T4}/retry.log" 2>&1
snapshot_tree "${T4}/base" "${T4}/after.json"
diff -u "${T4}/before.json" "${T4}/after.json"
echo "PASS_T4_AND_T5_DOUBLE_FAILURE_AND_SECOND_ATTEMPT"

echo "=== T6, T7, T8, T9: Backup incompleto, manifesto omitido/extra/duplicado, adulterado, outro BASE_DIR ==="
# T6: Incompleto
TB_BAD="${LAB_ROOT}/t6_9"
cp -a "$BK3" "${TB_BAD}_inc"
rm -f "${TB_BAD}_inc/BACKUP_COMPLETE"
! TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "${TB_BAD}_inc" >/dev/null 2>&1
echo "PASS_T6_INCOMPLETE_BACKUP_REJECTED"

# T7a: Manifesto omitido
cp -a "$BK3" "${TB_BAD}_omit"
grep -v "app-tree.tar" "${TB_BAD}_omit/MANIFEST.sha256" > "${TB_BAD}_omit/m.tmp"
mv "${TB_BAD}_omit/m.tmp" "${TB_BAD}_omit/MANIFEST.sha256"
! TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "${TB_BAD}_omit" >/dev/null 2>&1
echo "PASS_T7A_MANIFEST_OMITTED_FILE_REJECTED"

# T7b: Manifesto com arquivo extra
cp -a "$BK3" "${TB_BAD}_extra"
echo "evil" > "${TB_BAD}_extra/extra.txt"
(cd "${TB_BAD}_extra" && sha256sum extra.txt >> MANIFEST.sha256)
! TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "${TB_BAD}_extra" >/dev/null 2>&1
echo "PASS_T7B_MANIFEST_EXTRA_FILE_REJECTED"

# T7c: Manifesto com duplicata
cp -a "$BK3" "${TB_BAD}_dup"
head -n 1 "${TB_BAD}_dup/MANIFEST.sha256" >> "${TB_BAD}_dup/MANIFEST.sha256"
! TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "${TB_BAD}_dup" >/dev/null 2>&1
echo "PASS_T7C_MANIFEST_DUPLICATE_REJECTED"

# T8: Backup adulterado
cp -a "$BK3" "${TB_BAD}_tamper"
echo "# tampered" >> "${TB_BAD}_tamper/docker-compose.yml.bak"
! TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "${TB_BAD}_tamper" >/dev/null 2>&1
echo "PASS_T8_TAMPERED_BACKUP_REJECTED"

# T9: Outro BASE_DIR
OTHER="${LAB_ROOT}/t9_other_base"
mkdir -p "${OTHER}/web" "${OTHER}/export"
! TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="$OTHER" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "$BK3" >/dev/null 2>&1
echo "PASS_T9_OTHER_BASE_DIR_REJECTED"

echo "=== T10: Symlinks e caminhos maliciosos ==="
T10="${LAB_ROOT}/t10_symlinks"
mkdir -p "${T10}/real" "${T10}/dest" "${T10}/sudoers.d"
ln -s "${T10}/real" "${T10}/sym_base"
! TERRITORIOS_INSTALL_DEST_DIR="${T10}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T10}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T10}/sym_base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "$BK3" >/dev/null 2>&1
! TERRITORIOS_INSTALL_DEST_DIR="${T10}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T10}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T10}/sym_base" TERRITORIOS_INSTALL_LAB_CONF="${T10}/no_lab" TERRITORIOS_INSTALL_BACKUP_ROOT="${T10}/real" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/install.sh" >/dev/null 2>&1

cp -a "$BK3" "${TB_BAD}_badtar"
python3 - "${TB_BAD}_badtar/app-tree.tar" <<'PY'
import io, tarfile, sys
with tarfile.open(sys.argv[1], "w") as tf:
    ti = tarfile.TarInfo("../escape.txt")
    data = b"evil"
    ti.size = len(data)
    tf.addfile(ti, io.BytesIO(data))
PY
(
  cd "${TB_BAD}_badtar"
  sha256sum app-tree.tar metadata.json base-dir.facl acls.facl state.env docker-compose.yml.bak env.bak remote-deploy.sh.bak territorios-deploy.sudoers.bak > MANIFEST.sha256
)
! TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "${TB_BAD}_badtar" >/dev/null 2>&1
echo "PASS_T10_SYMLINKS_AND_MALICIOUS_TAR_REJECTED"

echo "=== T11: ENOSPC durante criacao de backup ==="
TE="${LAB_ROOT}/c_enospc"
build_rich_tree "$TE"
dd if=/dev/zero of="${TE}/base/web/big.bin" bs=1024 count=2048 2>/dev/null
chown 1000:1000 "${TE}/base/web/big.bin"
snapshot_tree "${TE}/base" "${TE}/before.json"
mkdir -p "${TE}/mnt"
mount -t tmpfs -o size=1M tmpfs "${TE}/mnt"
set +e
TERRITORIOS_INSTALL_DEST_DIR="${TE}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${TE}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${TE}/base" \
TERRITORIOS_INSTALL_LAB_CONF="${TE}/no_lab" \
TERRITORIOS_INSTALL_BACKUP_ROOT="${TE}/mnt" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/install.sh" > "${TE}/inst.log" 2>&1
rc_e=$?
set -e
umount "${TE}/mnt"
(( rc_e != 0 ))
snapshot_tree "${TE}/base" "${TE}/after.json"
diff -u "${TE}/before.json" "${TE}/after.json"
echo "PASS_T11_ENOSPC_NO_MUTATION"

echo "=== T12: Ferramentas ausentes (install.sh e restore.sh) ==="
T12="${LAB_ROOT}/t12_notools"
mkdir -p "${T12}/empty_bin"
# Inclui apenas bash/python/basic sem setfacl
for c in bash python3 sha256sum stat find visudo getfacl tar flock dirname mv cp rm install mktemp cat grep printf mkdir chown chmod; do
  p="$(command -v "$c" || true)"
  [[ -n "$p" ]] && ln -s "$p" "${T12}/empty_bin/$c"
done
! PATH="${T12}/empty_bin" TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_INSTALL_LAB_CONF="${T3}/no_lab" TERRITORIOS_INSTALL_BACKUP_ROOT="${T3}/backups" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/install.sh" >/dev/null 2>&1
! PATH="${T12}/empty_bin" TERRITORIOS_INSTALL_DEST_DIR="${T3}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${T3}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${T3}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${PKG_DIR}/restore.sh" "$BK3" >/dev/null 2>&1
# Confirma que restore.sh nao apagou sudoers/executor antes da checagem de ferramentas
[[ -f "${T3}/sudoers.d/territorios-deploy" && -f "${T3}/dest/remote-deploy.sh" ]]
echo "PASS_T12_MISSING_TOOLS_NO_MUTATION"

echo "ALL_R14_13_TESTS_PASSED"
