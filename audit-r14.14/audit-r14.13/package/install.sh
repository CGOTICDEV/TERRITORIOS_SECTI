#!/usr/bin/env bash
set -Eeuo pipefail

# Instalador controlado R14.13 (exclusivamente frontend) com tratamento de sinais,
# backup integral vinculado e restauracao transacional verificada.
if (( EUID != 0 )); then
  echo "[ERRO] Este instalador deve ser executado como root." >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/restore-lib.sh"

SRC_EXEC="${SCRIPT_DIR}/remote-deploy.sh"
SRC_SUDOERS="${SCRIPT_DIR}/territorios-deploy.sudoers"
DEST_DIR="${TERRITORIOS_INSTALL_DEST_DIR:-/usr/local/libexec/territorios}"
DEST_EXEC="${DEST_DIR}/remote-deploy.sh"
DEST_SUDOERS="${TERRITORIOS_INSTALL_SUDOERS_FILE:-/etc/sudoers.d/territorios-deploy}"
BASE_DIR="${TERRITORIOS_INSTALL_BASE_DIR:-/opt/territorios}"
LAB_CONF="${TERRITORIOS_INSTALL_LAB_CONF:-/etc/territorios/lab.conf}"
BACKUP_ROOT="${TERRITORIOS_INSTALL_BACKUP_ROOT:-/root}"

INSTALL_ID="inst-$(date '+%Y%m%d-%H%M%S')-$$"
ATTEMPT_ID="$(python3 -c 'import uuid; print(uuid.uuid4().hex[:12])' 2>/dev/null || printf '%s-%04x' "$$" "$RANDOM")"
BACKUP_DIR="${BACKUP_ROOT}/territorios-r14-13-backup-${INSTALL_ID}-${ATTEMPT_ID}"

# 0. Pre-checagens obrigatorias antes de qualquer alteracao
check_required_tools || exit 1

if [[ -e "$LAB_CONF" || -L "$LAB_CONF" ]]; then
  echo "[ERRO] ${LAB_CONF} detectado! Proibido instalar em ambiente com configuracao de laboratorio." >&2
  exit 1
fi

for fchk in "$SRC_EXEC" "$SRC_SUDOERS" "${SCRIPT_DIR}/restore-lib.sh"; do
  if [[ ! -f "$fchk" || -L "$fchk" ]]; then
    echo "[ERRO] Artefato fonte ausente ou simbolico: ${fchk}" >&2
    exit 1
  fi
done

validate_dir_chain_no_symlinks "BASE_DIR" "$BASE_DIR"
validate_dir_chain_no_symlinks "BACKUP_ROOT" "$BACKUP_ROOT"

if [[ ! -f "${BASE_DIR}/docker-compose.yml" || -L "${BASE_DIR}/docker-compose.yml" ]]; then
  echo "[ERRO] ${BASE_DIR}/docker-compose.yml ausente ou simbolico." >&2
  exit 1
fi
if [[ ! -f "${BASE_DIR}/.env" || -L "${BASE_DIR}/.env" ]]; then
  echo "[ERRO] ${BASE_DIR}/.env ausente ou simbolico." >&2
  exit 1
fi
for sub in web export .deploy-history; do
  if [[ -L "${BASE_DIR}/${sub}" ]]; then
    echo "[ERRO] ${BASE_DIR}/${sub} e um symlink (rejeitado por seguranca)." >&2
    exit 1
  fi
done

bash -n "$SRC_EXEC"
TMP_STAGE_DIR="$(mktemp -d "${BACKUP_ROOT}/.territorios-install-stage.XXXXXX")"
chmod 700 "$TMP_STAGE_DIR"
TMP_SUDOERS_LOCAL="${TMP_STAGE_DIR}/territorios-deploy.sudoers"
install -o root -g root -m 0440 "$SRC_SUDOERS" "$TMP_SUDOERS_LOCAL"
visudo -c -f "$TMP_SUDOERS_LOCAL"

TMP_SUDOERS_DEST=""
BACKUP_VALID=0
MUTATION_STARTED=0
CLEANUP_DONE=0
SIGNAL_RC=0
INSTALL_STATE_LOG=""

log_state() {
  if [[ -n "$INSTALL_STATE_LOG" && -d "$BACKUP_DIR" && ! -L "$BACKUP_DIR" ]]; then
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$INSTALL_STATE_LOG" 2>/dev/null || true
  fi
}

