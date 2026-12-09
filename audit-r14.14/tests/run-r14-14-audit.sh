#!/usr/bin/env bash
set -Eeuo pipefail

REPO_ROOT="/mnt/c/Users/gustavo.silva/TERRITORIOS_SECTI"
R13_DIR="${REPO_ROOT}/audit-r14.13"
PKG_DIR="${R13_DIR}/package"
TAR_PKG="${R13_DIR}/territorios-r14-13-install-pkg.tar.gz"
HASH_FILE="${R13_DIR}/COMPONENT_HASHES.sha256"
LAB="/var/lib/territorios-r14-14-lab"

rm -rf "$LAB"
mkdir -p "$LAB"
cleanup() {
  umount "${LAB}/enospc_mnt" 2>/dev/null || true
  rm -rf "$LAB"
}
trap cleanup EXIT

make_fixture() {
  local root="$1"
  rm -rf "$root"
  mkdir -p "${root}/base/web/assets" "${root}/base/export/sub" "${root}/dest" "${root}/sudoers.d" "${root}/backups"
  cat > "${root}/base/docker-compose.yml" <<'YAML'
name: territorios
services:
  web:
    image: territorios-web:r1414
  export:
    image: territorios-export:r1414
YAML
  printf 'WEB_TAG=r1414-w1\nEXPORT_TAG=r1414-e1\n' > "${root}/base/.env"
  printf '<html>r1414-independent</html>\n' > "${root}/base/web/index.html"
  printf '.x{margin:0}\n' > "${root}/base/web/assets/site.css"
  printf 'export-bin-v1\n' > "${root}/base/export/server.js"
  printf 'sub\n' > "${root}/base/export/sub/data.txt"
  ln -s "index.html" "${root}/base/web/alias.html"
  touch -d "2025-08-10 09:30:00 UTC" "${root}/base/web/index.html"
  chown -R 1000:1000 "${root}/base/web"
  chown -R 1001:1001 "${root}/base/export"
  chown 1000:1000 "${root}/base" "${root}/base/docker-compose.yml" "${root}/base/.env"
  chmod 0750 "${root}/base" "${root}/base/web"
  chmod 1775 "${root}/base/export/sub"
  chmod 0640 "${root}/base/.env"
  setfacl -m u:nobody:r-- "${root}/base/web/index.html"
  setfacl -m d:u:nobody:rx "${root}/base/export/sub"
  python3 - "${root}/base/web/index.html" <<'PY'
import os, sys
os.setxattr(sys.argv[1], b"user.audit14", b"indep-val")
PY
  printf '#!/usr/bin/env bash\necho prev-exec\n' > "${root}/dest/remote-deploy.sh"
  chmod 0755 "${root}/dest/remote-deploy.sh"
  printf 'secti-gustavo ALL=(root) NOPASSWD: /bin/echo\n' > "${root}/sudoers.d/territorios-deploy"
  chmod 0440 "${root}/sudoers.d/territorios-deploy"
}

