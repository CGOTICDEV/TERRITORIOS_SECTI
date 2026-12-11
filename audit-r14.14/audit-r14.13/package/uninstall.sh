#!/usr/bin/env bash
set -Eeuo pipefail

if (( EUID != 0 )); then
  echo "[ERRO] Este desinstalador deve ser executado como root." >&2
  exit 1
fi

DEST_EXEC="/usr/local/libexec/territorios/remote-deploy.sh"
DEST_DIR="/usr/local/libexec/territorios"
DEST_SUDOERS="/etc/sudoers.d/territorios-deploy"

rm -f -- "$DEST_SUDOERS"
rm -f -- "$DEST_EXEC"
rmdir --ignore-fail-on-non-empty "$DEST_DIR" 2>/dev/null || true
visudo -c
echo "UNINSTALL_OK"

