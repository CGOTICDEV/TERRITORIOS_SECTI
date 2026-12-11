#!/usr/bin/env bash
set -Eeuo pipefail

# Modo privilegiado estrito: sempre ativo quando executado como root (EUID == 0).
# Impede que variáveis de ambiente do usuário alterem diretórios, URLs ou PATH.
STRICT_PRIVILEGED=0
if (( EUID == 0 )) || [[ "${TERRITORIOS_FORCE_STRICT:-0}" == "1" ]]; then
  STRICT_PRIVILEGED=1
fi

EXPECTED_STAGING_OWNER="secti-gustavo"
EXECUTION_CONTEXT="lab"

load_trusted_lab_config() {
  local conf_file="$1"
  [[ -n "$conf_file" && ! -L "$conf_file" && -f "$conf_file" ]] || {
    echo "[ERRO] Configuração de laboratório inválida ou simbólica: '${conf_file}'." >&2
    return 1
  }
  local st_uid st_mode
  if st_uid="$(stat -c '%u' "$conf_file" 2>/dev/null)" && st_mode="$(stat -c '%a' "$conf_file" 2>/dev/null)"; then
    local mode_oct=$(( 8#$st_mode ))
    if (( EUID == 0 && st_uid != 0 )); then
      echo "[ERRO] Configuração de laboratório deve pertencer a root: '${conf_file}'." >&2
      return 1
    fi
    if (( (mode_oct & 0022) != 0 )); then
      echo "[ERRO] Configuração de laboratório não pode ter escrita para grupo/outros: '${conf_file}' (${st_mode})." >&2
      return 1
    fi
  fi

  local key val
  while IFS='=' read -r key val || [[ -n "$key" ]]; do
    [[ -z "$key" || "$key" == \#* ]] && continue
    val="${val%$'\r'}"
    case "$key" in
      LAB_BASE_DIR) BASE_DIR="$val" ;;
      LAB_STAGING_INCOMING_DIR) STAGING_INCOMING_DIR="$val" ;;
      LAB_PUBLIC_URL) PUBLIC_URL="$val" ;;
      LAB_WEB_HEALTH_URL) WEB_HEALTH_URL="$val" ;;
      LAB_EXPORT_HEALTH_URL) EXPORT_HEALTH_URL="$val" ;;
      LAB_EXPORT_PNG_URL) EXPORT_PNG_URL="$val" ;;
      LAB_STAGING_OWNER) EXPECTED_STAGING_OWNER="$val" ;;
      *)
        echo "[ERRO] Chave não permitida em '${conf_file}': '${key}'." >&2
        return 1
        ;;
    esac
  done < "$conf_file"

  if [[ -z "$BASE_DIR" || "$BASE_DIR" == "/opt/territorios" || "$BASE_DIR" == "/opt/territorios/"* ]]; then
    echo "[ERRO] Isolamento violado: configuração de laboratório não pode apontar para /opt/territorios ('${BASE_DIR}')." >&2
    return 1
  fi
  EXECUTION_CONTEXT="lab"
  return 0
}

if (( STRICT_PRIVILEGED == 1 )); then
  export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  # Produção fixa como root; laboratório privilegiado somente via /etc/territorios/lab.conf root-owned (nunca via env do usuário)
  if (( EUID == 0 )) && [[ -e "/etc/territorios/lab.conf" || -L "/etc/territorios/lab.conf" ]]; then
    BASE_DIR=""
    STAGING_INCOMING_DIR=""
    PUBLIC_URL="http://127.0.0.1:18090/territorios/"
    WEB_HEALTH_URL="http://127.0.0.1:18090/healthz"
    EXPORT_HEALTH_URL="http://127.0.0.1:18092/healthz"
    EXPORT_PNG_URL="http://127.0.0.1:18090/api/export-png?type=sintese&territorio=bahia&modo=normal&theme=light"
    load_trusted_lab_config "/etc/territorios/lab.conf" || exit 1
    [[ -n "$STAGING_INCOMING_DIR" ]] || STAGING_INCOMING_DIR="${BASE_DIR}/.staging-incoming"
  else
    EXECUTION_CONTEXT="production"
    BASE_DIR="/opt/territorios"
    STAGING_INCOMING_DIR="/opt/territorios/.staging-incoming"
    PUBLIC_URL="https://observatoriocti.secti.ba.gov.br/territorios/"
    WEB_HEALTH_URL="http://127.0.0.1:18090/healthz"
    EXPORT_HEALTH_URL="http://127.0.0.1:18092/healthz"
    EXPORT_PNG_URL="http://127.0.0.1:18090/api/export-png?type=sintese&territorio=bahia&modo=normal&theme=light"
  fi
else
  if [[ -n "${TERRITORIOS_LAB_CONF:-}" ]]; then
    BASE_DIR=""
    STAGING_INCOMING_DIR=""
    PUBLIC_URL="http://127.0.0.1:18090/territorios/"
    WEB_HEALTH_URL="http://127.0.0.1:18090/healthz"
    EXPORT_HEALTH_URL="http://127.0.0.1:18092/healthz"
    EXPORT_PNG_URL="http://127.0.0.1:18090/api/export-png?type=sintese&territorio=bahia&modo=normal&theme=light"
    load_trusted_lab_config "${TERRITORIOS_LAB_CONF}" || exit 1
    [[ -n "$STAGING_INCOMING_DIR" ]] || STAGING_INCOMING_DIR="${BASE_DIR}/.staging-incoming"
  else
    BASE_DIR="${TERRITORIOS_BASE_DIR:-/opt/territorios}"
    STAGING_INCOMING_DIR="${TERRITORIOS_STAGING_INCOMING_DIR:-${BASE_DIR}/.staging-incoming}"
    PUBLIC_URL="${TERRITORIOS_PUBLIC_URL:-https://observatoriocti.secti.ba.gov.br/territorios/}"
    WEB_HEALTH_URL="${TERRITORIOS_WEB_HEALTH_URL:-http://127.0.0.1:18090/healthz}"
    EXPORT_HEALTH_URL="${TERRITORIOS_EXPORT_HEALTH_URL:-http://127.0.0.1:18092/healthz}"
    EXPORT_PNG_URL="${TERRITORIOS_EXPORT_PNG_URL:-http://127.0.0.1:18090/api/export-png?type=sintese&territorio=bahia&modo=normal&theme=light}"
    EXPECTED_STAGING_OWNER="${TERRITORIOS_EXPECTED_STAGING_OWNER:-$(id -un 2>/dev/null || echo 'secti-gustavo')}"
  fi
fi

COMPOSE_FILE="${BASE_DIR}/docker-compose.yml"
ENV_FILE="${BASE_DIR}/.env"
HIST_DIR="${BASE_DIR}/.deploy-history"
CTX_HIST_DIR="${HIST_DIR}/contexts"
STACK_FILE="${HIST_DIR}/deploy_stack.log"
HISTORY_FILE="${HIST_DIR}/history.log"
LOCK_FILE="${BASE_DIR}/.deploy.lock"

ACTION=""
TARGET=""
STAGING_DIR=""
STAGING_ID=""
STAGING_MODE=""
EXPECTED_STREAM_SHA256=""
EXPECTED_STREAM_SIZE=""
MAX_STREAM_BYTES="${TERRITORIOS_MAX_STREAM_BYTES:-104857600}"
MAX_TAR_ENTRIES="${TERRITORIOS_MAX_TAR_ENTRIES:-5000}"
MAX_TAR_DIRS="${TERRITORIOS_MAX_TAR_DIRS:-1000}"
MAX_TAR_FILES="${TERRITORIOS_MAX_TAR_FILES:-4000}"
MAX_TAR_MEMBER_BYTES="${TERRITORIOS_MAX_TAR_MEMBER_BYTES:-67108864}"
MAX_TAR_TOTAL_BYTES="${TERRITORIOS_MAX_TAR_TOTAL_BYTES:-268435456}"
MAX_TAR_PATH_LEN="${TERRITORIOS_MAX_TAR_PATH_LEN:-512}"
MAX_TAR_NAME_LEN="${TERRITORIOS_MAX_TAR_NAME_LEN:-255}"
if (( STRICT_PRIVILEGED == 1 )); then
  MAX_STREAM_BYTES="104857600"
  MAX_TAR_ENTRIES="5000"
  MAX_TAR_DIRS="1000"
  MAX_TAR_FILES="4000"
  MAX_TAR_MEMBER_BYTES="67108864"
  MAX_TAR_TOTAL_BYTES="268435456"
  MAX_TAR_PATH_LEN="512"
  MAX_TAR_NAME_LEN="255"
fi
SEEN_TARGET=0
SEEN_STAGING=0
SEEN_STAGING_ID=0
SEEN_STREAM_TAR=0
SEEN_SHA256=0
SEEN_SIZE=0
_ts_base="$(date '+%Y%m%d-%H%M%S')"
_ts_ms="$(date '+%3N' 2>/dev/null || true)"
[[ "$_ts_ms" =~ ^[0-9]{3}$ ]] || _ts_ms="000"
TS="${_ts_base}-${_ts_ms}-$(printf '%04x%04x' "$RANDOM" "$RANDOM")"

log()  { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
warn() { printf '[%s] [AVISO] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >&2; }
err()  { printf '[%s] [ERRO] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >&2; }

usage() {
  cat <<'EOF'
Uso (frontend-only):
  remote-deploy.sh deploy --target web --stream-tar --sha256 <64-hex> --size <bytes>
  remote-deploy.sh rollback
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    deploy|rollback)
      if [[ -n "$ACTION" ]]; then
        err "Ação duplicada ou conflitante: '$1' (já informado: '$ACTION')."
        usage
        exit 2
      fi
      ACTION="$1"
      shift
      ;;
    --target)
      if (( SEEN_TARGET == 1 )); then
        err "Flag --target duplicada."
        exit 2
      fi
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == --* ]]; then
        err "Valor ausente para --target."
        exit 2
      fi
      TARGET="$2"
      SEEN_TARGET=1
      shift 2
      ;;
    --staging)
      if (( STRICT_PRIVILEGED == 1 )); then
        err "Flag --staging não permitida em modo privilegiado; utilize --stream-tar ou --staging-id <ID>."
        exit 2
      fi
      if (( SEEN_STAGING == 1 || SEEN_STAGING_ID == 1 || SEEN_STREAM_TAR == 1 )); then
        err "Flag --staging duplicada ou conflitante."
        exit 2
      fi
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == --* ]]; then
        err "Valor ausente para --staging."
        exit 2
      fi
      STAGING_DIR="$2"
      STAGING_MODE="dir"
      SEEN_STAGING=1
      shift 2
      ;;
    --staging-id)
      if (( SEEN_STAGING_ID == 1 || SEEN_STAGING == 1 || SEEN_STREAM_TAR == 1 )); then
        err "Flag --staging-id duplicada ou conflitante."
        exit 2
      fi
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == --* ]]; then
        err "Valor ausente para --staging-id."
        exit 2
      fi
      STAGING_ID="$2"
      STAGING_MODE="id"
      SEEN_STAGING_ID=1
      shift 2
      ;;
    --stream-tar)
      if (( SEEN_STREAM_TAR == 1 || SEEN_STAGING == 1 || SEEN_STAGING_ID == 1 )); then
        err "Flag --stream-tar duplicada ou conflitante."
        exit 2
      fi
      STAGING_MODE="stream"
      SEEN_STREAM_TAR=1
      shift
      ;;
    --sha256)
      if (( SEEN_SHA256 == 1 )); then
        err "Flag --sha256 duplicada."
        exit 2
      fi
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == --* ]]; then
        err "Valor ausente para --sha256."
        exit 2
      fi
      EXPECTED_STREAM_SHA256="$2"
      SEEN_SHA256=1
      shift 2
      ;;
    --size)
      if (( SEEN_SIZE == 1 )); then
        err "Flag --size duplicada."
        exit 2
      fi
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" == --* ]]; then
        err "Valor ausente para --size."
        exit 2
      fi
      EXPECTED_STREAM_SIZE="$2"
      SEEN_SIZE=1
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      err "Argumento desconhecido ou posicional inesperado: $1"
      usage
      exit 2
      ;;
  esac
done

if [[ -z "$ACTION" ]]; then
  err "Informe a ação: deploy ou rollback."
  usage
  exit 2
fi

if [[ "$ACTION" == "deploy" ]]; then
  if (( SEEN_TARGET != 1 )) || [[ "$TARGET" != "web" ]]; then
    err "Target inválido ou não autorizado: '$TARGET'. Somente 'web' (frontend-only) é permitido."
    exit 2
  fi
  if (( SEEN_STREAM_TAR == 1 )); then
    if (( SEEN_SHA256 != 1 || SEEN_SIZE != 1 )); then
      err "Modo --stream-tar exige --sha256 <64-hex> e --size <bytes>."
      exit 2
    fi
    if [[ ! "$EXPECTED_STREAM_SHA256" =~ ^[0-9a-f]{64}$ ]]; then
      err "Digest SHA-256 inválido para --stream-tar: '$EXPECTED_STREAM_SHA256'."
      exit 2
    fi
    if [[ ! "$EXPECTED_STREAM_SIZE" =~ ^[1-9][0-9]{0,9}$ ]] || (( EXPECTED_STREAM_SIZE > MAX_STREAM_BYTES )); then
      err "Tamanho inválido ou acima do limite (${MAX_STREAM_BYTES} bytes) para --stream-tar: '$EXPECTED_STREAM_SIZE'."
      exit 2
    fi
  else
    if (( SEEN_SHA256 == 1 || SEEN_SIZE == 1 )); then
      err "Flags --sha256 e --size só são permitidas com --stream-tar."
      exit 2
    fi
    if (( STRICT_PRIVILEGED == 1 )); then
      err "Modo privilegiado frontend-only exige --stream-tar --sha256 <64-hex> --size <bytes>."
      exit 2
    else
      if (( SEEN_STAGING_ID != 1 && SEEN_STAGING != 1 )); then
        err "Parâmetro obrigatório --stream-tar, --staging-id (ou --staging em laboratório) ausente para deploy."
        exit 2
      fi
    fi
    if (( SEEN_STAGING_ID == 1 )); then
      if [[ ! "$STAGING_ID" =~ ^[0-9]{8}-[0-9]{6}-[0-9]{3}-[0-9a-f]{8}$ ]]; then
        err "ID de staging inválido: '$STAGING_ID'. Formato esperado: YYYYMMDD-HHMMSS-mmm-xxxxxxxx."
        exit 2
      fi
      STAGING_DIR="${STAGING_INCOMING_DIR}/${STAGING_ID}"
    elif [[ -z "$STAGING_DIR" ]]; then
      err "Parâmetro obrigatório --staging ausente para deploy."
      exit 2
    fi
  fi
elif [[ "$ACTION" == "rollback" ]]; then
  if (( SEEN_TARGET == 1 || SEEN_STAGING == 1 || SEEN_STAGING_ID == 1 || SEEN_STREAM_TAR == 1 || SEEN_SHA256 == 1 || SEEN_SIZE == 1 )); then
    err "Parâmetros extras não são permitidos no rollback manual."
    exit 2
  fi
fi