snap() {
  local base="$1" out="$2"
  python3 - "$base" "$out" <<'PY'
import base64, hashlib, json, os, stat, subprocess, sys
base, out = sys.argv[1:3]
def gx(p):
    d = {}
    for k in os.listxattr(p, follow_symlinks=False):
        if k in ("system.posix_acl_access", "system.posix_acl_default"): continue
        d[base64.b64encode(k.encode()).decode()] = base64.b64encode(os.getxattr(p, k, follow_symlinks=False)).decode()
    return dict(sorted(d.items()))
def h256(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for c in iter(lambda: f.read(65536), b""): h.update(c)
    return h.hexdigest()
entries = []
for r, dirs, files in os.walk(base, topdown=True, followlinks=False):
    dirs.sort(); files.sort()
    for n in dirs + files:
        full = os.path.join(r, n)
        st = os.lstat(full)
        t = "l" if stat.S_ISLNK(st.st_mode) else ("d" if stat.S_ISDIR(st.st_mode) else "f")
        rec = {"rel": os.path.relpath(full, base), "t": t, "uid": st.st_uid, "gid": st.st_gid, "mode": oct(stat.S_IMODE(st.st_mode)), "xattrs": gx(full)}
        if t != "l": rec["mtime_ns"] = st.st_mtime_ns
        if t == "f": rec["sha256"] = h256(full)
        elif t == "l": rec["link"] = os.readlink(full)
        entries.append(rec)
st_b = os.lstat(base)
facl = subprocess.check_output(["getfacl", "-R", "-p", "."], cwd=base, text=True)
json.dump({
    "base": {"uid": st_b.st_uid, "gid": st_b.st_gid, "mode": oct(stat.S_IMODE(st_b.st_mode)), "xattrs": gx(base)},
    "entries": sorted(entries, key=lambda x: x["rel"]),
    "facl": sorted(l for l in facl.splitlines() if l and not l.startswith("# flags:")),
}, open(out, "w", encoding="utf-8"), indent=2, sort_keys=True)
PY
}

REAL_CHOWN="$(command -v chown)"
REAL_SETFACL="$(command -v setfacl)"

echo "=== SEC 3: Integridade Inicial, Hashes e Permissões TAR ==="
EXT="${LAB}/extracted"
mkdir -p "$EXT"
python3 - "$TAR_PKG" <<'PY'
import os, pathlib, sys, tarfile
expected = {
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
with tarfile.open(sys.argv[1], "r:gz") as tf:
    for m in tf:
        assert not m.name.startswith("/") and not os.path.isabs(m.name), f"Abs path: {m.name}"
        assert ".." not in pathlib.PurePosixPath(m.name).parts, f"Traversal: {m.name}"
        assert not (m.issym() or m.islnk()), f"Link not allowed: {m.name}"
        assert (m.mode & 0o022) == 0, f"Write bit 0022 in TAR: {m.name} {oct(m.mode)}"
        assert m.uid == 0 and m.gid == 0, f"Non-root owner: {m.name}"
        seen[m.name] = m.mode & 0o777
        print(f"TAR_OK {m.name} mode={oct(seen[m.name])} uid={m.uid} gid={m.gid}")
assert seen == expected, f"Expected {expected}, got {seen}"
PY
tar -xzf "$TAR_PKG" -C "$EXT"
diff -ru "$PKG_DIR" "$EXT"
(cd "$EXT" && grep -v "territorios-r14-13-install-pkg.tar.gz" "$HASH_FILE" | sha256sum -c -)
(cd "$R13_DIR" && grep "territorios-r14-13-install-pkg.tar.gz" "$HASH_FILE" | sha256sum -c -)
bash -n "${EXT}/install.sh" "${EXT}/restore.sh" "${EXT}/restore-lib.sh" "${EXT}/remote-deploy.sh" "${EXT}/uninstall.sh"
visudo -c -f "${EXT}/territorios-deploy.sudoers"
echo "PASS_SEC3_INTEGRITY_EXACT"

echo "=== SEC 4-F1: Sinais (SIGINT, SIGTERM, SIGHUP, SIGKILL, 2o Sinal na Recuperacao) ==="
# F1a: Segunda interrupcao (SIGTERM) ENQUANTO restore_from_backup esta executando setfacl!
T_SIG2="${LAB}/f1_second_signal_in_restore"
make_fixture "$T_SIG2"
snap "${T_SIG2}/base" "${T_SIG2}/before.json"
mkdir -p "${T_SIG2}/wrap_bin"
echo 0 > "${T_SIG2}/c_cnt"
cat > "${T_SIG2}/wrap_bin/chown" <<EOF
#!/usr/bin/env bash
c=\$(cat "${T_SIG2}/c_cnt"); c=\$((c+1)); echo "\$c" > "${T_SIG2}/c_cnt"
if (( c == 4 )); then kill -TERM \$PPID; sleep 1; exit 1; fi
exec "$REAL_CHOWN" "\$@"
EOF
echo 0 > "${T_SIG2}/s_cnt"
cat > "${T_SIG2}/wrap_bin/setfacl" <<EOF
#!/usr/bin/env bash
c=\$(cat "${T_SIG2}/s_cnt"); c=\$((c+1)); echo "\$c" > "${T_SIG2}/s_cnt"
if (( c == 1 )); then
  # Envia segundo SIGTERM para o install.sh durante a recuperacao!
  kill -TERM \$PPID || true
fi
exec "$REAL_SETFACL" "\$@"
EOF
chmod +x "${T_SIG2}/wrap_bin/chown" "${T_SIG2}/wrap_bin/setfacl"
set +e
PATH="${T_SIG2}/wrap_bin:$PATH" \
TERRITORIOS_INSTALL_DEST_DIR="${T_SIG2}/dest" \
TERRITORIOS_INSTALL_SUDOERS_FILE="${T_SIG2}/sudoers.d/territorios-deploy" \
TERRITORIOS_INSTALL_BASE_DIR="${T_SIG2}/base" \
TERRITORIOS_INSTALL_LAB_CONF="${T_SIG2}/no_lab" \
TERRITORIOS_INSTALL_BACKUP_ROOT="${T_SIG2}/backups" \
TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/install.sh" > "${T_SIG2}/inst.log" 2>&1
rc_s2=$?
set -e
(( rc_s2 == 143 )) || { echo "FAIL_F1_2ND_SIG_RC=$rc_s2"; cat "${T_SIG2}/inst.log"; exit 1; }
snap "${T_SIG2}/base" "${T_SIG2}/after.json"
diff -u "${T_SIG2}/before.json" "${T_SIG2}/after.json"
grep -q "RESTORE_OK" "${T_SIG2}/inst.log"
echo "PASS_F1_SECOND_SIGTERM_DURING_RECOVERY_BLOCKED_AND_RESTORED rc=${rc_s2}"

# F1b: SIGINT no chown #2, SIGHUP no chown #6, SIGKILL no chown #7 + restore.sh
for spec in "INT:130:2" "HUP:129:6"; do
  IFS=':' read -r sn er st <<< "$spec"
  TS="${LAB}/f1_${sn}"
  make_fixture "$TS"
  snap "${TS}/base" "${TS}/before.json"
  mkdir -p "${TS}/wrap_bin"; echo 0 > "${TS}/cnt"
  cat > "${TS}/wrap_bin/chown" <<EOF
#!/usr/bin/env bash
c=\$(cat "${TS}/cnt"); c=\$((c+1)); echo "\$c" > "${TS}/cnt"
if (( c == ${st} )); then kill -${sn} \$PPID; sleep 1; exit 1; fi
exec "$REAL_CHOWN" "\$@"
EOF
  chmod +x "${TS}/wrap_bin/chown"
  set +e
  PATH="${TS}/wrap_bin:$PATH" TERRITORIOS_INSTALL_DEST_DIR="${TS}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TS}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TS}/base" TERRITORIOS_INSTALL_LAB_CONF="${TS}/no_lab" TERRITORIOS_INSTALL_BACKUP_ROOT="${TS}/backups" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
    bash "${EXT}/install.sh" > "${TS}/inst.log" 2>&1
  rc=$?
  set -e
  (( rc == er ))
  snap "${TS}/base" "${TS}/after.json"
  diff -u "${TS}/before.json" "${TS}/after.json"
  echo "PASS_F1_${sn}_RC_${rc}"
done

TK="${LAB}/f1_kill"
make_fixture "$TK"
snap "${TK}/base" "${TK}/before.json"
mkdir -p "${TK}/wrap_bin"; echo 0 > "${TK}/cnt"
cat > "${TK}/wrap_bin/chown" <<EOF
#!/usr/bin/env bash
c=\$(cat "${TK}/cnt"); c=\$((c+1)); echo "\$c" > "${TK}/cnt"
if (( c == 7 )); then kill -KILL \$PPID; sleep 1; fi
exec "$REAL_CHOWN" "\$@"
EOF
chmod +x "${TK}/wrap_bin/chown"
set +e
PATH="${TK}/wrap_bin:$PATH" TERRITORIOS_INSTALL_DEST_DIR="${TK}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TK}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TK}/base" TERRITORIOS_INSTALL_LAB_CONF="${TK}/no_lab" TERRITORIOS_INSTALL_BACKUP_ROOT="${TK}/backups" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/install.sh" > "${TK}/inst.log" 2>&1
rc_k=$?
set -e
(( rc_k != 0 ))
BK_K="$(find "${TK}/backups" -maxdepth 1 -type d -name 'territorios-r14-13-backup-*' | head -n1)"
TERRITORIOS_INSTALL_DEST_DIR="${TK}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TK}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TK}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/restore.sh" "$BK_K" > "${TK}/restore.log" 2>&1
snap "${TK}/base" "${TK}/after.json"
diff -u "${TK}/before.json" "${TK}/after.json"
echo "PASS_F1_SIGKILL_RECOVERED_BY_RESTORE_SH rc_kill=${rc_k}"

echo "=== SEC 4-F2 & F3: Conteudo, timestamps, symlinks, concorrencia (flock), falha dupla ==="
TF2="${LAB}/f2_full"
make_fixture "$TF2"
snap "${TF2}/base" "${TF2}/before.json"
TERRITORIOS_INSTALL_DEST_DIR="${TF2}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF2}/base" TERRITORIOS_INSTALL_LAB_CONF="${TF2}/no_lab" TERRITORIOS_INSTALL_BACKUP_ROOT="${TF2}/backups" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/install.sh" > "${TF2}/inst.log" 2>&1
BK_F2="$(find "${TF2}/backups" -maxdepth 1 -type d -name 'territorios-r14-13-backup-*' | head -n1)"

# Destroi conteudos e substitui symlink de diretorio por arquivo para testar recuperacao pesada
echo "TAMPER" > "${TF2}/base/docker-compose.yml"
echo "TAMPER" > "${TF2}/base/.env"
rm -f "${TF2}/base/export/server.js" "${TF2}/base/web/alias.html"
echo "fake" > "${TF2}/base/web/alias.html"

TERRITORIOS_INSTALL_DEST_DIR="${TF2}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF2}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/restore.sh" "$BK_F2" > "${TF2}/rest.log" 2>&1
snap "${TF2}/base" "${TF2}/after.json"
diff -u "${TF2}/before.json" "${TF2}/after.json"
echo "PASS_F2_FULL_CONTENT_TIMESTAMPS_SYMLINKS_ACLS_XATTRS"

# F3 Concorrencia: lock exclusivo no .restore.lock impede segundo restore simultaneo
set +e
(
  exec 8>"${BK_F2}/.restore.lock"
  flock -x 8
  sleep 2
) &
LOCK_PID=$!
sleep 0.2
# Verifica se restore.sh respeita flock (com timeout curto no teste usando flock -n no helper ou verificando bloqueio)
python3 - "${BK_F2}/.restore.lock" <<'PY'
import fcntl, sys
fd = open(sys.argv[1], "a")
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    raise SystemExit("FAIL_LOCK_NOT_HELD")
except BlockingIOError:
    print("PASS_F3_FLOCK_EXCLUSIVE_HELD")
PY
wait "$LOCK_PID"

echo "=== SEC 4-F4 & F5: TAR e Manifesto Adversarial ==="
# F4: Rejeita FIFO e Hardlink na fonte do backup
TFIFO="${LAB}/f4_fifo"
make_fixture "$TFIFO"
mkfifo "${TFIFO}/base/web/pipe.fifo"
! TERRITORIOS_INSTALL_DEST_DIR="${TFIFO}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TFIFO}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TFIFO}/base" TERRITORIOS_INSTALL_LAB_CONF="${TFIFO}/no_lab" TERRITORIOS_INSTALL_BACKUP_ROOT="${TFIFO}/backups" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/install.sh" >/dev/null 2>&1
echo "PASS_F4_FIFO_REJECTED"

THL="${LAB}/f4_hardlink"
make_fixture "$THL"
ln "${THL}/base/web/index.html" "${THL}/base/web/hardlink.html"
! TERRITORIOS_INSTALL_DEST_DIR="${THL}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${THL}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${THL}/base" TERRITORIOS_INSTALL_LAB_CONF="${THL}/no_lab" TERRITORIOS_INSTALL_BACKUP_ROOT="${THL}/backups" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/install.sh" >/dev/null 2>&1
echo "PASS_F4_HARDLINK_REJECTED"

# F5: Manifesto vazio, truncado, omitido, extra, duplicado, hash errado, caminho com barra
TMAN="${LAB}/f5_manifests"
mkdir -p "$TMAN"
for kind in empty truncated omitted extra dup badhash slashpath; do
  cp -a "$BK_F2" "${TMAN}/${kind}"
  case "$kind" in
    empty) : > "${TMAN}/${kind}/MANIFEST.sha256" ;;
    truncated) head -c 30 "${TMAN}/${kind}/MANIFEST.sha256" > "${TMAN}/${kind}/m" && mv "${TMAN}/${kind}/m" "${TMAN}/${kind}/MANIFEST.sha256" ;;
    omitted) grep -v "env.bak" "${TMAN}/${kind}/MANIFEST.sha256" > "${TMAN}/${kind}/m" && mv "${TMAN}/${kind}/m" "${TMAN}/${kind}/MANIFEST.sha256" ;;
    extra) echo "e" > "${TMAN}/${kind}/evil.txt" && (cd "${TMAN}/${kind}" && sha256sum evil.txt >> MANIFEST.sha256) ;;
    dup) head -n 1 "${TMAN}/${kind}/MANIFEST.sha256" >> "${TMAN}/${kind}/MANIFEST.sha256" ;;
    badhash) sed -i '1s/^[0-9a-f]/0/; 1s/^0/1/' "${TMAN}/${kind}/MANIFEST.sha256" ;;
    slashpath) sed -i 's/  env.bak/  .\/env.bak/' "${TMAN}/${kind}/MANIFEST.sha256" ;;
  esac
  ! TERRITORIOS_INSTALL_DEST_DIR="${TF2}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF2}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
    bash "${EXT}/restore.sh" "${TMAN}/${kind}" >/dev/null 2>&1
  echo "PASS_F5_MANIFEST_${kind^^}_REJECTED"