cleanup_on_exit() {
  local rc=$?
  if (( CLEANUP_DONE == 1 )); then
    return
  fi
  CLEANUP_DONE=1
  trap '' INT TERM HUP
  set +e

  if (( SIGNAL_RC != 0 )); then
    rc="$SIGNAL_RC"
  fi

  if [[ -n "$TMP_SUDOERS_DEST" && -e "$TMP_SUDOERS_DEST" ]]; then
    rm -f -- "$TMP_SUDOERS_DEST"
  fi
  rm -rf -- "$TMP_STAGE_DIR"

  if (( rc != 0 && MUTATION_STARTED == 1 )); then
    log_state "ABORT rc=${rc} BACKUP_VALID=${BACKUP_VALID}"
    if (( BACKUP_VALID == 1 )); then
      echo "[AVISO] Instalacao interrompida (rc=${rc}). Acionando restauracao transacional de '${BACKUP_DIR}'..." >&2
      if ! restore_from_backup "$BACKUP_DIR" "$BASE_DIR" "$DEST_EXEC" "$DEST_SUDOERS" "${TERRITORIOS_SKIP_GLOBAL_VISUDO:-0}"; then
        log_state "RESTORE_FAILED rc=${rc}"
        echo "[ERRO CRÍTICO] Restauracao automatica falhou! Backup preservado em '${BACKUP_DIR}'." >&2
        exit "$rc"
      fi
      log_state "RESTORE_SUCCEEDED orig_rc=${rc}"
    else
      echo "[ERRO CRÍTICO] Mutacao iniciada sem backup valido." >&2
    fi
  fi
  exit "$rc"
}

handle_signal() {
  local sig_name="$1"
  local sig_code="$2"
  SIGNAL_RC="$sig_code"
  echo "[AVISO] Sinal ${sig_name} recebido durante instalacao." >&2
  log_state "SIGNAL=${sig_name}"
  exit "$sig_code"
}

trap 'handle_signal INT 130' INT
trap 'handle_signal TERM 143' TERM
trap 'handle_signal HUP 129' HUP
trap cleanup_on_exit EXIT

# 1. Criacao e validacao integral do backup ANTES de qualquer mutacao em BASE_DIR
if [[ -e "$BACKUP_DIR" ]]; then
  echo "[ERRO] Diretorio de backup ja existe: ${BACKUP_DIR}" >&2
  exit 1
fi
mkdir "$BACKUP_DIR"
chown 0:0 "$BACKUP_DIR"
chmod 0700 "$BACKUP_DIR"
INSTALL_STATE_LOG="${BACKUP_DIR}/install-state.log"
touch "$INSTALL_STATE_LOG"
chmod 0600 "$INSTALL_STATE_LOG"
log_state "BACKUP_START install_id=${INSTALL_ID} attempt_id=${ATTEMPT_ID} base_dir=${BASE_DIR}"

# Estado administrativo previo
{
  [[ -e "$DEST_EXEC" ]] && echo "DEST_EXEC_EXISTED=1" || echo "DEST_EXEC_EXISTED=0"
  [[ -e "$DEST_SUDOERS" ]] && echo "DEST_SUDOERS_EXISTED=1" || echo "DEST_SUDOERS_EXISTED=0"
  [[ -e "${BASE_DIR}/.deploy-history" ]] && echo "DEPLOY_HISTORY_EXISTED=1" || echo "DEPLOY_HISTORY_EXISTED=0"
} > "${BACKUP_DIR}/state.env"
chmod 0600 "${BACKUP_DIR}/state.env"

if [[ -e "$DEST_EXEC" ]]; then
  cp -a "$DEST_EXEC" "${BACKUP_DIR}/remote-deploy.sh.bak"
  chmod 0600 "${BACKUP_DIR}/remote-deploy.sh.bak"
fi
if [[ -e "$DEST_SUDOERS" ]]; then
  cp -a "$DEST_SUDOERS" "${BACKUP_DIR}/territorios-deploy.sudoers.bak"
  chmod 0600 "${BACKUP_DIR}/territorios-deploy.sudoers.bak"
fi
cp -a "${BASE_DIR}/docker-compose.yml" "${BACKUP_DIR}/docker-compose.yml.bak"
chmod 0600 "${BACKUP_DIR}/docker-compose.yml.bak"
cp -a "${BASE_DIR}/.env" "${BACKUP_DIR}/env.bak"
chmod 0600 "${BACKUP_DIR}/env.bak"

BACKUP_ITEMS=("docker-compose.yml" ".env")
if [[ -d "${BASE_DIR}/web" ]]; then
  BACKUP_ITEMS+=("web")
fi
if [[ -d "${BASE_DIR}/export" ]]; then
  BACKUP_ITEMS+=("export")
fi
if [[ -d "${BASE_DIR}/.deploy-history" ]]; then
  BACKUP_ITEMS+=(".deploy-history")
fi