validate_ancestor_chain_root() {
  local target_path="$1"
  local label="$2"
  local check_leaf_mode="${3:-1}"
  [[ -n "$target_path" && "$target_path" == /* ]] || { err "Caminho absoluto obrigatório para ${label}: '${target_path}'."; return 1; }

  python3 - "$target_path" "$label" "$check_leaf_mode" <<'PY'
import os, stat, sys

target_path, label, check_leaf_s = sys.argv[1:4]
check_leaf = (check_leaf_s == "1")
norm = os.path.normpath(target_path)
parts = [p for p in norm.split("/") if p]

cur = "/"
paths = [cur]
for p in parts:
    cur = "/" + p if cur == "/" else cur + "/" + p
    paths.append(cur)

for idx, p in enumerate(paths):
    is_leaf = (idx == len(paths) - 1)
    try:
        st = os.lstat(p)
    except OSError as exc:
        raise SystemExit(f"Falha ao inspecionar {label} em '{p}': {exc}")
    if stat.S_ISLNK(st.st_mode):
        raise SystemExit(f"Link simbólico proibido na cadeia de confiança de {label}: '{p}'")
    if not is_leaf or check_leaf:
        if not stat.S_ISDIR(st.st_mode):
            raise SystemExit(f"Esperado diretório real na cadeia de confiança de {label}: '{p}'")
    else:
        if not stat.S_ISREG(st.st_mode):
            raise SystemExit(f"Esperado arquivo regular na folha de {label}: '{p}'")
    if st.st_uid != 0:
        raise SystemExit(f"Proprietário inválido em {label} ('{p}'): uid={st.st_uid}, esperado 0 (root)")
    if (st.st_mode & 0o6022) != 0:
        raise SystemExit(f"Permissões inseguras (escrita grupo/outros ou setuid/setgid) em {label} ('{p}'): {oct(stat.S_IMODE(st.st_mode))}")
PY
}

if (( EUID == 0 )); then
  _self_exec="${BASH_SOURCE[0]}"
  if [[ "$_self_exec" != /* ]]; then
    _self_exec="$(cd -P "$(dirname -- "$_self_exec")" 2>/dev/null && pwd -P)/$(basename -- "$_self_exec")"
  fi
  validate_ancestor_chain_root "$_self_exec" "executor remoto" 0 || exit 1
  validate_ancestor_chain_root "$BASE_DIR" "BASE_DIR" 1 || exit 1
fi

cd "$BASE_DIR"
if [[ -L "$BASE_DIR" || ! -d "$BASE_DIR" ]]; then
  err "Diretório base inválido ou simbólico: '${BASE_DIR}'."
  exit 1
fi
if [[ -L "$HIST_DIR" ]] || { [[ -e "$HIST_DIR" ]] && [[ ! -d "$HIST_DIR" ]]; }; then
  err "Diretório de histórico inválido ou simbólico: '${HIST_DIR}'."
  exit 1
fi
mkdir -p "$HIST_DIR" "$CTX_HIST_DIR"
if [[ -L "$HIST_DIR" || ! -d "$HIST_DIR" || -L "$CTX_HIST_DIR" || ! -d "$CTX_HIST_DIR" ]]; then
  err "Estrutura de histórico inválida ou simbólica em '${HIST_DIR}'."
  exit 1
fi
if (( EUID == 0 )); then
  chown 0:0 "$HIST_DIR" "$CTX_HIST_DIR" || { err "Falha ao definir proprietário root em '${HIST_DIR}'."; exit 1; }
  chmod 700 "$HIST_DIR" "$CTX_HIST_DIR" || { err "Falha ao definir permissões restritas em '${HIST_DIR}'."; exit 1; }
fi

if [[ ! -f "$COMPOSE_FILE" ]]; then
  err "Arquivo não encontrado: $COMPOSE_FILE"
  exit 1
fi

if [[ ! -f "$ENV_FILE" ]]; then
  err "Arquivo .env não encontrado: $ENV_FILE"
  exit 1
fi

TRUSTED_COMPOSE_FILE=""
ACTIVE_COMPOSE_FILE="$COMPOSE_FILE"

verify_and_snapshot_privileged_files() {
  local snap_dst="${1:-}"
  local self_path="${BASH_SOURCE[0]}"
  if [[ "$self_path" != /* ]]; then
    self_path="$(cd -P "$(dirname -- "$self_path")" 2>/dev/null && pwd -P)/$(basename -- "$self_path")"
  fi

  validate_ancestor_chain_root "$self_path" "executor remoto" 0 || return 1
  validate_ancestor_chain_root "$BASE_DIR" "BASE_DIR" 1 || return 1
  validate_ancestor_chain_root "$HIST_DIR" "HIST_DIR" 1 || return 1
  validate_ancestor_chain_root "$CTX_HIST_DIR" "CTX_HIST_DIR" 1 || return 1

  python3 - "$COMPOSE_FILE" "$ENV_FILE" "$snap_dst" <<'PY'
import os, stat, sys

compose_path, env_path, snap_dst = sys.argv[1:4]
nofollow = getattr(os, "O_NOFOLLOW", 0)

def verify_root_reg_fd(path, label):
    try:
        fd = os.open(path, os.O_RDONLY | nofollow)
    except OSError as exc:
        raise SystemExit(f"Falha ao abrir com O_NOFOLLOW {label} ('{path}'): {exc}")
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise SystemExit(f"{label} não é arquivo regular: '{path}'")
        if st.st_uid != 0:
            raise SystemExit(f"Proprietário inválido em {label} ('{path}'): uid={st.st_uid}, esperado 0 (root)")
        if (st.st_mode & 0o6022) != 0:
            raise SystemExit(f"Permissões inseguras (escrita grupo/outros ou setuid/setgid) em {label} ('{path}'): {oct(stat.S_IMODE(st.st_mode))}")
        data = b""
        if label == "COMPOSE_FILE":
            chunks = []
            while True:
                b = os.read(fd, 65536)
                if not b:
                    break
                chunks.append(b)
            data = b"".join(chunks)
        return data
    finally:
        os.close(fd)

compose_bytes = verify_root_reg_fd(compose_path, "COMPOSE_FILE")
verify_root_reg_fd(env_path, "ENV_FILE")

if snap_dst:
    out_fd = os.open(snap_dst, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        view = memoryview(compose_bytes)
        written = 0
        while written < len(view):
            written += os.write(out_fd, view[written:])
        os.fsync(out_fd)
    finally:
        os.close(out_fd)
PY
}

ensure_trusted_execution_chain() {
  local want_snap="${1:-0}"
  if (( EUID != 0 )); then
    ACTIVE_COMPOSE_FILE="$COMPOSE_FILE"
    return 0
  fi
  if [[ "$want_snap" == "1" ]]; then
    if [[ -n "$TRUSTED_COMPOSE_FILE" && -f "$TRUSTED_COMPOSE_FILE" ]]; then
      rm -f -- "$TRUSTED_COMPOSE_FILE" || true
    fi
    TRUSTED_COMPOSE_FILE="${HIST_DIR}/.compose.${TS}.$$.$RANDOM.yml"
    verify_and_snapshot_privileged_files "$TRUSTED_COMPOSE_FILE" || return 1
    ACTIVE_COMPOSE_FILE="$TRUSTED_COMPOSE_FILE"
  else
    verify_and_snapshot_privileged_files "" || return 1
  fi
  return 0
}

if (( EUID == 0 )); then
  ensure_trusted_execution_chain 0 || exit 1
fi

# Trava de concorrência para impedir dois deploys/rollbacks simultâneos
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  err "Outra operação de deploy ou rollback já está em execução ($LOCK_FILE)."
  exit 1
fi

check_docker_access() {
  if ! docker info >/dev/null 2>&1; then
    err "Usuário atual ($(id -un 2>/dev/null || echo 'desconhecido')) não possui permissão para executar Docker."
    err "Dependência operacional: solicite ao administrador da VPS um mecanismo de privilégio restrito (sem adicionar ao grupo docker nem abrir o socket) limitado aos comandos de /opt/territorios/docker-compose.yml."
    return 1
  fi
  return 0
}

ROLLBACK_ARMED=0
ROLLBACK_RUNNING=0
MANUAL_ROLLBACK_ARMED=0
MANUAL_ROLLBACK_PHASE=""
STAGING_CLEANED=0
PRE_DEPLOY_STACK_BAK=""
PRE_DEPLOY_STACK_EXISTED=0
MRB_TARGET=""
MRB_SERVICES=""
MRB_CURR_W=""
MRB_CURR_E=""
MRB_UPD_W=""
MRB_UPD_E=""
MRB_PRE_ENV_BAK=""
MRB_PRE_CTX_DIR=""
MRB_PRE_STACK_BAK=""
ENV_BACKUP_FILE=""
CTX_BACKUP_DIR=""
PREV_WEB_TAG=""
PREV_EXPORT_TAG=""
NEW_WEB_TAG=""
NEW_EXPORT_TAG=""
AFFECTED_SERVICES=""
TMP_WEB_PREP=""
TMP_EXPORT_PREP=""
INGEST_DIR=""
CLAIM_DIR=""
STREAM_DIR=""
SWAPPED_WEB_DIR=""
SWAPPED_EXPORT_DIR=""

is_safe_base_child() {
  local p="$1"
  local expected_prefix="$2"
  [[ -n "$p" && ! -L "$p" && -d "$p" ]] || return 1
  local leaf parent canon_parent canon_base
  leaf="$(basename -- "$p")" || return 1
  parent="$(dirname -- "$p")" || return 1
  [[ "$leaf" == "${expected_prefix}"* ]] || return 1
  canon_base="$(cd -P "$BASE_DIR" 2>/dev/null && pwd -P)" || return 1
  canon_parent="$(cd -P "$parent" 2>/dev/null && pwd -P)" || return 1
  [[ -n "$canon_base" && "$canon_parent" == "$canon_base" ]]
}

cleanup_temp_preps() {
  if [[ -n "$TMP_WEB_PREP" ]] && is_safe_base_child "$TMP_WEB_PREP" "web.new.${TS}"; then
    rm -rf -- "$TMP_WEB_PREP" || warn "Falha ao remover diretório temporário '${TMP_WEB_PREP}'."
  fi
  if [[ -n "$TMP_EXPORT_PREP" ]] && is_safe_base_child "$TMP_EXPORT_PREP" "export.new.${TS}"; then
    rm -rf -- "$TMP_EXPORT_PREP" || warn "Falha ao remover diretório temporário '${TMP_EXPORT_PREP}'."
  fi
  if [[ -n "$INGEST_DIR" && ! -L "$INGEST_DIR" && -d "$INGEST_DIR" && "$INGEST_DIR" == "${HIST_DIR}/.ingest."* ]]; then
    rm -rf -- "$INGEST_DIR" || warn "Falha ao remover diretório de ingestão '${INGEST_DIR}'."
    INGEST_DIR=""
  fi
  if [[ -n "$CLAIM_DIR" && ! -L "$CLAIM_DIR" && -d "$CLAIM_DIR" && "$CLAIM_DIR" == "${HIST_DIR}/.claim."* ]]; then
    if (( EUID == 0 )) && command -v chattr >/dev/null 2>&1; then
      chattr -R -i -- "$CLAIM_DIR" 2>/dev/null || true
    fi
    rm -rf -- "$CLAIM_DIR" || warn "Falha ao remover diretório reivindicado '${CLAIM_DIR}'."
    CLAIM_DIR=""
  fi
  if [[ -n "$STREAM_DIR" && ! -L "$STREAM_DIR" && -d "$STREAM_DIR" && "$STREAM_DIR" == "${HIST_DIR}/.stream."* ]]; then
    rm -rf -- "$STREAM_DIR" || warn "Falha ao remover diretório de recepção '${STREAM_DIR}'."
    STREAM_DIR=""
  fi
  if [[ -n "$TRUSTED_COMPOSE_FILE" && ! -L "$TRUSTED_COMPOSE_FILE" && -f "$TRUSTED_COMPOSE_FILE" && "$TRUSTED_COMPOSE_FILE" == "${HIST_DIR}/.compose."* ]]; then
    rm -f -- "$TRUSTED_COMPOSE_FILE" || true
    TRUSTED_COMPOSE_FILE=""
  fi
}

cleanup_swapped_dirs() {
  if [[ -n "$SWAPPED_WEB_DIR" ]] && is_safe_base_child "$SWAPPED_WEB_DIR" "web.swapped.${TS}"; then
    rm -rf -- "$SWAPPED_WEB_DIR" || warn "Falha ao remover diretório trocado '${SWAPPED_WEB_DIR}'."
  fi
  if [[ -n "$SWAPPED_EXPORT_DIR" ]] && is_safe_base_child "$SWAPPED_EXPORT_DIR" "export.swapped.${TS}"; then
    rm -rf -- "$SWAPPED_EXPORT_DIR" || warn "Falha ao remover diretório trocado '${SWAPPED_EXPORT_DIR}'."
  fi
}

cleanup_on_exit() {
  local rc=$?
  # Nunca aciona rollback de produção quando ROLLBACK_ARMED=0; limpa apenas temporários e staging desta execução
  if (( ROLLBACK_ARMED == 0 && MANUAL_ROLLBACK_ARMED == 0 && ROLLBACK_RUNNING == 0 )); then
    cleanup_temp_preps
    if [[ "$ACTION" == "deploy" ]]; then
      cleanup_staging_self
    fi
  fi
  exit "$rc"
}

trap cleanup_on_exit EXIT

on_signal() {
  local sig_name="$1"
  local sig_code="$2"
  # Bloqueia sinais subsequentes durante recuperação crítica para evitar interrupção parcial
  trap '' TERM INT
  err "Sinal ${sig_name} recebido durante a execução (fase_manual='${MANUAL_ROLLBACK_PHASE:-nenhuma}')."
  if (( ROLLBACK_RUNNING == 1 )); then
    err "AVISO CRÍTICO: Sinal ${sig_name} recebido durante recuperação já em andamento; backups preservados."
    exit "$sig_code"
  fi
  if (( ROLLBACK_ARMED == 1 )); then
    rollback_on_error "$sig_code"
  fi
  if (( MANUAL_ROLLBACK_ARMED == 1 )); then
    recover_manual_rollback "$sig_code"
  fi
  exit "$sig_code"
}

trap 'on_signal TERM 143' TERM
trap 'on_signal INT 130' INT

read_env_var() {
  local key="$1"
  local env_src="${2:-$ENV_FILE}"
  awk -v k="$key" '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
      pos = index($0, "=")
      if (pos > 0) {
        lhs = substr($0, 1, pos - 1)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", lhs)
        if (lhs == k) {
          val = substr($0, pos + 1)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
          gsub(/^["'\'']|["'\'']$/, "", val)
          print val
          exit
        }
      }
    }
  ' "$env_src"
}

verify_env_root_only_policy() {
  local env_target="$1"
  if [[ -z "$env_target" || -L "$env_target" || ! -f "$env_target" ]]; then
    err ".env ausente, simbólico ou não regular: '${env_target}'."
    return 1
  fi
  if ! command -v getfacl >/dev/null 2>&1; then
    err "Ferramenta obrigatória 'getfacl' ausente para validar política root-only do .env."
    return 1
  fi
  python3 - "$env_target" "$EUID" <<'PY'
import os, stat, subprocess, sys

p, euid = sys.argv[1], int(sys.argv[2])
st = os.lstat(p)
if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
    raise SystemExit(f"Arquivo .env não é regular: {p}")
if euid == 0 and (st.st_uid, st.st_gid) != (0, 0):
    raise SystemExit(f"Proprietário/grupo inválido em .env ('{p}'): {(st.st_uid, st.st_gid)}, esperado (0, 0)")
if stat.S_IMODE(st.st_mode) != 0o600:
    raise SystemExit(f"Modo inválido em .env ('{p}'): {oct(stat.S_IMODE(st.st_mode))}, esperado 0o600")
if hasattr(os, "listxattr"):
    acl_x = [k for k in os.listxattr(p, follow_symlinks=False) if k.startswith("system.posix_acl_")]
    if acl_x:
        raise SystemExit(f"ACL estendida residual em .env ('{p}'): {acl_x}")
facl = subprocess.check_output(["getfacl", "-p", "--omit-header", "--numeric", p], text=True).splitlines()
entries = [line.strip() for line in facl if line.strip() and not line.strip().startswith("#")]
if sorted(entries) != ["group::---", "other::---", "user::rw-"]:
    raise SystemExit(f"Entradas ACL não autorizadas em .env ('{p}'): {entries}")
PY
}

enforce_env_root_only_policy() {
  local env_target="$1"
  if [[ -z "$env_target" || -L "$env_target" || ! -f "$env_target" ]]; then
    err "Alvo inválido ao aplicar política do .env: '${env_target}'."
    return 1
  fi
  if (( EUID == 0 )); then
    chown 0:0 "$env_target" || { err "Falha ao definir proprietário root:root em '${env_target}'."; return 1; }
  fi
  chmod 600 "$env_target" || { err "Falha ao definir modo 0600 em '${env_target}'."; return 1; }
  if ! command -v setfacl >/dev/null 2>&1; then
    err "Ferramenta obrigatória 'setfacl' ausente para remover ACLs de '${env_target}'."
    return 1
  fi
  setfacl -b "$env_target" || { err "Falha ao remover ACLs estendidas em '${env_target}'."; return 1; }
  chmod 600 "$env_target" || { err "Falha ao reaplicar modo 0600 após setfacl em '${env_target}'."; return 1; }
  verify_env_root_only_policy "$env_target" || return 1
  return 0
}

update_env_atomic() {
  local new_web="${1:-}"
  local new_export="${2:-}"
  local tmp_env
  tmp_env="$(mktemp "${BASE_DIR}/.env.tmp.XXXXXX")" || return 1

  awk -v nw="$new_web" -v ne="$new_export" '
    BEGIN { found_w = 0; found_e = 0 }
    {
      if ($0 ~ /^[[:space:]]*WEB_TAG[[:space:]]*=/) {
        if (nw != "") {
          print "WEB_TAG=" nw
          found_w = 1
          next
        }
      }
      if ($0 ~ /^[[:space:]]*EXPORT_TAG[[:space:]]*=/) {
        if (ne != "") {
          print "EXPORT_TAG=" ne
          found_e = 1
          next
        }
      }
      print $0
    }
    END {
      if (nw != "" && !found_w) print "WEB_TAG=" nw
      if (ne != "" && !found_e) print "EXPORT_TAG=" ne
    }
  ' "$ENV_FILE" > "$tmp_env" || { rm -f "$tmp_env"; err "Falha ao processar atualização do .env."; return 1; }

  if [[ ! -s "$tmp_env" ]]; then
    rm -f "$tmp_env"
    err "Falha ao gerar arquivo .env temporário."
    return 1
  fi

  if ! enforce_env_root_only_policy "$tmp_env"; then
    rm -f "$tmp_env"
    err "Política root-only do .env falhou no temporário '${tmp_env}'; substituição abortada."
    return 1
  fi
  mv -f "$tmp_env" "$ENV_FILE" || { rm -f "$tmp_env"; err "Falha ao substituir .env."; return 1; }
  if ! verify_env_root_only_policy "$ENV_FILE"; then
    err "Validação pós-substituição do .env falhou em '${ENV_FILE}'."
    return 1
  fi
  return 0
}

restore_env_from_backup() {
  local bak_file="$1"
  local expected_w="$2"
  local expected_e="$3"
  local keep_pre_backup="${4:-0}"

  if [[ -z "$bak_file" || ! -f "$bak_file" || ! -s "$bak_file" ]]; then
    err "Backup do .env ausente ou vazio: '${bak_file}'."
    return 1
  fi

  local prev_w prev_e
  prev_w="$(read_env_var "WEB_TAG")" || prev_w=""
  prev_e="$(read_env_var "EXPORT_TAG")" || prev_e=""

  # Preserva cópia verificável do .env atual antes da substituição
  local pre_replace_env="${HIST_DIR}/.env.pre_restore.${TS}.$$.$RANDOM"
  if [[ -e "$pre_replace_env" ]]; then
    err "Arquivo de preservação pré-restauração já existe: '${pre_replace_env}'."
    return 1
  fi
  if ! cp -p "$ENV_FILE" "$pre_replace_env" || ! cmp -s "$ENV_FILE" "$pre_replace_env"; then
    rm -f "$pre_replace_env"
    err "Falha ao preservar cópia verificável do .env atual antes da restauração."
    return 1
  fi

  # Restaura em arquivo temporário no mesmo diretório e verifica antes da substituição
  local tmp_restore
  tmp_restore="$(mktemp "${BASE_DIR}/.env.restore.XXXXXX")" || { err "Falha ao criar temporário para restaurar .env (backup mantido em '${pre_replace_env}')."; return 1; }
  if ! cp -p "$bak_file" "$tmp_restore" || [[ ! -s "$tmp_restore" ]] || ! cmp -s "$bak_file" "$tmp_restore"; then
    rm -f "$tmp_restore"
    err "Falha ao copiar ou verificar backup do .env em '${tmp_restore}' (backup mantido em '${pre_replace_env}')."
    return 1
  fi

  if ! enforce_env_root_only_policy "$tmp_restore"; then
    rm -f "$tmp_restore"
    err "Política root-only do .env falhou em '${tmp_restore}' (backup mantido em '${pre_replace_env}')."
    return 1
  fi

  # Prepara e endurece tmp_rec ANTES de qualquer substituição do .env ativo
  local tmp_rec
  tmp_rec="$(mktemp "${BASE_DIR}/.env.recover.XXXXXX")" || {
    rm -f "$tmp_restore"
    err "CRÍTICO: Falha ao criar temporário prévio de recuperação '${tmp_rec:-.env.recover}' antes de substituir .env. Backups preservados em '${pre_replace_env}' e '${bak_file}'."
    return 1
  }
  if ! cp -p "$pre_replace_env" "$tmp_rec" || ! cmp -s "$pre_replace_env" "$tmp_rec" || ! enforce_env_root_only_policy "$tmp_rec"; then
    rm -f "$tmp_restore" "$tmp_rec"
    err "CRÍTICO: Falha ao preparar ou aplicar política root-only em '${tmp_rec}' antes da substituição; .env original mantido intacto. Backups preservados em '${pre_replace_env}' e '${bak_file}'."
    return 1
  fi

  # Pré-valida tags esperadas no backup antes de substituir o .env ativo
  local pre_w pre_e
  pre_w="$(read_env_var "WEB_TAG" "$tmp_restore")" || pre_w=""
  pre_e="$(read_env_var "EXPORT_TAG" "$tmp_restore")" || pre_e=""
  if [[ "$pre_w" != "$expected_w" || "$pre_e" != "$expected_e" ]]; then
    rm -f "$tmp_restore" "$tmp_rec"
    err "Validação pré-substituição do backup do .env falhou (WEB_TAG='${pre_w}' esperado='${expected_w}', EXPORT_TAG='${pre_e}' esperado='${expected_e}'); .env original preservado. Backups preservados em '${pre_replace_env}' e '${bak_file}'."
    return 1
  fi

  if ! mv -f "$tmp_restore" "$ENV_FILE"; then
    rm -f "$tmp_restore" "$tmp_rec"
    err "Falha ao substituir .env (backup preservado em '${pre_replace_env}')."
    return 1
  fi

  local actual_w actual_e acl_post_ok=1
  actual_w="$(read_env_var "WEB_TAG")" || actual_w=""
  actual_e="$(read_env_var "EXPORT_TAG")" || actual_e=""
  verify_env_root_only_policy "$ENV_FILE" || acl_post_ok=0

  if [[ "$actual_w" != "$expected_w" || "$actual_e" != "$expected_e" ]] || (( acl_post_ok == 0 )); then
    err "Validação pós-restauração do .env falhou (WEB_TAG='${actual_w}' esperado='${expected_w}', EXPORT_TAG='${actual_e}' esperado='${expected_e}', acl_ok=${acl_post_ok}). Tentando recuperar .env anterior a partir de '${tmp_rec}'..."
    if verify_env_root_only_policy "$tmp_rec" && cmp -s "$pre_replace_env" "$tmp_rec" && mv -f "$tmp_rec" "$ENV_FILE" && cmp -s "$pre_replace_env" "$ENV_FILE" && verify_env_root_only_policy "$ENV_FILE"; then
      local rec_w rec_e
      rec_w="$(read_env_var "WEB_TAG")" || rec_w=""
      rec_e="$(read_env_var "EXPORT_TAG")" || rec_e=""
      if [[ "$rec_w" == "$prev_w" && "$rec_e" == "$prev_e" ]]; then
        err ".env imediatamente anterior recuperado e verificado (WEB_TAG=${rec_w}, EXPORT_TAG=${rec_e}). Backups preservados em '${pre_replace_env}' e '${bak_file}'."
      else
        err "CRÍTICO: .env recuperado com tags divergentes (WEB_TAG='${rec_w}' esperado='${prev_w}', EXPORT_TAG='${rec_e}' esperado='${prev_e}'). Backups preservados em '${pre_replace_env}' e '${bak_file}'."
      fi
    else
      rm -f "$tmp_rec"
      err "CRÍTICO: Falha ao recuperar .env imediatamente anterior! Backups preservados em '${pre_replace_env}' e '${bak_file}'."
    fi
    return 1
  fi

  rm -f "$tmp_rec" || warn "Não foi possível remover temporário de recuperação '${tmp_rec}'."

  if (( keep_pre_backup == 0 )); then
    rm -f "$pre_replace_env" || warn "Não foi possível remover backup temporário '${pre_replace_env}'."
  fi
  log ".env restaurado e verificado (WEB_TAG=${actual_w}, EXPORT_TAG=${actual_e})."
  return 0
}

backup_env() {
  local suffix="$1"
  local bak_path="${HIST_DIR}/.env.bak.${TS}_${suffix}"
  if [[ -e "$bak_path" ]]; then
    err "Backup do .env já existe (colisão evitada): '${bak_path}'."
    return 1
  fi
  if ! cp -p "$ENV_FILE" "$bak_path"; then
    rm -f "$bak_path"
    err "Falha ao copiar .env para backup '${bak_path}'."
    return 1
  fi
  if [[ ! -f "$bak_path" || ! -s "$bak_path" ]] || ! cmp -s "$ENV_FILE" "$bak_path"; then
    rm -f "$bak_path"
    err "Verificação de integridade do backup do .env falhou: '${bak_path}'."
    return 1
  fi
  echo "$bak_path"
  return 0
}

generate_unique_tag() {
  local prefix="$1"
  local image_name="$2"
  local base="${prefix}-${TS}"
  local candidate="$base"
  local seq=1
  while docker image inspect "${image_name}:${candidate}" >/dev/null 2>&1; do
    candidate="${base}-${seq}"
    seq=$((seq + 1))
  done
  echo "$candidate"
  return 0
}

wait_for_healthy() {
  local container="$1"
  local timeout_sec="${2:-90}"
  local elapsed=0
  local status=""

  while (( elapsed < timeout_sec )); do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container" 2>/dev/null || echo "missing")"
    if [[ "$status" == "healthy" ]]; then
      log "Container ${container}: healthy"
      return 0
    fi
    if [[ "$status" == "unhealthy" || "$status" == "exited" || "$status" == "dead" ]]; then
      err "Container ${container} em estado inválido: ${status}"
      return 1
    fi
    sleep 3 || return 1
    elapsed=$((elapsed + 3))
  done

  err "Timeout (${timeout_sec}s) aguardando ${container} ficar healthy (último estado: ${status})."
  return 1
}

validate_stack() {
  local check_services="$1"

  if [[ "$check_services" == *"web"* ]]; then
    wait_for_healthy "territorios-web" 60 || return 1
  else
    wait_for_healthy "territorios-web" 30 || return 1
  fi

  if [[ "$check_services" == *"export"* ]]; then
    wait_for_healthy "territorios-export" 90 || return 1
  else
    wait_for_healthy "territorios-export" 30 || return 1
  fi

  log "Validando endpoint local do frontend (127.0.0.1:18090/healthz)..."
  curl -fsS --max-time 10 "$WEB_HEALTH_URL" >/dev/null || { err "Endpoint local do frontend falhou (${WEB_HEALTH_URL})."; return 1; }

  log "Validando endpoint local de exportação (127.0.0.1:18092/healthz)..."
  curl -fsS --max-time 10 "$EXPORT_HEALTH_URL" >/dev/null || { err "Endpoint local de exportação falhou (${EXPORT_HEALTH_URL})."; return 1; }

  log "Validando URL pública (${PUBLIC_URL})..."
  local pub_code
  pub_code="$(curl -fsS -o /dev/null -w '%{http_code}' --max-time 20 "$PUBLIC_URL")" || { err "Falha ao consultar URL pública (${PUBLIC_URL})."; return 1; }
  if [[ "$pub_code" != "200" ]]; then
    err "URL pública retornou HTTP ${pub_code}"
    return 1
  fi

  log "Validando fluxo real de exportação (/api/export-png?type=sintese&territorio=bahia&modo=normal&theme=light)..."
  local tmp_export
  tmp_export="$(mktemp "${HIST_DIR}/.export_check.XXXXXX.png")" || return 1
  local attempt=1
  local export_ok=0

  while (( attempt <= 3 )); do
    local meta http_code content_type
    meta="$(curl -sS --max-time 180 -o "$tmp_export" -w '%{http_code}|%{content_type}' \
      "$EXPORT_PNG_URL" || true)"
    http_code="${meta%%|*}"
    content_type="${meta#*|}"

    if [[ "$http_code" == "200" && "$content_type" == *"image/png"* ]]; then
      local bytes png_sig
      bytes="$(wc -c < "$tmp_export" | tr -d '[:space:]')" || { rm -f "$tmp_export"; return 1; }
      if (( bytes > 10240 )); then
        png_sig="$(od -An -tx1 -N8 "$tmp_export" | tr -d ' \r\n')" || { rm -f "$tmp_export"; return 1; }
        if [[ "$png_sig" == "89504e470d0a1a0a" ]]; then
          log "Exportação validada com sucesso (${bytes} bytes, ${content_type}, assinatura PNG válida)."
          export_ok=1
          break
        fi
        err "Assinatura binária PNG inválida (obtido='${png_sig}', esperado='89504e470d0a1a0a')."
        break
      fi
      err "Arquivo PNG retornado é muito pequeno (${bytes} bytes)."
      break
    elif [[ "$http_code" == "503" ]]; then
      warn "Exportação ocupada (HTTP 503), aguardando 6s (tentativa ${attempt}/3)..."
      sleep 6 || break
      attempt=$((attempt + 1))
    else
      err "Falha na validação de exportação: HTTP=${http_code}, Content-Type=${content_type}"
      break
    fi
  done

  rm -f "$tmp_export"
  if (( export_ok != 1 )); then
    return 1
  fi

  return 0
}

record_history() {
  local action_label="$1"
  local target_label="$2"
  local prev_w="$3"
  local next_w="$4"
  local prev_e="$5"
  local next_e="$6"
  local result="$7"
  if ! printf '%s | %-22s | %-6s | web:%s->%s | export:%s->%s | %s\n' \
    "$(date '+%Y-%m-%d %H:%M:%S')" "$action_label" "$target_label" \
    "$prev_w" "$next_w" "$prev_e" "$next_e" "$result" >> "$HISTORY_FILE"; then
    warn "Falha ao gravar registro no histórico (${HISTORY_FILE})."
    return 1
  fi
  return 0
}

validate_stack_record() {
  local line="$1"
  if [[ -z "$line" ]]; then
    err "Registro vazio na pilha."
    return 1
  fi
  if ! printf '%s\n' "$line" | awk -F'|' 'NF != 6 { exit 1 }'; then
    err "Registro malformado na pilha (número de campos inválido): '${line}'."
    return 1
  fi
  local r_ts r_tgt r_pw r_nw r_pe r_ne
  IFS='|' read -r r_ts r_tgt r_pw r_nw r_pe r_ne <<< "$line"
  if [[ ! "$r_ts" =~ ^[0-9]{8}-[0-9]{6}-[0-9]{3}-[0-9a-f]{8}$ ]]; then
    err "Timestamp inválido no registro da pilha: '${r_ts}'."
    return 1
  fi
  if [[ "$r_tgt" != "web" ]]; then
    err "Target inválido ou não autorizado no registro da pilha (somente web): '${r_tgt}'."
    return 1
  fi
  local tag_val
  for tag_val in "$r_pw" "$r_nw" "$r_pe" "$r_ne"; do
    if [[ -z "$tag_val" || ! "$tag_val" =~ ^[A-Za-z0-9._-]+$ ]]; then
      err "Tag inválida ou vazia no registro da pilha: '${tag_val}'."
      return 1
    fi
  done
  return 0
}

validate_stack_file_target() {
  if [[ -L "$HIST_DIR" || ! -d "$HIST_DIR" ]]; then
    err "Diretório de histórico inválido ou simbólico: '${HIST_DIR}'."
    return 1
  fi
  if [[ -L "$STACK_FILE" ]]; then
    err "Arquivo da pilha é um link simbólico (rejeitado por segurança): '${STACK_FILE}'."
    return 1
  fi
  if [[ -e "$STACK_FILE" && ! -f "$STACK_FILE" ]]; then
    err "Destino da pilha não é um arquivo regular (diretório, FIFO, socket ou especial rejeitado): '${STACK_FILE}'."
    return 1
  fi
  return 0
}

restore_stack_snapshot() {
  if (( PRE_DEPLOY_STACK_EXISTED == 1 )); then
    if [[ -n "$PRE_DEPLOY_STACK_BAK" && -f "$PRE_DEPLOY_STACK_BAK" ]]; then
      if ! cmp -s "$PRE_DEPLOY_STACK_BAK" "$STACK_FILE" 2>/dev/null; then
        restore_stack_atomic "$PRE_DEPLOY_STACK_BAK" || return 1
      fi
    else
      err "Snapshot pré-deploy da pilha ausente: '${PRE_DEPLOY_STACK_BAK}'."
      return 1
    fi
  else
    if [[ -e "$STACK_FILE" ]]; then
      if [[ -f "$STACK_FILE" && ! -L "$STACK_FILE" ]]; then
        rm -f -- "$STACK_FILE" || { err "Falha ao remover pilha órfã '${STACK_FILE}'."; return 1; }
      else
        err "Destino da pilha em estado inválido durante restauração de snapshot: '${STACK_FILE}'."
        return 1
      fi
    fi
  fi
  return 0
}

replace_stack_file_atomic() {
  local src_tmp="$1"
  local expected_ref="$2"
  local context_msg="${3:-}"

  if ! validate_stack_file_target; then
    rm -f "$src_tmp"
    return 1
  fi

  if ! mv -fT -- "$src_tmp" "$STACK_FILE"; then
    rm -f "$src_tmp"
    err "Falha ao substituir atomicamente a pilha (${STACK_FILE})${context_msg}."
    return 1
  fi

  if [[ -L "$STACK_FILE" || ! -f "$STACK_FILE" ]]; then
    err "Verificação pós-substituição da pilha falhou: '${STACK_FILE}' não é arquivo regular${context_msg}."
    return 1
  fi

  if [[ -n "$expected_ref" ]] && ! cmp -s "$expected_ref" "$STACK_FILE"; then
    err "Verificação integral pós-substituição da pilha falhou (${STACK_FILE})${context_msg}."
    return 1
  fi

  return 0
}

append_stack_atomic() {
  local entry="$1"
  validate_stack_record "$entry" || return 1
  validate_stack_file_target || return 1

  local tmp_stack expected_copy
  tmp_stack="$(mktemp "${HIST_DIR}/stack.tmp.XXXXXX")" || return 1
  expected_copy="$(mktemp "${HIST_DIR}/stack.expected.XXXXXX")" || { rm -f "$tmp_stack"; return 1; }

  if [[ -f "$STACK_FILE" ]]; then
    cat "$STACK_FILE" > "$tmp_stack" || { rm -f "$tmp_stack" "$expected_copy"; err "Falha ao ler pilha existente (${STACK_FILE})."; return 1; }
  fi

  printf '%s\n' "$entry" >> "$tmp_stack" || { rm -f "$tmp_stack" "$expected_copy"; err "Falha ao gravar novo registro na pilha temporária."; return 1; }

  if [[ ! -s "$tmp_stack" ]] || [[ "$(tail -n 1 "$tmp_stack")" != "$entry" ]]; then
    rm -f "$tmp_stack" "$expected_copy"
    err "Verificação da pilha temporária falhou antes da substituição atômica."
    return 1
  fi

  if ! cp -p "$tmp_stack" "$expected_copy" || ! cmp -s "$tmp_stack" "$expected_copy"; then
    rm -f "$tmp_stack" "$expected_copy"
    err "Falha ao preparar cópia de verificação da pilha temporária."
    return 1
  fi

  if ! replace_stack_file_atomic "$tmp_stack" "$expected_copy"; then
    rm -f "$expected_copy"
    return 1
  fi
  rm -f "$expected_copy"
  return 0
}

pop_stack_atomic() {
  validate_stack_file_target || return 1
  if [[ ! -f "$STACK_FILE" || ! -s "$STACK_FILE" ]]; then
    err "Pilha ausente ou vazia para remoção do topo: '${STACK_FILE}'."
    return 1
  fi

  local orig_copy expected_file tmp_stack
  orig_copy="$(mktemp "${HIST_DIR}/stack.orig.XXXXXX")" || { err "Falha ao criar cópia verificável da pilha."; return 1; }
  if ! cp -p "$STACK_FILE" "$orig_copy" || ! cmp -s "$STACK_FILE" "$orig_copy"; then
    rm -f "$orig_copy"
    err "Falha ao preservar cópia verificável da pilha original."
    return 1
  fi

  # Rejeita pilha sem newline final (evita leitura/contagem ambígua)
  if [[ "$(tail -c 1 "$orig_copy" | wc -l | tr -d '[:space:]')" != "1" ]]; then
    err "Pilha malformada (sem quebra de linha final): '${STACK_FILE}'. Backup mantido em '${orig_copy}'."
    return 1
  fi

  local total_lines
  total_lines="$(wc -l < "$orig_copy" | tr -d '[:space:]')" || { err "Falha ao contar linhas da pilha (backup mantido em '${orig_copy}')."; return 1; }
  if [[ ! "$total_lines" =~ ^[0-9]+$ ]] || (( total_lines < 1 )); then
    err "Contagem de linhas inválida na pilha ('${total_lines}'). Backup mantido em '${orig_copy}'."
    return 1
  fi

  expected_file="$(mktemp "${HIST_DIR}/stack.expected.XXXXXX")" || { err "Falha ao criar arquivo esperado da pilha (backup mantido em '${orig_copy}')."; return 1; }
  if (( total_lines == 1 )); then
    : > "$expected_file" || { rm -f "$expected_file"; err "Falha ao gerar conteúdo esperado vazio (backup mantido em '${orig_copy}')."; return 1; }
  else
    if ! awk -v n="$total_lines" 'NR < n' "$orig_copy" > "$expected_file"; then
      rm -f "$expected_file"
      err "Falha ao gerar conteúdo esperado da pilha (backup mantido em '${orig_copy}')."
      return 1
    fi
  fi

  tmp_stack="$(mktemp "${HIST_DIR}/stack.pop.XXXXXX")" || { rm -f "$expected_file"; err "Falha ao criar arquivo temporário da pilha (backup mantido em '${orig_copy}')."; return 1; }
  if ! head -n -1 "$orig_copy" > "$tmp_stack"; then
    rm -f "$tmp_stack" "$expected_file"
    err "Falha ao gerar temporário sem a última entrada da pilha (backup mantido em '${orig_copy}')."
    return 1
  fi

  if (( total_lines > 1 )) && [[ ! -s "$tmp_stack" ]]; then
    rm -f "$tmp_stack" "$expected_file"
    err "Arquivo temporário da pilha ficou vazio inesperadamente (backup mantido em '${orig_copy}')."
    return 1
  fi

  if ! cmp -s "$tmp_stack" "$expected_file"; then
    rm -f "$tmp_stack" "$expected_file"
    err "Verificação integral do temporário da pilha falhou antes da substituição (backup mantido em '${orig_copy}')."
    return 1
  fi

  if ! replace_stack_file_atomic "$tmp_stack" "$expected_file" " (backup preservado em '${orig_copy}')"; then
    rm -f "$expected_file"
    return 1
  fi

  rm -f "$orig_copy" "$expected_file" || warn "Aviso: não foi possível remover arquivos temporários da pilha."
  return 0
}

restore_stack_atomic() {
  local bak_stack="$1"
  validate_stack_file_target || return 1
  if [[ -z "$bak_stack" || -L "$bak_stack" || ! -f "$bak_stack" ]]; then
    err "Backup da pilha ausente ou inválido: '${bak_stack}'."
    return 1
  fi
  local tmp_stack
  tmp_stack="$(mktemp "${HIST_DIR}/stack.restore.XXXXXX")" || return 1
  if ! cp -p "$bak_stack" "$tmp_stack"; then
    rm -f "$tmp_stack"
    err "Falha ao copiar backup da pilha para temporário."
    return 1
  fi
  if ! cmp -s "$bak_stack" "$tmp_stack"; then
    rm -f "$tmp_stack"
    err "Verificação pré-substituição do backup da pilha falhou."
    return 1
  fi
  if ! replace_stack_file_atomic "$tmp_stack" "$bak_stack" " (backup preservado em '${bak_stack}')"; then
    return 1
  fi
  return 0
}

canonicalize_dir() {
  local dir="$1"
  (cd -P "$dir" 2>/dev/null && pwd -P)
}

is_valid_staging_path() {
  local p="$1"
  if [[ -z "$p" || "$p" == "." || "$p" == ".." ]]; then
    return 1
  fi

  local expected_parent expected_parent_name
  if [[ "$STAGING_MODE" == "id" ]]; then
    expected_parent="$STAGING_INCOMING_DIR"
    expected_parent_name=".staging-incoming"
  else
    expected_parent="${BASE_DIR}/.staging"
    expected_parent_name=".staging"
  fi

  # Rejeita a raiz de staging se for link simbólico ou não existir como diretório real
  if [[ -L "$expected_parent" || ! -d "$expected_parent" ]]; then
    return 1
  fi

  local leaf
  leaf="$(basename -- "$p")" || return 1
  if [[ -z "$leaf" || "$leaf" == "." || "$leaf" == ".." ]]; then
    return 1
  fi
  if [[ ! "$leaf" =~ ^[A-Za-z0-9._-]+$ ]]; then
    return 1
  fi
  if [[ "$p" != "${expected_parent}/${leaf}" ]]; then
    return 1
  fi
  # Rejeita links simbólicos e garante que é diretório real filho direto da raiz autorizada
  if [[ -L "$p" || ! -d "$p" ]]; then
    return 1
  fi

  local canon_base canon_root canon_p
  canon_base="$(canonicalize_dir "$BASE_DIR")" || return 1
  canon_root="$(canonicalize_dir "$expected_parent")" || return 1
  canon_p="$(canonicalize_dir "$p")" || return 1

  if [[ -z "$canon_base" || -z "$canon_root" || -z "$canon_p" ]]; then
    return 1
  fi
  if [[ "$canon_root" != "${canon_base}/${expected_parent_name}" ]]; then
    return 1
  fi
  if [[ "$canon_p" == "$canon_base" || "$canon_p" == "$canon_root" ]]; then
    return 1
  fi
  if [[ "$canon_p" != "${canon_root}/${leaf}" ]]; then
    return 1
  fi

  return 0
}

validate_staging_tree() {
  local svc_dir="$1"
  local svc_name="$2"
  [[ -d "$svc_dir" && ! -L "$svc_dir" ]] || { err "Diretório de staging inválido ou simbólico para ${svc_name}: '${svc_dir}'."; return 1; }

  local canon_root
  canon_root="$(canonicalize_dir "$svc_dir")" || return 1
  [[ -n "$canon_root" ]] || return 1

  # Rejeita qualquer arquivo especial (FIFO, socket, device, etc.)
  local special
  special="$(find "$svc_dir" -mindepth 1 ! -type d ! -type l ! -type f -print -quit)" || return 1
  if [[ -n "$special" ]]; then
    err "Arquivo especial não permitido no staging (${svc_name}): '${special}'."
    return 1
  fi

  # Política de symlinks: rejeita links absolutos, quebrados ou que escapem da raiz do serviço no staging
  local link_path
  while IFS= read -r -d '' link_path; do
    local link_target
    link_target="$(readlink "$link_path")" || { err "Falha ao ler link simbólico no staging: '${link_path}'."; return 1; }
    if [[ "$link_target" == /* ]]; then
      err "Link simbólico absoluto não permitido no staging (${svc_name}): '${link_path}' -> '${link_target}'."
      return 1
    fi
    local link_parent resolved_target
    link_parent="$(dirname -- "$link_path")" || return 1
    resolved_target="$(cd -P "$link_parent" 2>/dev/null && realpath -e "$link_target" 2>/dev/null || true)"
    if [[ -z "$resolved_target" ]]; then
      err "Link simbólico quebrado no staging (${svc_name}): '${link_path}' -> '${link_target}'."
      return 1
    fi
    if [[ "$resolved_target" != "$canon_root" && "$resolved_target" != "${canon_root}/"* ]]; then
      err "Link simbólico escapa do diretório autorizado (${svc_name}): '${link_path}' -> '${resolved_target}'."
      return 1
    fi
  done < <(find "$svc_dir" -mindepth 1 -type l -print0)

  # Valida geração de manifesto NUL-safe (permissões, tipos e hashes legíveis)
  local tmp_man
  tmp_man="$(mktemp "${HIST_DIR}/.staging.man.XXXXXX")" || return 1
  if ! build_tree_manifest "$svc_dir" 0 > "$tmp_man" || [[ ! -s "$tmp_man" ]]; then
    rm -f "$tmp_man"
    err "Falha ao gerar manifesto recursivo de integridade para staging (${svc_name})."
    return 1
  fi
  rm -f "$tmp_man"
  return 0
}

validate_path_owner_and_mode() {
  local target_path="$1"
  local allowed_uid="$2"
  local label="$3"
  local st_uid st_mode
  st_uid="$(stat -c '%u' "$target_path" 2>/dev/null)" || { err "Falha ao inspecionar proprietário de ${label}: '${target_path}'."; return 1; }
  st_mode="$(stat -c '%a' "$target_path" 2>/dev/null)" || { err "Falha ao inspecionar permissões de ${label}: '${target_path}'."; return 1; }

  if [[ ! "$st_uid" =~ ^[0-9]+$ || ! "$st_mode" =~ ^[0-7]+$ ]]; then
    err "Metadados inválidos em ${label}: '${target_path}'."
    return 1
  fi
  if (( st_uid != 0 && st_uid != allowed_uid )); then
    err "Proprietário inválido em ${label} ('${target_path}'): uid=${st_uid}, esperado 0 ou ${allowed_uid}."
    return 1
  fi
  local mode_oct=$(( 8#$st_mode ))
  if (( (mode_oct & 06000) != 0 )); then
    err "Bits setuid/setgid não permitidos em ${label} ('${target_path}'): ${st_mode}."
    return 1
  fi
  if (( (mode_oct & 00022) != 0 )); then
    err "Permissões inseguras (escrita para grupo ou outros) em ${label} ('${target_path}'): ${st_mode}."
    return 1
  fi
  return 0
}

validate_staging_ownership_and_perms() {
  local expected_parent="$1"
  local staging_dir="$2"

  # Validação estrita em modo root/privilegiado ou quando habilitada explicitamente em testes
  if (( STRICT_PRIVILEGED != 1 )) && [[ "${TERRITORIOS_CHECK_STAGING_PERMS:-0}" != "1" ]]; then
    return 0
  fi

  local allowed_uid
  if [[ "$EXPECTED_STAGING_OWNER" =~ ^[0-9]+$ ]]; then
    allowed_uid="$EXPECTED_STAGING_OWNER"
  elif id -u "$EXPECTED_STAGING_OWNER" >/dev/null 2>&1; then
    allowed_uid="$(id -u "$EXPECTED_STAGING_OWNER")"
  else
    err "Usuário esperado do staging inexistente: '${EXPECTED_STAGING_OWNER}'."
    return 1
  fi

  if (( EUID == 0 )); then
    validate_path_owner_and_mode "$BASE_DIR" 0 "BASE_DIR" || return 1
  fi
  validate_path_owner_and_mode "$expected_parent" "$allowed_uid" "raiz de staging" || return 1
  validate_path_owner_and_mode "$staging_dir" "$allowed_uid" "diretório de staging" || return 1

  local entry
  while IFS= read -r -d '' entry; do
    validate_path_owner_and_mode "$entry" "$allowed_uid" "item de staging" || return 1
  done < <(find "$staging_dir" -mindepth 1 -print0)

  return 0
}

validate_staging() {
  if [[ -L "$BASE_DIR" || ! -d "$BASE_DIR" ]]; then
    err "Diretório base inválido ou simbólico: '${BASE_DIR}'."
    return 1
  fi

  if [[ -z "$STAGING_DIR" ]]; then
    err "Diretório de staging não informado (--staging)."
    return 1
  fi

  if ! is_valid_staging_path "$STAGING_DIR"; then
    err "Caminho de staging inválido, simbólico ou fora da área autorizada: '${STAGING_DIR}'."
    return 1
  fi

  local staging_parent
  staging_parent="$(dirname -- "$STAGING_DIR")"
  validate_staging_ownership_and_perms "$staging_parent" "$STAGING_DIR" || return 1

  # Impede presença de arquivos/diretórios operacionais protegidos no staging de entrada
  local protected_name
  for protected_name in .env docker-compose.yml .deploy-history .deploy.lock; do
    if [[ -e "${STAGING_DIR}/${protected_name}" || -L "${STAGING_DIR}/${protected_name}" || -e "${STAGING_DIR}/web/${protected_name}" || -L "${STAGING_DIR}/web/${protected_name}" || -e "${STAGING_DIR}/export/${protected_name}" || -L "${STAGING_DIR}/export/${protected_name}" ]]; then
      err "Entrada protegida não permitida no staging (${protected_name})."
      return 1
    fi
  done

  if [[ "$TARGET" == "web" || "$TARGET" == "both" ]]; then
    if [[ ! -f "${STAGING_DIR}/web/dist/index.html" || ! -f "${STAGING_DIR}/web/Dockerfile" || ! -f "${STAGING_DIR}/web/nginx.conf" ]]; then
      err "Artefatos obrigatórios de web ausentes em '${STAGING_DIR}/web/'."
      return 1
    fi
    validate_staging_tree "${STAGING_DIR}/web" "web" || return 1
  fi

  if [[ "$TARGET" == "export" || "$TARGET" == "both" ]]; then
    local f
    for f in Dockerfile .dockerignore package.json package-lock.json server.js captureReports.mjs; do
      if [[ ! -f "${STAGING_DIR}/export/${f}" ]]; then
        err "Arquivo obrigatório de export ausente em '${STAGING_DIR}/export/${f}'."
        return 1
      fi
    done
    validate_staging_tree "${STAGING_DIR}/export" "export" || return 1
  fi

  return 0
}

cleanup_staging_self() {
  if (( STAGING_CLEANED == 1 )) || [[ -z "$STAGING_DIR" ]]; then
    return 0
  fi
  # Se já foi removido legitimamente em chamada anterior, torna a operação idempotente sem falso aviso
  if [[ ! -e "$STAGING_DIR" && ! -L "$STAGING_DIR" ]]; then
    STAGING_CLEANED=1
    return 0
  fi
  if is_valid_staging_path "$STAGING_DIR"; then
    if [[ ! -L "$STAGING_DIR" && -d "$STAGING_DIR" ]]; then
      if rm -rf -- "$STAGING_DIR"; then
        STAGING_CLEANED=1
        STAGING_DIR=""
      else
        warn "Falha ao limpar diretório de staging '${STAGING_DIR}'."
      fi
    fi
  else
    warn "Limpeza de staging ignorada por segurança: caminho inválido '${STAGING_DIR}'."
  fi
  return 0
}

build_tree_manifest() {
  local root="$1"
  local excl_nm="${2:-0}"
  (
    set -o pipefail
    cd -P "$root" || return 1
    local special_found=""
    if (( excl_nm == 1 )); then
      special_found="$(find . -mindepth 1 \( -path './node_modules' -o -path './node_modules/*' \) -prune -o ! -type d ! -type l ! -type f -print -quit)" || return 1
      if [[ -n "$special_found" ]]; then
        err "Arquivo especial não permitido no contexto de build: '${special_found}'."
        return 1
      fi
      find . -mindepth 1 \( -path './node_modules' -o -path './node_modules/*' \) -prune -o -type d -printf 'D|%m|%p\0' | LC_ALL=C sort -z || return 1
      find . -mindepth 1 \( -path './node_modules' -o -path './node_modules/*' \) -prune -o -type f -printf 'P|%m|%p\0' | LC_ALL=C sort -z || return 1
      find . -mindepth 1 \( -path './node_modules' -o -path './node_modules/*' \) -prune -o -type l -print0 | LC_ALL=C sort -z | xargs -0 -r bash -c 'for p in "$@"; do printf "L|%s\0" "$p" || exit 1; readlink -z "$p" || exit 1; done' _ || return 1
      find . -mindepth 1 \( -path './node_modules' -o -path './node_modules/*' \) -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum -z || return 1
    else
      special_found="$(find . -mindepth 1 ! -type d ! -type l ! -type f -print -quit)" || return 1
      if [[ -n "$special_found" ]]; then
        err "Arquivo especial não permitido no contexto de build: '${special_found}'."
        return 1
      fi
      find . -mindepth 1 -type d -printf 'D|%m|%p\0' | LC_ALL=C sort -z || return 1
      find . -mindepth 1 -type f -printf 'P|%m|%p\0' | LC_ALL=C sort -z || return 1
      find . -mindepth 1 -type l -print0 | LC_ALL=C sort -z | xargs -0 -r bash -c 'for p in "$@"; do printf "L|%s\0" "$p" || exit 1; readlink -z "$p" || exit 1; done' _ || return 1
      find . -mindepth 1 -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum -z || return 1
    fi
  )
}

verify_context_copy() {
  local svc="$1"
  local src_dir="$2"
  local dst_dir="$3"

  [[ -d "$src_dir" && -d "$dst_dir" ]] || return 1
  local excl_src=0
  if [[ "$svc" == "export" ]]; then
    excl_src=1
  fi

  local src_manifest dst_manifest
  src_manifest="$(mktemp "${HIST_DIR}/.manifest.src.XXXXXX")" || return 1
  dst_manifest="$(mktemp "${HIST_DIR}/.manifest.dst.XXXXXX")" || { rm -f "$src_manifest"; return 1; }

  if ! build_tree_manifest "$src_dir" "$excl_src" > "$src_manifest"; then
    rm -f "$src_manifest" "$dst_manifest"
    return 1
  fi
  if ! build_tree_manifest "$dst_dir" 0 > "$dst_manifest"; then
    rm -f "$src_manifest" "$dst_manifest"
    return 1
  fi

  if [[ ! -s "$dst_manifest" ]] || ! cmp -s "$src_manifest" "$dst_manifest"; then
    rm -f "$src_manifest" "$dst_manifest"
    err "Divergência de conteúdo, estrutura, arquivos ocultos ou links simbólicos na verificação recursiva de ${svc}."
    return 1
  fi
  rm -f "$src_manifest" "$dst_manifest"

  if [[ "$svc" == "web" ]]; then
    [[ -f "${dst_dir}/Dockerfile" && -f "${dst_dir}/nginx.conf" && -f "${dst_dir}/dist/index.html" ]] || return 1
  elif [[ "$svc" == "export" ]]; then
    [[ -f "${dst_dir}/Dockerfile" && -f "${dst_dir}/package.json" && -f "${dst_dir}/server.js" ]] || return 1
  fi
  return 0
}

preserve_contexts_to_dir() {
  local tgt="$1"
  local dest_dir="$2"
  local require_sources="${3:-1}"
  local tmp_dest="${dest_dir}.tmp.${TS}.$$.$RANDOM"

  if [[ -e "$dest_dir" ]]; then
    err "Diretório de backup de contexto já existe (colisão evitada): '${dest_dir}'."
    return 1
  fi
  if [[ -e "$tmp_dest" ]]; then
    err "Diretório temporário de backup já existe: '${tmp_dest}'."
    return 1
  fi

  mkdir "$tmp_dest" || { err "Falha ao criar diretório temporário de backup: '${tmp_dest}'."; return 1; }

  if [[ "$tgt" == "web" || "$tgt" == "both" ]]; then
    if [[ -L "${BASE_DIR}/web" ]]; then
      rm -rf -- "$tmp_dest"
      err "Contexto de origem web é um link simbólico (rejeitado por segurança): '${BASE_DIR}/web'."
      return 1
    fi
    if [[ ! -d "${BASE_DIR}/web" ]]; then
      if (( require_sources == 1 )); then
        rm -rf -- "$tmp_dest"
        err "Contexto de origem ausente: '${BASE_DIR}/web'."
        return 1
      fi
    else
      mkdir "${tmp_dest}/web" || { rm -rf -- "$tmp_dest"; return 1; }
      if ! cp -a "${BASE_DIR}/web/." "${tmp_dest}/web/"; then
        rm -rf -- "$tmp_dest"
        err "Falha ao copiar contexto de web para backup temporário."
        return 1
      fi
      if (( require_sources == 1 )) && ! verify_context_copy "web" "${BASE_DIR}/web" "${tmp_dest}/web"; then
        rm -rf -- "$tmp_dest"
        err "Verificação de integridade do backup de web falhou."
        return 1
      fi
    fi
  fi

  if [[ "$tgt" == "export" || "$tgt" == "both" ]]; then
    if [[ -L "${BASE_DIR}/export" ]]; then
      rm -rf -- "$tmp_dest"
      err "Contexto de origem export é um link simbólico (rejeitado por segurança): '${BASE_DIR}/export'."
      return 1
    fi
    if [[ ! -d "${BASE_DIR}/export" ]]; then
      if (( require_sources == 1 )); then
        rm -rf -- "$tmp_dest"
        err "Contexto de origem ausente: '${BASE_DIR}/export'."
        return 1
      fi
    else
      mkdir "${tmp_dest}/export" || { rm -rf -- "$tmp_dest"; return 1; }
      local item
      while IFS= read -r -d '' item; do
        local name
        name="$(basename -- "$item")"
        [[ "$name" == "node_modules" ]] && continue
        if ! cp -a "$item" "${tmp_dest}/export/${name}"; then
          rm -rf -- "$tmp_dest"
          err "Falha ao copiar item '${name}' do contexto de export para backup temporário."
          return 1
        fi
      done < <(find "${BASE_DIR}/export" -mindepth 1 -maxdepth 1 -print0)
      if (( require_sources == 1 )) && ! verify_context_copy "export" "${BASE_DIR}/export" "${tmp_dest}/export"; then
        rm -rf -- "$tmp_dest"
        err "Verificação de integridade do backup de export falhou."
        return 1
      fi
    fi
  fi

  if [[ -e "$dest_dir" ]]; then
    rm -rf -- "$tmp_dest"
    err "Diretório de backup de destino surgiu concorrentemente: '${dest_dir}'."
    return 1
  fi

  if ! mv "$tmp_dest" "$dest_dir"; then
    rm -rf -- "$tmp_dest"
    err "Falha ao publicar atomicamente backup de contexto em '${dest_dir}'."
    return 1
  fi

  log "Backup de contexto publicado atomicamente em ${dest_dir}"
  return 0
}

preserve_previous_contexts() {
  preserve_contexts_to_dir "$TARGET" "$CTX_BACKUP_DIR" 1
}

restore_context_atomic() {
  local svc="$1"
  local backup_root="${2:-$CTX_BACKUP_DIR}"
  local phase="${3:-auto}"
  local defer_cleanup="${4:-0}"
  local backup_src="${backup_root}/${svc}"
  local target_dir="${BASE_DIR}/${svc}"
  local tmp_restore="${BASE_DIR}/${svc}.restore.${TS}_${phase}"
  local failed_dir="${BASE_DIR}/${svc}.failed.${TS}_${phase}"

  if [[ -L "$target_dir" ]]; then
    err "Diretório de contexto alvo é um link simbólico (rejeitado por segurança): '${target_dir}'."
    return 1
  fi

  if [[ ! -d "$backup_src" || -L "$backup_src" ]]; then
    err "Backup de contexto inválido ou ausente para ${svc}: '${backup_src}'."
    return 1
  fi

  if [[ -e "$tmp_restore" || -e "$failed_dir" ]]; then
    err "Diretório temporário de restauração já existe para ${svc} (${TS}_${phase})."
    return 1
  fi

  mkdir "$tmp_restore" || { err "Falha ao criar diretório temporário '${tmp_restore}'."; return 1; }
  if ! cp -a "${backup_src}/." "$tmp_restore/"; then
    rm -rf -- "$tmp_restore"
    err "Falha ao copiar backup de ${svc} para '${tmp_restore}'."
    return 1
  fi

  if [[ -d "$target_dir" ]]; then
    if ! mv "$target_dir" "$failed_dir"; then
      rm -rf -- "$tmp_restore"
      err "Falha ao mover contexto atual de ${svc} para '${failed_dir}'."
      return 1
    fi
  fi

  if ! mv "$tmp_restore" "$target_dir"; then
    err "Falha ao ativar contexto restaurado de ${svc} em '${target_dir}'. Tentando recuperar contexto imediatamente anterior..."
    if [[ -d "$failed_dir" && ! -e "$target_dir" ]]; then
      if mv "$failed_dir" "$target_dir"; then
        rm -rf -- "$tmp_restore"
        err "Contexto imediatamente anterior de ${svc} recuperado após falha de ativação."
      else
        err "CRÍTICO: Falha ao recuperar contexto imediatamente anterior de ${svc}! Diretórios preservados: '${tmp_restore}' e '${failed_dir}'."
      fi
    else
      err "CRÍTICO: Estado inconsistente na ativação de ${svc}. Diretórios preservados: '${tmp_restore}' e '${failed_dir}'."
    fi
    return 1
  fi

  # Em operações múltiplas (both), mantém failed_dir até que todos os contextos sejam ativados
  if (( defer_cleanup == 0 )) && [[ -d "$failed_dir" ]]; then
    if is_safe_base_child "$failed_dir" "${svc}.failed.${TS}_${phase}"; then
      rm -rf -- "$failed_dir" || warn "Contexto de ${svc} restaurado com sucesso, mas não foi possível remover '${failed_dir}' (preservado para diagnóstico)."
    fi
  fi

  log "Contexto de ${svc} restaurado integralmente a partir de ${backup_src}."
  return 0
}

restore_contexts_from_dir() {
  local tgt="$1"
  local backup_root="$2"
  local phase="${3:-auto}"

  if [[ "$tgt" == "web" || "$tgt" == "both" ]]; then
    restore_context_atomic "web" "$backup_root" "$phase" 1 || return 1
  fi
  if [[ "$tgt" == "export" || "$tgt" == "both" ]]; then
    restore_context_atomic "export" "$backup_root" "$phase" 1 || return 1
  fi

  # Somente após TODOS os contextos do conjunto serem ativados, limpa os .failed temporários
  local svc fd
  for svc in web export; do
    if [[ "$tgt" == "$svc" || "$tgt" == "both" ]]; then
      fd="${BASE_DIR}/${svc}.failed.${TS}_${phase}"
      if [[ -d "$fd" ]] && is_safe_base_child "$fd" "${svc}.failed.${TS}_${phase}"; then
        rm -rf -- "$fd" || warn "Não foi possível remover '${fd}' após restauração (preservado para diagnóstico)."
      fi
    fi
  done
  return 0
}

restore_previous_contexts() {
  restore_contexts_from_dir "$TARGET" "$CTX_BACKUP_DIR" "auto"
}

rollback_on_error() {
  local exit_code="${1:-$?}"
  (( exit_code == 0 )) && exit_code=1

  # Evita recursão infinita do trap ERR e protege recuperação contra TERM/INT subsequentes
  trap - ERR
  trap '' TERM INT
  if (( ROLLBACK_RUNNING == 1 )); then
    exit "$exit_code"
  fi
  ROLLBACK_RUNNING=1

  if (( ROLLBACK_ARMED == 1 )); then
    ROLLBACK_ARMED=0
    set +e
    err "Falha detectada durante o deploy (código ${exit_code}). Iniciando rollback automático transacional..."

    # ==========================================================
    # FASE A — Preservação integral do estado atualmente ativo
    # ==========================================================
    local pre_rb_w pre_rb_e
    pre_rb_w="$(read_env_var "WEB_TAG")" || pre_rb_w=""
    pre_rb_e="$(read_env_var "EXPORT_TAG")" || pre_rb_e=""

    local pre_auto_rb_env=""
    local has_pre_auto_env=0
    if pre_auto_rb_env="$(backup_env "pre_auto_rollback")"; then
      if [[ -n "$pre_auto_rb_env" && -s "$pre_auto_rb_env" && -n "$pre_rb_w" && -n "$pre_rb_e" ]]; then
        has_pre_auto_env=1
      fi
    else
      warn "Fase A: falha ao preservar backup integral do .env atual."
    fi

    local pre_auto_rb_ctx="${HIST_DIR}/.pre_auto_rollback_ctx.${TS}"
    local has_pre_auto_ctx=0
    if preserve_contexts_to_dir "$TARGET" "$pre_auto_rb_ctx" 1; then
      has_pre_auto_ctx=1
    else
      warn "Fase A: snapshot integral dos contextos atuais incompleto ou falhou."
    fi

    # ==========================================================
    # FASE B — Tentativa de restauração do estado histórico
    # ==========================================================
    local rb_step_ok=1
    if ! restore_previous_contexts; then
      err "Fase B: falha ao restaurar contexto(s) históricos."
      rb_step_ok=0
    fi

    if (( rb_step_ok == 1 )); then
      if ! restore_env_from_backup "$ENV_BACKUP_FILE" "$PREV_WEB_TAG" "$PREV_EXPORT_TAG" 1; then
        err "Fase B: falha ao restaurar arquivo .env histórico."
        rb_step_ok=0
      fi
    fi

    if (( rb_step_ok == 1 )) && [[ -n "$AFFECTED_SERVICES" ]]; then
      log "Fase B: revertendo container(s) para versões históricas (${AFFECTED_SERVICES})..."
      ensure_trusted_execution_chain 1 || { err "Fase B: falha na cadeia de confiança do Compose."; rb_step_ok=0; }
      if (( rb_step_ok == 1 )) && ! docker compose --project-directory "$BASE_DIR" -f "$ACTIVE_COMPOSE_FILE" --env-file "$ENV_FILE" up -d --no-deps $AFFECTED_SERVICES; then
        err "Fase B: falha ao subir container(s) históricos (${AFFECTED_SERVICES})."
        rb_step_ok=0
      fi
    fi

    if (( rb_step_ok == 1 )); then
      log "Fase B: validando saúde, endpoints e exportação PNG após rollback automático..."
      if ! validate_stack "$AFFECTED_SERVICES"; then
        err "Fase B: validação integral falhou após rollback automático."
        rb_step_ok=0
      fi
    fi

    if (( rb_step_ok == 1 )); then
      if ! restore_stack_snapshot; then
        err "Fase B: falha ao garantir consistência da pilha."
        rb_step_ok=0
      fi
    fi

    if (( rb_step_ok == 1 )); then
      record_history "AUTO_ROLLBACK" "$TARGET" \
        "${NEW_WEB_TAG:-$PREV_WEB_TAG}" "$PREV_WEB_TAG" \
        "${NEW_EXPORT_TAG:-$PREV_EXPORT_TAG}" "$PREV_EXPORT_TAG" \
        "AUTO_ROLLBACK_SUCCESS" || true
      err "Rollback automático concluído e validado integralmente (AUTO_ROLLBACK_SUCCESS)."

      # Limpeza pós-sucesso: falhas geram apenas avisos
      if (( has_pre_auto_ctx == 1 )) && [[ -d "$pre_auto_rb_ctx" ]]; then
        rm -rf -- "$pre_auto_rb_ctx" || warn "Aviso pós-rollback: não foi possível remover '${pre_auto_rb_ctx}'."
      fi
      if (( has_pre_auto_env == 1 )) && [[ -f "$pre_auto_rb_env" ]]; then
        rm -f "$pre_auto_rb_env" || warn "Aviso pós-rollback: não foi possível remover '${pre_auto_rb_env}'."
      fi
      if [[ -n "$PRE_DEPLOY_STACK_BAK" && -f "$PRE_DEPLOY_STACK_BAK" ]]; then
        rm -f "$PRE_DEPLOY_STACK_BAK" || warn "Aviso pós-rollback: não foi possível remover '${PRE_DEPLOY_STACK_BAK}'."
      fi
      cleanup_swapped_dirs
    else
      # ==========================================================
      # Recuperação da Fase A (estado imediatamente anterior)
      # ==========================================================
      warn "Fase B do rollback automático falhou. Iniciando recuperação integral do estado preservado na Fase A..."
      local failed_components=""

      if (( has_pre_auto_ctx == 1 )); then
        if ! restore_contexts_from_dir "$TARGET" "$pre_auto_rb_ctx" "auto_recover"; then
          failed_components="${failed_components} contextos"
        fi
      else
        failed_components="${failed_components} contextos(snapshot_incompleto)"
      fi

      if (( has_pre_auto_env == 1 )); then
        if ! restore_env_from_backup "$pre_auto_rb_env" "$pre_rb_w" "$pre_rb_e" 0; then
          failed_components="${failed_components} .env"
        fi
      else
        failed_components="${failed_components} .env(snapshot_incompleto)"
      fi

      if ! restore_stack_snapshot; then
        failed_components="${failed_components} pilha"
      fi

      if [[ -z "$failed_components" ]] && [[ -n "$AFFECTED_SERVICES" ]]; then
        log "Recuperando container(s) do estado pré-rollback (${AFFECTED_SERVICES})..."
        if ! ensure_trusted_execution_chain 1 || ! docker compose --project-directory "$BASE_DIR" -f "$ACTIVE_COMPOSE_FILE" --env-file "$ENV_FILE" up -d --no-deps $AFFECTED_SERVICES; then
          failed_components="${failed_components} containers"
        fi
      fi

      if [[ -z "$failed_components" ]]; then
        log "Validando estado pré-rollback recuperado..."
        if ! validate_stack "$AFFECTED_SERVICES"; then
          failed_components="${failed_components} validacao_stack"
        fi
      fi

      record_history "AUTO_ROLLBACK" "$TARGET" \
        "${NEW_WEB_TAG:-$PREV_WEB_TAG}" "$PREV_WEB_TAG" \
        "${NEW_EXPORT_TAG:-$PREV_EXPORT_TAG}" "$PREV_EXPORT_TAG" \
        "AUTO_ROLLBACK_FAILED" || true

      if [[ -z "$failed_components" ]]; then
        err "AUTO_ROLLBACK_FAILED: rollback para versão anterior falhou, mas o estado pré-rollback (Fase A) foi integralmente recuperado e validado. Backups preservados em '${CTX_BACKUP_DIR}', '${pre_auto_rb_ctx}' e '${pre_auto_rb_env}'."
      else
        err "CRÍTICO: AUTO_ROLLBACK_FAILED e recuperação da Fase A falhou nos componentes:${failed_components}. Backups preservados em '${CTX_BACKUP_DIR}', '${pre_auto_rb_ctx}' e '${pre_auto_rb_env}'. Intervenção manual necessária!"
      fi
    fi
  fi

  cleanup_temp_preps
  cleanup_staging_self
  exit "$exit_code"
}

receive_and_extract_stream_tar() {
  if [[ -L "$BASE_DIR" || ! -d "$BASE_DIR" ]]; then
    err "Diretório base inválido ou simbólico: '${BASE_DIR}'."
    return 1
  fi
  if [[ -L "$HIST_DIR" || ! -d "$HIST_DIR" ]]; then
    err "Diretório de histórico inválido ou simbólico: '${HIST_DIR}'."
    return 1
  fi
  if (( EUID == 0 )); then
    validate_path_owner_and_mode "$HIST_DIR" 0 "HIST_DIR" || return 1
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    err "python3 ausente: obrigatório para recepção binária segura e extração validada."
    return 1
  fi

  STREAM_DIR="$(mktemp -d "${HIST_DIR}/.stream.${TS}.XXXXXX")" || return 1
  chmod 700 "$STREAM_DIR" || return 1
  INGEST_DIR="$(mktemp -d "${HIST_DIR}/.ingest.${TS}.XXXXXX")" || return 1
  chmod 700 "$INGEST_DIR" || return 1

  local tar_file="${STREAM_DIR}/bundle.tar.gz"
  python3 -c '
import hashlib, os, pathlib, sys, tarfile

(
    tar_path,
    ingest_dir,
    exp_sha,
    exp_size_s,
    max_bytes_s,
    target,
    max_entries_s,
    max_dirs_s,
    max_files_s,
    max_member_bytes_s,
    max_total_bytes_s,
    max_path_len_s,
    max_name_len_s,
) = sys.argv[1:14]

exp_size = int(exp_size_s)
max_bytes = int(max_bytes_s)
max_entries = int(max_entries_s)
max_dirs = int(max_dirs_s)
max_files = int(max_files_s)
max_member_bytes = int(max_member_bytes_s)
max_total_bytes = int(max_total_bytes_s)
max_path_len = int(max_path_len_s)
max_name_len = int(max_name_len_s)

if exp_size <= 0 or exp_size > max_bytes:
    raise SystemExit(f"Tamanho esperado inválido: {exp_size} (limite {max_bytes})")

# 1. Recepção binária segura em arquivo privado (0600, O_CREAT|O_EXCL)
h = hashlib.sha256()
total = 0
fd = os.open(tar_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
with os.fdopen(fd, "wb") as f:
    while True:
        chunk = sys.stdin.buffer.read(65536)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise SystemExit(f"Transmissão excedeu o limite máximo ({max_bytes} bytes)")
        if total > exp_size:
            raise SystemExit(f"Dados excedentes detectados: recebido>{exp_size} bytes")
        h.update(chunk)
        f.write(chunk)
    f.flush()
    os.fsync(f.fileno())

if total != exp_size:
    raise SystemExit(f"Transmissão incompleta: recebido={total} esperado={exp_size}")

got_sha = h.hexdigest()
if got_sha != exp_sha:
    raise SystemExit(f"Digest SHA-256 divergente: recebido={got_sha} esperado={exp_sha}")

# 2. Validação completa de todos os membros, limites e allowlist (frontend-only) ANTES de extrair qualquer byte
if target != "web":
    raise SystemExit(f"Target não permitido no modo frontend-only: {target!r}")
allowed_roots = {"web"}
protected_names = {".env", "docker-compose.yml", ".deploy-history", ".deploy.lock"}
allowed_export_files = {"Dockerfile", ".dockerignore", "package.json", "package-lock.json", "server.js", "captureReports.mjs"}
allowed_pax_keys = {"path", "size", "mtime", "atime", "ctime", "uid", "gid", "uname", "gname", "hdrcharset", "LIBARCHIVE.creationtime"}
canon_ingest = os.path.realpath(ingest_dir)
seen_paths = {}
validated = []

entry_count = 0
dir_count = 0
file_count = 0
declared_total_bytes = 0

with tarfile.open(tar_path, "r:gz") as tf:
    for m in tf:
        entry_count += 1
        if entry_count > max_entries:
            raise SystemExit(f"Limite máximo de entradas TAR excedido ({max_entries})")

        raw_name = m.name
        if not raw_name or "\\" in raw_name or raw_name.startswith("/") or os.path.isabs(raw_name):
            raise SystemExit(f"Caminho inválido/absoluto no tar: {raw_name!r}")
        if any(ord(ch) < 32 or ord(ch) == 127 for ch in raw_name):
            raise SystemExit(f"Caracteres de controle não permitidos no nome TAR: {raw_name!r}")

        norm = raw_name.rstrip("/")
        if norm in ("", "."):
            if m.isdir():
                continue
            raise SystemExit(f"Entrada inválida no tar: {raw_name!r}")

        if len(norm) > max_path_len:
            raise SystemExit(f"Caminho excede limite de {max_path_len} caracteres: {norm!r}")

        parts = pathlib.PurePosixPath(norm).parts
        if any(p in ("", ".", "..") for p in parts):
            raise SystemExit(f"Path traversal detectado no tar: {raw_name!r}")
        if any(len(p.encode("utf-8")) > max_name_len for p in parts):
            raise SystemExit(f"Componente de caminho excede {max_name_len} bytes: {raw_name!r}")
        if any(p in protected_names for p in parts):
            raise SystemExit(f"Arquivo/diretório operacional protegido proibido no tar: {raw_name!r}")
        if parts[0] not in allowed_roots:
            raise SystemExit(f"Caminho fora do target {target!r}: {raw_name!r}")

        # Rejeição explícita de esparsos, symlinks, hardlinks, especiais e tipos não autorizados
        if m.issparse() or m.type == getattr(tarfile, "GNUTYPE_SPARSE", b"S"):
            raise SystemExit(f"Arquivo esparso não permitido no tar: {raw_name!r}")
        if m.issym() or m.islnk() or m.isfifo() or m.isdev() or m.ischr() or m.isblk():
            raise SystemExit(f"Tipo de entrada proibido no tar (symlink/hardlink/especial): {raw_name!r}")
        if not (m.isreg() or m.isdir()):
            raise SystemExit(f"Tipo desconhecido no tar: {raw_name!r}")

        # Validação de PAX headers
        pax = getattr(m, "pax_headers", None) or {}
        for pk in pax.keys():
            if pk not in allowed_pax_keys:
                raise SystemExit(f"PAX header não permitido ({pk!r}) em {raw_name!r}")

        # Validação estrita de tamanhos declarados
        if m.size < 0:
            raise SystemExit(f"Tamanho negativo inválido no tar ({m.size}) em {raw_name!r}")
        if m.isdir() and m.size != 0:
            raise SystemExit(f"Diretório com tamanho diferente de zero no tar ({m.size}) em {raw_name!r}")
        if m.isreg():
            if m.size > max_member_bytes:
                raise SystemExit(f"Arquivo excede tamanho máximo por membro ({max_member_bytes} bytes): {raw_name!r}")
            declared_total_bytes += m.size
            if declared_total_bytes > max_total_bytes:
                raise SystemExit(f"Tamanho total descompactado declarado excede o limite ({max_total_bytes} bytes)")

        # Allowlist estrita de conteúdo por target (rejeita extras e ocultos não autorizados)
        if parts[0] == "web":
            if any(p.startswith(".") for p in parts):
                raise SystemExit(f"Arquivo/diretório oculto não permitido em web/: {raw_name!r}")
            if len(parts) == 1:
                if not m.isdir():
                    raise SystemExit(f"Raiz web deve ser diretório: {raw_name!r}")
            elif len(parts) == 2:
                if parts[1] in ("Dockerfile", "nginx.conf"):
                    if not m.isreg():
                        raise SystemExit(f"{raw_name!r} deve ser arquivo regular")
                elif parts[1] == "dist":
                    if not m.isdir():
                        raise SystemExit(f"web/dist deve ser diretório")
                else:
                    raise SystemExit(f"Entrada não permitida na allowlist de web/: {raw_name!r}")
            else:
                if parts[1] != "dist":
                    raise SystemExit(f"Subcaminho não permitido na allowlist de web/: {raw_name!r}")
        elif parts[0] == "export":
            if len(parts) == 1:
                if not m.isdir():
                    raise SystemExit(f"Raiz export deve ser diretório: {raw_name!r}")
            elif len(parts) == 2 and parts[1] in allowed_export_files:
                if not m.isreg():
                    raise SystemExit(f"{raw_name!r} deve ser arquivo regular")
            else:
                raise SystemExit(f"Entrada não permitida na allowlist de export/: {raw_name!r}")

        kind = "d" if m.isdir() else "f"
        if norm in seen_paths:
            raise SystemExit(f"Nome/caminho duplicado ou colisão no tar: {norm!r}")
        # Impede colisão arquivo vs diretório (ex.: web/dist/a arquivo e web/dist/a/b)
        for i in range(1, len(parts)):
            anc = "/".join(parts[:i])
            if seen_paths.get(anc) == "f":
                raise SystemExit(f"Colisão entre arquivo e diretório no tar: {anc!r} vs {norm!r}")
        seen_paths[norm] = kind

        if kind == "d":
            dir_count += 1
            if dir_count > max_dirs:
                raise SystemExit(f"Limite máximo de diretórios TAR excedido ({max_dirs})")
        else:
            file_count += 1
            if file_count > max_files:
                raise SystemExit(f"Limite máximo de arquivos TAR excedido ({max_files})")

        dest = os.path.join(canon_ingest, *parts)
        real_parent = os.path.realpath(os.path.dirname(dest))
        if real_parent != canon_ingest and not real_parent.startswith(canon_ingest + os.sep):
            raise SystemExit(f"Escape de diretório detectado: {raw_name!r}")
        validated.append((m, parts, dest))

    if not validated:
        raise SystemExit("Pacote tar.gz vazio (nenhum membro válido)")

    # Também rejeita se um diretório foi inserido depois de um arquivo com o mesmo prefixo
    for p_str, p_kind in seen_paths.items():
        if p_kind == "f":
            prefix = p_str + "/"
            if any(other.startswith(prefix) for other in seen_paths.keys()):
                raise SystemExit(f"Colisão entre arquivo e subcaminho no tar: {p_str!r}")

    # 3. Extração controlada com limite real de bytes gravados (sem shutil.copyfileobj irrestrito)
    actual_total_written = 0
    for m, parts, dest in validated:
        os.makedirs(os.path.dirname(dest), mode=0o755, exist_ok=True)
        if m.isdir():
            os.makedirs(dest, mode=0o755, exist_ok=True)
        else:
            src_f = tf.extractfile(m)
            if src_f is None:
                raise SystemExit(f"Falha ao ler arquivo regular no tar: {m.name!r}")
            out_fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
            written_member = 0
            with src_f, os.fdopen(out_fd, "wb") as out_f:
                while True:
                    remaining_member = max_member_bytes - written_member
                    remaining_total = max_total_bytes - actual_total_written
                    to_read = min(65536, remaining_member + 1, remaining_total + 1)
                    buf = src_f.read(to_read)
                    if not buf:
                        break
                    written_member += len(buf)
                    actual_total_written += len(buf)
                    if written_member > max_member_bytes or written_member > m.size:
                        raise SystemExit(f"Extração de membro excedeu limite/tamanho declarado: {m.name!r}")
                    if actual_total_written > max_total_bytes:
                        raise SystemExit(f"Extração total excedeu limite máximo ({max_total_bytes} bytes)")
                    out_f.write(buf)
                if written_member != m.size:
                    raise SystemExit(f"Tamanho real extraído diverge do header TAR em {m.name!r}: {written_member} != {m.size}")
' "$tar_file" "$INGEST_DIR" "$EXPECTED_STREAM_SHA256" "$EXPECTED_STREAM_SIZE" "$MAX_STREAM_BYTES" "$TARGET" \
  "$MAX_TAR_ENTRIES" "$MAX_TAR_DIRS" "$MAX_TAR_FILES" "$MAX_TAR_MEMBER_BYTES" "$MAX_TAR_TOTAL_BYTES" "$MAX_TAR_PATH_LEN" "$MAX_TAR_NAME_LEN"

  chmod -R go-w "$INGEST_DIR"
  if (( EUID == 0 )); then chown -R 0:0 "$INGEST_DIR"; fi

  if [[ "$TARGET" == "web" || "$TARGET" == "both" ]]; then
    if [[ ! -f "${INGEST_DIR}/web/dist/index.html" || ! -f "${INGEST_DIR}/web/Dockerfile" || ! -f "${INGEST_DIR}/web/nginx.conf" ]]; then
      err "Artefatos obrigatórios de web ausentes após extração do pacote."
      return 1
    fi
    validate_staging_tree "${INGEST_DIR}/web" "web-stream" || return 1
  fi
  if [[ "$TARGET" == "export" || "$TARGET" == "both" ]]; then
    local f
    for f in Dockerfile .dockerignore package.json package-lock.json server.js captureReports.mjs; do
      if [[ ! -f "${INGEST_DIR}/export/${f}" ]]; then
        err "Arquivo obrigatório de export ausente após extração: export/${f}"
        return 1
      fi
    done
    validate_staging_tree "${INGEST_DIR}/export" "export-stream" || return 1
  fi

  rm -rf -- "$STREAM_DIR"
  STREAM_DIR=""
  printf '__STREAM_VERIFIED__\n'
  return 0
}

do_deploy() {
  if [[ "$STAGING_MODE" == "stream" ]]; then
    printf '__REMOTE_DEPLOY_STARTED__\n'
    receive_and_extract_stream_tar
  else
    validate_staging
    printf '__REMOTE_DEPLOY_STARTED__\n'
  fi

  PREV_WEB_TAG="$(read_env_var "WEB_TAG")"
  PREV_EXPORT_TAG="$(read_env_var "EXPORT_TAG")"

  if [[ -z "$PREV_WEB_TAG" || -z "$PREV_EXPORT_TAG" ]]; then
    err "WEB_TAG ou EXPORT_TAG ausente no .env atual (WEB_TAG='${PREV_WEB_TAG}', EXPORT_TAG='${PREV_EXPORT_TAG}')."
    exit 1
  fi

  NEW_WEB_TAG="$PREV_WEB_TAG"
  NEW_EXPORT_TAG="$PREV_EXPORT_TAG"

  case "$TARGET" in
    web)
      AFFECTED_SERVICES="web"
      NEW_WEB_TAG="$(generate_unique_tag "w" "territorios-web")"
      ;;
    export)
      AFFECTED_SERVICES="export"
      NEW_EXPORT_TAG="$(generate_unique_tag "e" "territorios-export")"
      ;;
    both)
      AFFECTED_SERVICES="export web"
      NEW_WEB_TAG="$(generate_unique_tag "w" "territorios-web")"
      NEW_EXPORT_TAG="$(generate_unique_tag "e" "territorios-export")"
      ;;
  esac

  log "Tags atuais  -> WEB_TAG=${PREV_WEB_TAG} | EXPORT_TAG=${PREV_EXPORT_TAG}"
  log "Tags destino -> WEB_TAG=${NEW_WEB_TAG} | EXPORT_TAG=${NEW_EXPORT_TAG}"

  # 1. Preserva .env e contextos anteriores ANTES de qualquer modificação
  ENV_BACKUP_FILE="$(backup_env "pre_${TARGET}")"
  log "Backup do .env salvo em: ${ENV_BACKUP_FILE}"

  CTX_BACKUP_DIR="${CTX_HIST_DIR}/${TS}_${TARGET}"
  preserve_previous_contexts

  # Snapshot pré-deploy da pilha ANTES de armar ROLLBACK_ARMED (preserva histórico em falhas de build/healthcheck)
  validate_stack_file_target
  if [[ -f "$STACK_FILE" ]]; then
    PRE_DEPLOY_STACK_EXISTED=1
    PRE_DEPLOY_STACK_BAK="${HIST_DIR}/.stack.pre_deploy.${TS}"
    if [[ -e "$PRE_DEPLOY_STACK_BAK" ]] || ! cp -p "$STACK_FILE" "$PRE_DEPLOY_STACK_BAK" || ! cmp -s "$STACK_FILE" "$PRE_DEPLOY_STACK_BAK"; then
      err "Falha ao preservar snapshot pré-deploy da pilha."
      return 1
    fi
  else
    PRE_DEPLOY_STACK_EXISTED=0
    PRE_DEPLOY_STACK_BAK=""
  fi

  if [[ "$STAGING_MODE" == "stream" ]]; then
    # Modo --stream-tar: INGEST_DIR já foi recebido, verificado (SHA-256 + tamanho) e extraído com segurança
    if [[ "$TARGET" == "web" || "$TARGET" == "both" ]]; then
      TMP_WEB_PREP="${BASE_DIR}/web.new.${TS}"
      mkdir "$TMP_WEB_PREP"
      mkdir "${TMP_WEB_PREP}/dist"
      cp -a "${INGEST_DIR}/web/dist/." "${TMP_WEB_PREP}/dist/"
      cp -f "${INGEST_DIR}/web/Dockerfile" "${TMP_WEB_PREP}/Dockerfile"
      cp -f "${INGEST_DIR}/web/nginx.conf" "${TMP_WEB_PREP}/nginx.conf"
    fi
    if [[ "$TARGET" == "export" || "$TARGET" == "both" ]]; then
      TMP_EXPORT_PREP="${BASE_DIR}/export.new.${TS}"
      mkdir "$TMP_EXPORT_PREP"
      local f
      for f in Dockerfile .dockerignore package.json package-lock.json server.js captureReports.mjs; do
        cp -f "${INGEST_DIR}/export/${f}" "${TMP_EXPORT_PREP}/${f}"
      done
    fi
  else
  # 2. Reivindicação atômica + congelamento imutável (chattr +i como root) + ingestão isolada:
  # move atomicamente STAGING_DIR para HIST_DIR (inacessível ao usuário SSH), rejeita symlinks/especiais,
  # aplica chattr -R +i (bloqueando inclusive descritores de escrita já abertos), valida e copia para INGEST_DIR.
  CLAIM_DIR="${HIST_DIR}/.claim.${TS}.$$.$RANDOM"
  if [[ -e "$CLAIM_DIR" || -L "$CLAIM_DIR" ]]; then
    err "Colisão inesperada no diretório de reivindicação '${CLAIM_DIR}'."
    return 1
  fi
  mv -fT -- "$STAGING_DIR" "$CLAIM_DIR" || { err "Falha ao reivindicar atomicamente o staging '${STAGING_DIR}'."; return 1; }
  STAGING_CLEANED=1

  # Rejeita imediatamente symlinks ou arquivos especiais dentro do staging reivindicado
  local bad_claim_sym bad_claim_spec
  bad_claim_sym="$(find "$CLAIM_DIR" -mindepth 1 -type l -print -quit)"
  if [[ -n "$bad_claim_sym" ]]; then
    err "Link simbólico detectado após reivindicação do staging: '${bad_claim_sym}'."
    return 1
  fi
  bad_claim_spec="$(find "$CLAIM_DIR" -mindepth 1 ! -type d ! -type f -print -quit)"
  if [[ -n "$bad_claim_spec" ]]; then
    err "Arquivo especial detectado após reivindicação do staging: '${bad_claim_spec}'."
    return 1
  fi

  # Em execução privilegiada (root), aplica imutabilidade IMEDIATAMENTE após a reivindicação e checagem de symlinks
  # (antes do loop de stat/permissões), minimizando a janela para descritores já abertos, e verifica com lsattr.
  if (( EUID == 0 )); then
    if ! command -v chattr >/dev/null 2>&1 || ! command -v lsattr >/dev/null 2>&1; then
      err "Ferramentas chattr/lsattr ausentes: não é possível garantir imutabilidade contra descritores abertos."
      return 1
    fi
    if ! chattr -R +i -- "$CLAIM_DIR"; then
      err "Falha ao aplicar atributo imutável (chattr +i) em '${CLAIM_DIR}'; abortando por segurança."
      return 1
    fi
    local imm_check_file imm_attrs
    while IFS= read -r -d '' imm_check_file; do
      imm_attrs="$(lsattr -- "$imm_check_file" 2>/dev/null | awk '{print $1}')" || { err "Falha ao verificar lsattr em '${imm_check_file}'."; return 1; }
      if [[ "$imm_attrs" != *i* ]]; then
        err "Verificação lsattr falhou: atributo imutável ausente em '${imm_check_file}' ('${imm_attrs}')."
        return 1
      fi
    done < <(find "$CLAIM_DIR" -type f -print0)
  fi

  # Valida proprietário/permissões com os arquivos já congelados
  if (( STRICT_PRIVILEGED == 1 )) || [[ "${TERRITORIOS_CHECK_STAGING_PERMS:-0}" == "1" ]]; then
    local claim_allowed_uid
    if [[ "$EXPECTED_STAGING_OWNER" =~ ^[0-9]+$ ]]; then
      claim_allowed_uid="$EXPECTED_STAGING_OWNER"
    elif id -u "$EXPECTED_STAGING_OWNER" >/dev/null 2>&1; then
      claim_allowed_uid="$(id -u "$EXPECTED_STAGING_OWNER")"
    else
      err "Usuário esperado do staging inexistente: '${EXPECTED_STAGING_OWNER}'."
      return 1
    fi
    validate_path_owner_and_mode "$CLAIM_DIR" "$claim_allowed_uid" "diretório reivindicado" || return 1
    local claim_entry
    while IFS= read -r -d '' claim_entry; do
      validate_path_owner_and_mode "$claim_entry" "$claim_allowed_uid" "item reivindicado" || return 1
    done < <(find "$CLAIM_DIR" -mindepth 1 -print0)
  fi

  INGEST_DIR="$(mktemp -d "${HIST_DIR}/.ingest.${TS}.XXXXXX")" || return 1
  chmod 700 "$INGEST_DIR" || return 1

  if [[ "$TARGET" == "web" || "$TARGET" == "both" ]]; then
    local pre_web_man post_web_man
    pre_web_man="$(mktemp "${HIST_DIR}/.pre_web_man.XXXXXX")"
    post_web_man="$(mktemp "${HIST_DIR}/.post_web_man.XXXXXX")"
    validate_staging_tree "${CLAIM_DIR}/web" "web-claim" || { rm -f "$pre_web_man" "$post_web_man"; return 1; }
    build_tree_manifest "${CLAIM_DIR}/web" 0 > "$pre_web_man"
    mkdir -p "${INGEST_DIR}/web/dist"
    cp -RPp "${CLAIM_DIR}/web/dist/." "${INGEST_DIR}/web/dist/"
    cp -fP "${CLAIM_DIR}/web/Dockerfile" "${INGEST_DIR}/web/Dockerfile"
    cp -fP "${CLAIM_DIR}/web/nginx.conf" "${INGEST_DIR}/web/nginx.conf"
    chmod -R go-w "${INGEST_DIR}/web"
    if (( EUID == 0 )); then chown -R 0:0 "${INGEST_DIR}/web"; fi
    validate_staging_tree "${INGEST_DIR}/web" "web-ingest" || { rm -f "$pre_web_man" "$post_web_man"; return 1; }
    build_tree_manifest "${INGEST_DIR}/web" 0 > "$post_web_man"
    if ! cmp -s "$pre_web_man" "$post_web_man"; then
      rm -f "$pre_web_man" "$post_web_man"
      err "Divergência detectada entre staging congelado e ingestão web."
      return 1
    fi
    rm -f "$pre_web_man" "$post_web_man"

    TMP_WEB_PREP="${BASE_DIR}/web.new.${TS}"
    mkdir "$TMP_WEB_PREP"
    mkdir "${TMP_WEB_PREP}/dist"
    cp -a "${INGEST_DIR}/web/dist/." "${TMP_WEB_PREP}/dist/"
    cp -f "${INGEST_DIR}/web/Dockerfile" "${TMP_WEB_PREP}/Dockerfile"
    cp -f "${INGEST_DIR}/web/nginx.conf" "${TMP_WEB_PREP}/nginx.conf"
  fi

  if [[ "$TARGET" == "export" || "$TARGET" == "both" ]]; then
    local pre_exp_man post_exp_man
    pre_exp_man="$(mktemp "${HIST_DIR}/.pre_exp_man.XXXXXX")"
    post_exp_man="$(mktemp "${HIST_DIR}/.post_exp_man.XXXXXX")"
    validate_staging_tree "${CLAIM_DIR}/export" "export-claim" || { rm -f "$pre_exp_man" "$post_exp_man"; return 1; }
    build_tree_manifest "${CLAIM_DIR}/export" 0 > "$pre_exp_man"
    mkdir -p "${INGEST_DIR}/export"
    local f
    for f in Dockerfile .dockerignore package.json package-lock.json server.js captureReports.mjs; do
      cp -fP "${CLAIM_DIR}/export/${f}" "${INGEST_DIR}/export/${f}"
    done
    chmod -R go-w "${INGEST_DIR}/export"
    if (( EUID == 0 )); then chown -R 0:0 "${INGEST_DIR}/export"; fi
    validate_staging_tree "${INGEST_DIR}/export" "export-ingest" || { rm -f "$pre_exp_man" "$post_exp_man"; return 1; }
    build_tree_manifest "${INGEST_DIR}/export" 0 > "$post_exp_man"
    if ! cmp -s "$pre_exp_man" "$post_exp_man"; then
      rm -f "$pre_exp_man" "$post_exp_man"
      err "Divergência detectada entre staging congelado e ingestão export."
      return 1
    fi
    rm -f "$pre_exp_man" "$post_exp_man"

    TMP_EXPORT_PREP="${BASE_DIR}/export.new.${TS}"
    mkdir "$TMP_EXPORT_PREP"
    for f in Dockerfile .dockerignore package.json package-lock.json server.js captureReports.mjs; do
      cp -f "${INGEST_DIR}/export/${f}" "${TMP_EXPORT_PREP}/${f}"
    done
  fi
  fi

  # 3. Arma rollback automático ANTES de trocar contextos, .env ou containers
  ROLLBACK_ARMED=1
  trap rollback_on_error ERR

  if [[ "$TARGET" == "web" || "$TARGET" == "both" ]]; then
    if [[ -L "${BASE_DIR}/web" ]]; then
      err "Contexto web é um link simbólico (rejeitado por segurança): '${BASE_DIR}/web'."
      return 1
    fi
    SWAPPED_WEB_DIR="${BASE_DIR}/web.swapped.${TS}"
    if [[ -e "$SWAPPED_WEB_DIR" ]]; then
      err "Diretório temporário de troca já existe: ${SWAPPED_WEB_DIR}"
      return 1
    fi
    if [[ -d "${BASE_DIR}/web" ]]; then
      mv "${BASE_DIR}/web" "$SWAPPED_WEB_DIR"
    fi
    mv "$TMP_WEB_PREP" "${BASE_DIR}/web"
    TMP_WEB_PREP=""
    log "Novo contexto web ativado em ${BASE_DIR}/web/ (anterior preservado temporariamente em ${SWAPPED_WEB_DIR})"
  fi

  if [[ "$TARGET" == "export" || "$TARGET" == "both" ]]; then
    if [[ -L "${BASE_DIR}/export" ]]; then
      err "Contexto export é um link simbólico (rejeitado por segurança): '${BASE_DIR}/export'."
      return 1
    fi
    SWAPPED_EXPORT_DIR="${BASE_DIR}/export.swapped.${TS}"
    if [[ -e "$SWAPPED_EXPORT_DIR" ]]; then
      err "Diretório temporário de troca já existe: ${SWAPPED_EXPORT_DIR}"
      return 1
    fi
    if [[ -d "${BASE_DIR}/export" ]]; then
      mv "${BASE_DIR}/export" "$SWAPPED_EXPORT_DIR"
    fi
    mv "$TMP_EXPORT_PREP" "${BASE_DIR}/export"
    TMP_EXPORT_PREP=""
    log "Novo contexto export ativado em ${BASE_DIR}/export/ (anterior preservado temporariamente em ${SWAPPED_EXPORT_DIR})"
  fi

  if [[ "$TARGET" == "web" ]]; then
    update_env_atomic "$NEW_WEB_TAG" ""
  elif [[ "$TARGET" == "export" ]]; then
    update_env_atomic "" "$NEW_EXPORT_TAG"
  else
    update_env_atomic "$NEW_WEB_TAG" "$NEW_EXPORT_TAG"
  fi

  log "Construindo imagem(ns) para: ${AFFECTED_SERVICES}..."
  ensure_trusted_execution_chain 1 || return 1
  docker compose --project-directory "$BASE_DIR" -f "$ACTIVE_COMPOSE_FILE" --env-file "$ENV_FILE" build $AFFECTED_SERVICES

  log "Atualizando container(s): ${AFFECTED_SERVICES}..."
  ensure_trusted_execution_chain 0 || return 1
  docker compose --project-directory "$BASE_DIR" -f "$ACTIVE_COMPOSE_FILE" --env-file "$ENV_FILE" up -d --no-deps $AFFECTED_SERVICES

  log "Validando saúde e endpoints após atualização..."
  validate_stack "$AFFECTED_SERVICES"

  # Transição atômica da pilha protegida contra TERM/INT
  validate_stack_file_target

  local stack_entry="${TS}|${TARGET}|${PREV_WEB_TAG}|${NEW_WEB_TAG}|${PREV_EXPORT_TAG}|${NEW_EXPORT_TAG}"
  trap '' TERM INT
  append_stack_atomic "$stack_entry"
  ROLLBACK_ARMED=0
  trap - ERR
  trap 'on_signal TERM 143' TERM
  trap 'on_signal INT 130' INT

  if [[ -n "$PRE_DEPLOY_STACK_BAK" && -f "$PRE_DEPLOY_STACK_BAK" ]]; then
    rm -f "$PRE_DEPLOY_STACK_BAK" || warn "Aviso pós-deploy: não foi possível remover '${PRE_DEPLOY_STACK_BAK}'."
  fi
  cleanup_swapped_dirs

  if ! record_history "DEPLOY" "$TARGET" "$PREV_WEB_TAG" "$NEW_WEB_TAG" "$PREV_EXPORT_TAG" "$NEW_EXPORT_TAG" "SUCCESS"; then
    warn "Deploy (${TARGET}) concluído e registrado na pilha, porém houve falha ao gravar ${HISTORY_FILE}."
  fi
  cleanup_staging_self
  log "Deploy (${TARGET}) concluído e validado com sucesso. Backups preservados em ${CTX_BACKUP_DIR}."
}

recover_manual_rollback() {
  local final_exit_code="${1:-1}"
  trap '' TERM INT
  MANUAL_ROLLBACK_ARMED=0
  ROLLBACK_RUNNING=1
  MANUAL_ROLLBACK_PHASE="RECOVERING"
  set +e

  warn "Rollback manual falhou ou foi interrompido. Restaurando contextos, .env, containers e pilha imediatamente anteriores ao rollback..."
  local failed_mrb=""

  if ! restore_contexts_from_dir "$MRB_TARGET" "$MRB_PRE_CTX_DIR" "rb_recover"; then
    err "Falha ao recuperar contexto(s) atuais após falha no rollback manual."
    failed_mrb="${failed_mrb} contextos"
  fi
  if ! restore_env_from_backup "$MRB_PRE_ENV_BAK" "$MRB_CURR_W" "$MRB_CURR_E" 0; then
    err "Falha ao recuperar .env atual após falha no rollback manual."
    failed_mrb="${failed_mrb} .env"
  fi
  if ! cmp -s "$MRB_PRE_STACK_BAK" "$STACK_FILE"; then
    if ! restore_stack_atomic "$MRB_PRE_STACK_BAK"; then
      err "Falha ao restaurar atomicamente a pilha pré-rollback."
      failed_mrb="${failed_mrb} pilha"
    fi
  fi
  if [[ -z "$failed_mrb" ]]; then
    log "Recuperando container(s) do estado pré-rollback (${MRB_SERVICES})..."
    if ! ensure_trusted_execution_chain 1 || ! docker compose --project-directory "$BASE_DIR" -f "$ACTIVE_COMPOSE_FILE" --env-file "$ENV_FILE" up -d --no-deps $MRB_SERVICES; then
      err "Falha ao subir container(s) atuais após falha no rollback manual."
      failed_mrb="${failed_mrb} containers"
    fi
  fi
  if [[ -z "$failed_mrb" ]]; then
    if ! validate_stack "$MRB_SERVICES"; then
      err "Validação falhou após recuperação do rollback manual."
      failed_mrb="${failed_mrb} validacao_stack"
    fi
  fi

  if [[ -z "$failed_mrb" ]]; then
    rm -rf -- "$MRB_PRE_CTX_DIR" || warn "Aviso pós-recuperação: não foi possível remover '${MRB_PRE_CTX_DIR}'."
    rm -f "$MRB_PRE_STACK_BAK" || warn "Aviso pós-recuperação: não foi possível remover '${MRB_PRE_STACK_BAK}'."
    record_history "MANUAL_ROLLBACK" "$MRB_TARGET" "$MRB_CURR_W" "$MRB_CURR_W" "$MRB_CURR_E" "$MRB_CURR_E" "MANUAL_ROLLBACK_FAILED_RECOVERED" || true
    err "Rollback manual falhou/interrompido, mas o estado, contextos e pilha anteriores foram recuperados."
  else
    record_history "MANUAL_ROLLBACK" "$MRB_TARGET" "$MRB_CURR_W" "${MRB_UPD_W:-$MRB_CURR_W}" "$MRB_CURR_E" "${MRB_UPD_E:-$MRB_CURR_E}" "MANUAL_ROLLBACK_CRITICAL_FAILURE" || true
    err "CRÍTICO: Rollback manual e recuperação falharam nos componentes:${failed_mrb} (backups mantidos em '${MRB_PRE_CTX_DIR}', '${MRB_PRE_ENV_BAK}' e '${MRB_PRE_STACK_BAK}'). Pilha preservada."
  fi
  exit "$final_exit_code"
}

do_rollback() {
  validate_stack_file_target || exit 1
  if [[ ! -f "$STACK_FILE" ]] || [[ ! -s "$STACK_FILE" ]]; then
    err "Nenhum deploy anterior registrado em ${STACK_FILE} para rollback manual."
    exit 1
  fi

  if [[ "$(tail -c 1 "$STACK_FILE" | wc -l | tr -d '[:space:]')" != "1" ]]; then
    err "Pilha malformada (sem quebra de linha final): '${STACK_FILE}'."
    exit 1
  fi

  local last_line
  last_line="$(tail -n 1 "$STACK_FILE")"
  validate_stack_record "$last_line" || exit 1
  IFS='|' read -r rec_ts rec_target rec_prev_w rec_new_w rec_prev_e rec_new_e <<< "$last_line"

  local curr_w curr_e
  curr_w="$(read_env_var "WEB_TAG")"
  curr_e="$(read_env_var "EXPORT_TAG")"

  local services_to_revert=""
  local upd_w=""
  local upd_e=""

  case "$rec_target" in
    web)
      if [[ "$curr_w" != "$rec_new_w" ]]; then
        err "Divergência entre .env atual e topo da pilha para target 'web': WEB_TAG atual='${curr_w}', esperado='${rec_new_w}'. Rollback interrompido sem alterações."
        exit 1
      fi
      services_to_revert="web"
      upd_w="$rec_prev_w"
      if ! docker image inspect "territorios-web:${rec_prev_w}" >/dev/null 2>&1; then
        err "Imagem anterior não encontrada localmente: territorios-web:${rec_prev_w}"
        exit 1
      fi
      ;;
    *)
      err "Rollback rejeitado: somente target 'web' (frontend-only) é permitido (encontrado '${rec_target}')."
      exit 1
      ;;
  esac

  # Localiza e valida o backup de contexto correspondente ao topo da pilha
  local target_ctx_backup="${CTX_HIST_DIR}/${rec_ts}_${rec_target}"
  if [[ ! -d "$target_ctx_backup" ]]; then
    err "Backup de contexto do deploy ${rec_ts} (${rec_target}) não encontrado em '${target_ctx_backup}'. Rollback interrompido sem alterações."
    exit 1
  fi
  if [[ "$rec_target" == "web" || "$rec_target" == "both" ]] && [[ ! -d "${target_ctx_backup}/web" ]]; then
    err "Subdiretório de contexto web ausente em '${target_ctx_backup}/web'. Rollback interrompido sem alterações."
    exit 1
  fi
  if [[ "$rec_target" == "export" || "$rec_target" == "both" ]] && [[ ! -d "${target_ctx_backup}/export" ]]; then
    err "Subdiretório de contexto export ausente em '${target_ctx_backup}/export'. Rollback interrompido sem alterações."
    exit 1
  fi

  # Backup integral do .env, dos contextos ativos e da pilha antes de iniciar o rollback manual
  MANUAL_ROLLBACK_PHASE="PRE_BACKUP"
  MRB_TARGET="$rec_target"
  MRB_SERVICES="$services_to_revert"
  MRB_CURR_W="$curr_w"
  MRB_CURR_E="$curr_e"
  MRB_UPD_W="$upd_w"
  MRB_UPD_E="$upd_e"
  MRB_PRE_ENV_BAK="$(backup_env "pre_manual_rollback")"
  MRB_PRE_CTX_DIR="${HIST_DIR}/.pre_manual_rollback_ctx.${TS}"
  preserve_contexts_to_dir "$rec_target" "$MRB_PRE_CTX_DIR" 1
  MRB_PRE_STACK_BAK="${HIST_DIR}/.stack.pre_manual_rollback.${TS}"
  if [[ -e "$MRB_PRE_STACK_BAK" ]] || ! cp -p "$STACK_FILE" "$MRB_PRE_STACK_BAK" || ! cmp -s "$STACK_FILE" "$MRB_PRE_STACK_BAK"; then
    err "Falha ao preservar backup da pilha antes do rollback manual."
    exit 1
  fi

  # Arma proteção transacional para falhas e sinais (SIGTERM/SIGINT) antes da primeira alteração
  MANUAL_ROLLBACK_ARMED=1
  log "Backup pré-rollback salvo em: ${MRB_PRE_ENV_BAK}, ${MRB_PRE_CTX_DIR} e ${MRB_PRE_STACK_BAK}"
  log "Revertendo último deploy (${rec_target}, de ${rec_ts})..."
  log "WEB_TAG: ${curr_w} -> ${upd_w:-$curr_w} | EXPORT_TAG: ${curr_e} -> ${upd_e:-$curr_e}"

  set +e
  local rb_step_ok=1
  MANUAL_ROLLBACK_PHASE="CTX_RESTORE"
  if ! restore_contexts_from_dir "$rec_target" "$target_ctx_backup" "rb_apply"; then
    err "Falha ao restaurar contexto(s) anteriores durante rollback manual."
    rb_step_ok=0
  fi

  if (( rb_step_ok == 1 )); then
    MANUAL_ROLLBACK_PHASE="ENV_UPDATE"
    if ! update_env_atomic "$upd_w" "$upd_e"; then
      err "Falha ao atualizar .env para rollback manual."
      rb_step_ok=0
    fi
  fi

  if (( rb_step_ok == 1 )); then
    MANUAL_ROLLBACK_PHASE="COMPOSE_UP"
    if ! ensure_trusted_execution_chain 1 || ! docker compose --project-directory "$BASE_DIR" -f "$ACTIVE_COMPOSE_FILE" --env-file "$ENV_FILE" up -d --no-deps $services_to_revert; then
      err "Falha ao subir container(s) alvo do rollback manual (${services_to_revert})."
      rb_step_ok=0
    fi
  fi

  if (( rb_step_ok == 1 )); then
    MANUAL_ROLLBACK_PHASE="VALIDATE"
    if ! validate_stack "$services_to_revert"; then
      err "Validação de saúde/endpoints falhou após rollback manual."
      rb_step_ok=0
    fi
  fi

  if (( rb_step_ok == 1 )); then
    MANUAL_ROLLBACK_PHASE="STACK_POP"
    if ! pop_stack_atomic; then
      err "Falha ao atualizar a pilha após rollback manual; iniciando recuperação para manter coerência!"
      rb_step_ok=0
    fi
  fi

  if (( rb_step_ok != 1 )); then
    recover_manual_rollback 1
  fi
  set -e

  MANUAL_ROLLBACK_ARMED=0
  MANUAL_ROLLBACK_PHASE="DONE"
  rm -rf -- "$MRB_PRE_CTX_DIR" || warn "Aviso pós-rollback: não foi possível remover '${MRB_PRE_CTX_DIR}'."
  rm -f "$MRB_PRE_STACK_BAK" || warn "Aviso pós-rollback: não foi possível remover '${MRB_PRE_STACK_BAK}'."

  if ! record_history "MANUAL_ROLLBACK" "$rec_target" "$curr_w" "${upd_w:-$curr_w}" "$curr_e" "${upd_e:-$curr_e}" "SUCCESS"; then
    warn "Rollback manual concluído, porém houve falha ao gravar ${HISTORY_FILE}."
  fi
  log "Rollback manual (${rec_target}) concluído e validado com sucesso (contextos, imagens e pilha revertidos)."
}

if (( EUID == 0 )); then
  validate_path_owner_and_mode "$HIST_DIR" 0 "HIST_DIR" || exit 1
  validate_path_owner_and_mode "$CTX_HIST_DIR" 0 "CTX_HIST_DIR" || exit 1
fi

if (( EUID == 0 )); then
  validate_path_owner_and_mode "$HIST_DIR" 0 "HIST_DIR" || exit 1
  validate_path_owner_and_mode "$CTX_HIST_DIR" 0 "CTX_HIST_DIR" || exit 1
fi

check_docker_access

if [[ "$ACTION" == "deploy" ]]; then
  do_deploy
elif [[ "$ACTION" == "rollback" ]]; then
  do_rollback
fi