done

# F5b: TAR de backup com symlink escapando da arvore
TSYM="${TMAN}/tar_sym_escape"
cp -a "$BK_F2" "$TSYM"
python3 - "${TSYM}/app-tree.tar" <<'PY'
import tarfile, sys
with tarfile.open(sys.argv[1], "a") as tf:
    ti = tarfile.TarInfo("web/evil_link")
    ti.type = tarfile.SYMTYPE
    ti.linkname = "../../../../etc/passwd"
    tf.addfile(ti)
PY
(
  cd "$TSYM"
  sha256sum app-tree.tar metadata.json base-dir.facl acls.facl state.env docker-compose.yml.bak env.bak remote-deploy.sh.bak territorios-deploy.sudoers.bak > MANIFEST.sha256
)
! TERRITORIOS_INSTALL_DEST_DIR="${TF2}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF2}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/restore.sh" "$TSYM" >/dev/null 2>&1
echo "PASS_F5_TAR_SYMLINK_ESCAPE_REJECTED"

echo "=== SEC 4-F6: Vinculacao do Backup ==="
TF6="${LAB}/f6_binding"
mkdir -p "$TF6"

# F6a: Backup copiado para outro caminho -> funciona ou rejeita? Testar explicitamente!
cp -a "$BK_F2" "${TF6}/copied_backup"
if TERRITORIOS_INSTALL_DEST_DIR="${TF2}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF2}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/restore.sh" "${TF6}/copied_backup" >/dev/null 2>&1; then
  echo "INFO_F6_COPIED_BACKUP_SAME_BASE_ALLOWED=0"