# Gera metadata.json rejeitando arquivos especiais e hardlinks
python3 - "$BASE_DIR" "${BACKUP_DIR}/metadata.json" "${BACKUP_ITEMS[@]}" <<'PY'
import base64, hashlib, json, os, stat, sys

base_dir = sys.argv[1]
out_json = sys.argv[2]
items = sys.argv[3:]

def get_xattrs(path_b):
    out = {}
    if hasattr(os, "listxattr"):
        try:
            for k in os.listxattr(path_b, follow_symlinks=False):
                if k in ("system.posix_acl_access", "system.posix_acl_default"):
                    continue
                v = os.getxattr(path_b, k, follow_symlinks=False)
                out[base64.b64encode(k.encode("utf-8", "surrogateescape")).decode("ascii")] = base64.b64encode(v).decode("ascii")
        except OSError:
            pass
    return out

def sha256_file(path_b):
    h = hashlib.sha256()
    with open(path_b, "rb") as f:
        while True:
            b = f.read(65536)
            if not b:
                break
            h.update(b)
    return h.hexdigest()

st_b = os.lstat(base_dir)
meta = {
    "base_dir": {
        "uid": st_b.st_uid,
        "gid": st_b.st_gid,
        "mode": stat.S_IMODE(st_b.st_mode),
        "xattrs": get_xattrs(os.fsencode(base_dir)),
    },
    "entries": [],
}

def record_path(full_b, rel_b):
    st = os.lstat(full_b)
    if stat.S_ISLNK(st.st_mode):
        t = "l"
    elif stat.S_ISDIR(st.st_mode):
        t = "d"
    elif stat.S_ISREG(st.st_mode):
        if st.st_nlink > 1:
            raise SystemExit(f"Hardlink nao suportado no backup: {os.fsdecode(full_b)}")
        t = "f"
    else:
        raise SystemExit(f"Arquivo especial nao suportado no backup: {os.fsdecode(full_b)}")

    entry = {
        "relpath_b64": base64.b64encode(rel_b).decode("ascii"),
        "type": t,
        "uid": st.st_uid,
        "gid": st.st_gid,
        "mode": stat.S_IMODE(st.st_mode),
        "size": st.st_size if t == "f" else 0,
        "atime_ns": st.st_atime_ns,
        "mtime_ns": st.st_mtime_ns,
        "xattrs": get_xattrs(full_b),
    }
    if t == "f":
        entry["sha256"] = sha256_file(full_b)
    elif t == "l":
        lt = os.readlink(full_b)
        entry["link_target_b64"] = base64.b64encode(lt).decode("ascii")
    meta["entries"].append(entry)

base_b = os.fsencode(base_dir)
for it in items:
    it_b = os.fsencode(it)
    full_it = os.path.join(base_b, it_b)
    record_path(full_it, it_b)
    if os.path.isdir(full_it) and not os.path.islink(full_it):
        for root, dirs, files in os.walk(full_it, topdown=True, followlinks=False):
            for name in dirs + files:
                p_b = os.path.join(root, name)
                rel_b = os.path.relpath(p_b, base_b)
                record_path(p_b, rel_b)

