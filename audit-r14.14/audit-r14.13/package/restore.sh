#!/usr/bin/env bash
set -Eeuo pipefail

# Reversao administrativa integral a partir de um backup R14.13 validado.
# Preserva containers existentes (especialmente territorios-export).
if (( EUID != 0 )); then
  echo "[ERRO] Este script deve ser executado como root." >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ ! -f "${SCRIPT_DIR}/restore-lib.sh" || -L "${SCRIPT_DIR}/restore-lib.sh" ]]; then
  echo "[ERRO] Biblioteca restore-lib.sh ausente ou simbolica em '${SCRIPT_DIR}'." >&2
  exit 1
fi
source "${SCRIPT_DIR}/restore-lib.sh"

BACKUP_DIR="${1:-}"
BASE_DIR="${TERRITORIOS_INSTALL_BASE_DIR:-/opt/territorios}"
DEST_EXEC="${TERRITORIOS_INSTALL_DEST_DIR:-/usr/local/libexec/territorios}/remote-deploy.sh"
DEST_SUDOERS="${TERRITORIOS_INSTALL_SUDOERS_FILE:-/etc/sudoers.d/territorios-deploy}"
SKIP_GLOBAL_VISUDO="${TERRITORIOS_SKIP_GLOBAL_VISUDO:-0}"

if [[ -z "$BACKUP_DIR" ]]; then
  echo "[ERRO] Uso: restore.sh <BACKUP_DIR>" >&2
  exit 1
fi

if ! restore_from_backup "$BACKUP_DIR" "$BASE_DIR" "$DEST_EXEC" "$DEST_SUDOERS" "$SKIP_GLOBAL_VISUDO"; then
  exit 1
fi

echo "REVERSION_OK backup=${BACKUP_DIR}"