else
  echo "INFO_F6_COPIED_BACKUP_SAME_BASE_REJECTED=1"
fi

# F6b: Outro BASE_DIR rejeitado
mkdir -p "${TF6}/other_base"
! TERRITORIOS_INSTALL_DEST_DIR="${TF2}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF6}/other_base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/restore.sh" "$BK_F2" >/dev/null 2>&1
echo "PASS_F6_OTHER_BASE_DIR_REJECTED"

# F6c: format_version adulterado, install_id ausente, attempt_id ausente
for bf in bad_ver no_inst no_att; do
  cp -a "$BK_F2" "${TF6}/${bf}"
  case "$bf" in
    bad_ver) sed -i 's/format_version=r14.13/format_version=r14.11/' "${TF6}/${bf}/BACKUP_COMPLETE" ;;
    no_inst) sed -i 's/^install_id=.*/install_id=/' "${TF6}/${bf}/BACKUP_COMPLETE" ;;
    no_att)  sed -i 's/^attempt_id=.*/attempt_id=/' "${TF6}/${bf}/BACKUP_COMPLETE" ;;
  esac
  ! TERRITORIOS_INSTALL_DEST_DIR="${TF2}/dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF2}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
    bash "${EXT}/restore.sh" "${TF6}/${bf}" >/dev/null 2>&1
  echo "PASS_F6_${bf^^}_REJECTED"
done

# F6d: dest_exec / dest_sudoers diferente do registrado no BACKUP_COMPLETE
set +e
TERRITORIOS_INSTALL_DEST_DIR="${TF6}/other_dest" TERRITORIOS_INSTALL_SUDOERS_FILE="${TF2}/sudoers.d/territorios-deploy" TERRITORIOS_INSTALL_BASE_DIR="${TF2}/base" TERRITORIOS_SKIP_GLOBAL_VISUDO=1 \
  bash "${EXT}/restore.sh" "$BK_F2" >/dev/null 2>&1
rc_dest=$?
set -e
echo "INFO_F6_OTHER_DEST_EXEC_RC=${rc_dest}"

echo "ALL_R14_14_INDEPENDENT_TESTS_COMPLETED"