fd = os.open(out_json, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    json.dump(meta, f, indent=2)
    f.flush()
    os.fsync(f.fileno())
PY

tar --acls --xattrs --numeric-owner --preserve-permissions --same-owner -C "$BASE_DIR" -cf "${BACKUP_DIR}/app-tree.tar" "${BACKUP_ITEMS[@]}"
chmod 0600 "${BACKUP_DIR}/app-tree.tar"

getfacl -p "$BASE_DIR" > "${BACKUP_DIR}/base-dir.facl"
chmod 0600 "${BACKUP_DIR}/base-dir.facl"
(cd "$BASE_DIR" && getfacl -R -p "${BACKUP_ITEMS[@]}" > "${BACKUP_DIR}/acls.facl")
chmod 0600 "${BACKUP_DIR}/acls.facl"

# Gera e verifica MANIFEST.sha256 antes de publicar marcador atomico BACKUP_COMPLETE
(
  cd "$BACKUP_DIR"
  sha256sum app-tree.tar metadata.json base-dir.facl acls.facl state.env docker-compose.yml.bak env.bak > MANIFEST.sha256
  if [[ -f remote-deploy.sh.bak ]]; then
    sha256sum remote-deploy.sh.bak >> MANIFEST.sha256
  fi
  if [[ -f territorios-deploy.sudoers.bak ]]; then
    sha256sum territorios-deploy.sudoers.bak >> MANIFEST.sha256
  fi
  chmod 0600 MANIFEST.sha256
  sha256sum -c MANIFEST.sha256 >/dev/null
)

TMP_MARKER="${BACKUP_DIR}/.BACKUP_COMPLETE.tmp.$$"
printf 'format_version=r14.13\ninstall_id=%s\nattempt_id=%s\nbase_dir=%s\ndest_exec=%s\ndest_sudoers=%s\n' \
  "$INSTALL_ID" "$ATTEMPT_ID" "$BASE_DIR" "$DEST_EXEC" "$DEST_SUDOERS" > "$TMP_MARKER"
chmod 0600 "$TMP_MARKER"
mv -fT -- "$TMP_MARKER" "${BACKUP_DIR}/BACKUP_COMPLETE"

# Auto-validacao do backup usando a mesma rotina usada no restore
validate_backup_integrity "$BACKUP_DIR" "$BASE_DIR"
BACKUP_VALID=1
log_state "BACKUP_COMPLETE"

# 2. Inicio das mutacoes protegidas por sinais + restauracao transacional
MUTATION_STARTED=1
log_state "MUTATION_START"

chown root:root "$BASE_DIR"
chmod 755 "$BASE_DIR"
chown root:root "${BASE_DIR}/docker-compose.yml"
chmod 644 "${BASE_DIR}/docker-compose.yml"
chown root:root "${BASE_DIR}/.env"
chmod 600 "${BASE_DIR}/.env"
setfacl -b "${BASE_DIR}/.env"
chmod 600 "${BASE_DIR}/.env"
python3 - "${BASE_DIR}/.env" <<'PY'
import os, stat, subprocess, sys

p = sys.argv[1]
st = os.lstat(p)
if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
    raise SystemExit(f"[ERRO] .env nao e arquivo regular: {p}")
if (st.st_uid, st.st_gid) != (0, 0):
    raise SystemExit(f"[ERRO] .env com proprietario/grupo invalido: {(st.st_uid, st.st_gid)}")
if stat.S_IMODE(st.st_mode) != 0o600:
    raise SystemExit(f"[ERRO] .env com modo invalido: {oct(stat.S_IMODE(st.st_mode))}")
if hasattr(os, "listxattr"):
    acl_x = [k for k in os.listxattr(p, follow_symlinks=False) if k.startswith("system.posix_acl_")]
    if acl_x:
        raise SystemExit(f"[ERRO] .env manteve xattrs de ACL estendida: {acl_x}")
facl = subprocess.check_output(["getfacl", "-p", "--omit-header", "--numeric", p], text=True).splitlines()
entries = [line.strip() for line in facl if line.strip() and not line.strip().startswith("#")]
if sorted(entries) != ["group::---", "other::---", "user::rw-"]:
    raise SystemExit(f"[ERRO] .env possui entradas ACL nao autorizadas: {entries}")
PY
if [[ -d "${BASE_DIR}/web" ]]; then
  chown -R root:root "${BASE_DIR}/web"
fi
if [[ -d "${BASE_DIR}/export" ]]; then
  chown -R root:root "${BASE_DIR}/export"
fi
mkdir -p "${BASE_DIR}/.deploy-history/contexts"
chown -R root:root "${BASE_DIR}/.deploy-history"
chmod 700 "${BASE_DIR}/.deploy-history" "${BASE_DIR}/.deploy-history/contexts"

# 3. Instala executor e valida sintaxe
install -d -o root -g root -m 0755 "$DEST_DIR"
install -o root -g root -m 0755 "$SRC_EXEC" "$DEST_EXEC"
bash -n "$DEST_EXEC"

# 4. Instala sudoers atomicamente via temp restrito + visudo + mv -fT
SUDOERS_DIR="$(dirname -- "$DEST_SUDOERS")"
TMP_SUDOERS_DEST="$(mktemp "${SUDOERS_DIR}/.territorios-deploy.tmp.XXXXXX")"
install -o root -g root -m 0440 "$TMP_SUDOERS_LOCAL" "$TMP_SUDOERS_DEST"
visudo -c -f "$TMP_SUDOERS_DEST"
mv -fT -- "$TMP_SUDOERS_DEST" "$DEST_SUDOERS"
TMP_SUDOERS_DEST=""
chmod 0440 "$DEST_SUDOERS"
chown root:root "$DEST_SUDOERS"
if [[ "${TERRITORIOS_SKIP_GLOBAL_VISUDO:-0}" != "1" ]]; then
  visudo -c
else
  visudo -c -f "$DEST_SUDOERS"
fi

log_state "INSTALL_SUCCEEDED"
rm -rf -- "$TMP_STAGE_DIR"
trap - EXIT INT TERM HUP
echo "INSTALL_OK backup=${BACKUP_DIR}"
