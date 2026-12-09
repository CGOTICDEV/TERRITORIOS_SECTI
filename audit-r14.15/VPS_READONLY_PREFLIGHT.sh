#!/usr/bin/env bash
# ==============================================================================
# READ-ONLY PREFLIGHT SCRIPT — R14.15 (Somente Leitura)
# Este script NAO modifica arquivos, NAO executa chown/chmod/setfacl/setfattr,
# NAO altera Nginx/Docker/.env/sudoers, NAO inicia/para containers e NAO usa sudo.
# Para itens que exigem privilegio root (ex: .env 0640, /root backups, nginx -T),
# executar em sessao administrativa root autorizada ou seguir as instrucoes
# exibidas na saida. Nao imprime valores secretos do .env.
# ==============================================================================
set -uo pipefail

BASE_DIR="/opt/territorios"
SUDOERS_FILE="/etc/sudoers.d/territorios-deploy"
EXEC_DIR="/usr/local/libexec/territorios"
EXEC_FILE="${EXEC_DIR}/remote-deploy.sh"
HIST_DIR="${BASE_DIR}/.deploy-history"
LAB_CONF="/etc/territorios/lab.conf"

echo "=== 0. METADADOS DA INSPECAO READ-ONLY ==="
date -Is
hostname -f 2>/dev/null || hostname
echo "INSPECTOR_EUID=${EUID} INSPECTOR_USER=$(id -un 2>/dev/null || echo unknown)"

echo "=== 1. SISTEMA OPERACIONAL E KERNEL ==="
cat /etc/os-release 2>/dev/null || echo "NAO_CONFIRMAVEL: /etc/os-release ilegivel"
uname -a

echo "=== 2. IDENTIDADE, UID, GID E GRUPOS DE secti-gustavo ==="
if id secti-gustavo 2>/dev/null; then
  :
else
  echo "AUSENTE_OU_NAO_CONFIRMAVEL: usuario secti-gustavo"
fi

echo "=== 3. ASSOCIACAO AO GRUPO DOCKER ==="
echo "=== 3. ASSOCIACAO AO GRUPO DOCKER ==="
if groups="$(id -nG secti-gustavo 2>/dev/null)"; then
  if grep -qw docker <<< "$groups"; then
    echo "BLOQUEADOR: secti-gustavo pertence ao grupo docker"
  else
    echo "OK: secti-gustavo nao pertence ao grupo docker"
  fi
else
  echo "NAO_CONFIRMAVEL: nao foi possivel consultar os grupos"
fi

echo "=== 4. CADEIA DE DIRETORIOS E PERMISSOES ==="
for p in / /opt "$BASE_DIR" "${BASE_DIR}/web" "${BASE_DIR}/export"; do
  if [[ -L "$p" ]]; then
    echo "SYMLINK_DETECTADO | $p -> $(readlink -f "$p" 2>/dev/null || echo '?')"
    stat -c '%F | %U:%G | %a | %n' "$p" 2>/dev/null || echo "NAO_CONFIRMAVEL: stat $p"
  elif [[ -e "$p" ]]; then
    stat -c '%F | %U:%G | %a | %n' "$p" 2>/dev/null || echo "NAO_CONFIRMAVEL: stat $p"
  else
    echo "AUSENTE | $p"
  fi
done

echo "=== 5. COMPOSE E .ENV (METADADOS, HASH E NOMES DE VARIAVEIS SEM SEGREDOS) ==="
for cfg in "${BASE_DIR}/docker-compose.yml" "${BASE_DIR}/.env"; do
  if [[ -L "$cfg" ]]; then
    echo "SYMLINK_DETECTADO | $cfg"
  elif [[ -f "$cfg" ]]; then
    stat -c '%F | %U:%G | %a | %s bytes | %n' "$cfg" 2>/dev/null || echo "NAO_CONFIRMAVEL: stat $cfg"
    if [[ -r "$cfg" ]]; then
      sha256sum "$cfg"
    else
      echo "REQUER_SESSAO_ROOT_PARA_HASH: $cfg"
    fi
  else
    echo "AUSENTE_OU_SEM_PERMISSAO_DIRETORIO: $cfg (se /opt/territorios nao for listavel, executar como root)"
  fi
done
if [[ -r "${BASE_DIR}/.env" ]]; then
  echo "--- Nomes das variaveis em .env (somente chaves, sem valores secretos) ---"
  grep -E '^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=' "${BASE_DIR}/.env" | sed 's/^[[:space:]]*//' | cut -d= -f1 | sort
else
  echo "REQUER_SESSAO_ROOT_PARA_LISTAR_CHAVES_ENV: grep -E '^[A-Za-z_][A-Za-z0-9_]*=' ${BASE_DIR}/.env | cut -d= -f1"
fi

echo "=== 6. EXECUTOR, HISTORICO E SUDOERS ==="
for p in "$EXEC_DIR" "$EXEC_FILE" "$HIST_DIR" "$SUDOERS_FILE"; do
  if [[ -L "$p" ]]; then
    echo "SYMLINK_DETECTADO | $p"
  elif [[ -e "$p" ]]; then
    stat -c '%F | %U:%G | %a | %n' "$p" 2>/dev/null || echo "NAO_CONFIRMAVEL: stat $p"
    if [[ -f "$p" && -r "$p" ]]; then
      sha256sum "$p"
    elif [[ -f "$p" ]]; then
      echo "REQUER_SESSAO_ROOT_PARA_HASH: $p"
    fi
  else
    echo "AUSENTE_OU_RESTRITO | $p"
  fi
done

echo "=== 7. PRESENCA DE /etc/territorios/lab.conf ==="
if [[ -e "$LAB_CONF" || -L "$LAB_CONF" ]]; then
  echo "BLOQUEADOR: ${LAB_CONF} PRESENTE na VPS!"
  stat -c '%F | %U:%G | %a | %n' "$LAB_CONF" 2>/dev/null || true
else
  echo "AUSENTE | ${LAB_CONF}"
fi

echo "=== 8. VERSAO DO DOCKER E DOCKER COMPOSE ==="
docker --version 2>/dev/null || echo "AUSENTE_OU_SEM_PERMISSAO: docker --version"
docker compose version 2>/dev/null || echo "AUSENTE_OU_SEM_PERMISSAO: docker compose version"

echo "=== 9. CONTAINERS, IDS, IMAGENS, ESTADO E HEALTH ==="
if docker ps -a --no-trunc --filter "name=territorios-" --format 'table {{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' 2>/dev/null; then
  :
else
  echo "REQUER_SESSAO_ROOT_OU_SOCKET_DOCKER: docker ps -a --no-trunc --filter 'name=territorios-'"
fi

echo "=== 10. IMAGENS UTILIZADAS PELOS CONTAINERS ==="
if docker images --no-trunc --format 'table {{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.CreatedAt}}' 2>/dev/null | grep -E 'REPOSITORY|territorios|postgres'; then
  :
else
  echo "REQUER_SESSAO_ROOT_OU_SOCKET_DOCKER: docker images --no-trunc"
fi

echo "=== 11 & 12. PORTAS, MONTAGENS, CAPACIDADES, PRIVILEGIOS E SECURITY_OPT ==="
for c in territorios-web territorios-export territorios-postgres; do
  echo "--- inspect ${c} ---"
  if docker inspect "$c" --format 'ID={{.Id}}
Image={{.Config.Image}}
ImageID={{.Image}}
StartedAt={{.State.StartedAt}}
Status={{.State.Status}}
Health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}
User={{.Config.User}}
Privileged={{.HostConfig.Privileged}}
ReadonlyRootfs={{.HostConfig.ReadonlyRootfs}}
CapAdd={{json .HostConfig.CapAdd}}
CapDrop={{json .HostConfig.CapDrop}}
SecurityOpt={{json .HostConfig.SecurityOpt}}
Mounts={{json .Mounts}}
Ports={{json .NetworkSettings.Ports}}' 2>/dev/null; then
    :
  else
    echo "REQUER_SESSAO_ROOT_OU_SOCKET_DOCKER: docker inspect ${c}"
  fi
done

echo "=== 13. ESTADO DO POSTGRESQL ==="
if docker inspect territorios-postgres --format 'PostgresStatus={{.State.Status}} Health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} StartedAt={{.State.StartedAt}}' 2>/dev/null; then
  :
else
  echo "REQUER_SESSAO_ROOT_OU_SOCKET_DOCKER: docker inspect territorios-postgres"
fi

echo "=== 14 & 15. NGINX VERSAO, ESTADO E ROTAS TERRITORIOS (SOMENTE LEITURA) ==="
nginx -v 2>&1 || true
systemctl is-active nginx 2>/dev/null || echo "NAO_CONFIRMAVEL: systemctl is-active nginx"
if nginx -T 2>/dev/null | grep -nE 'location.*territorios|export-pdf|export-png|18090|18092|territorios-secti'; then
  :
else
  echo "REQUER_SESSAO_ROOT_PARA_NGINX_T: nginx -T | grep -nE 'territorios|export-pdf|export-png|18090|18092'"
fi

echo "=== 16. ESPACO DISPONIVEL NOS FILESYSTEMS RELEVANTES ==="
df -h / /opt /root 2>/dev/null || df -h / /opt

echo "=== 17. FERRAMENTAS OBRIGATORIAS PARA R14.13 ==="
for cmd in tar python3 sha256sum stat find visudo getfacl setfacl flock; do
  if p="$(command -v "$cmd" 2>/dev/null)"; then
    echo "TOOL_OK | ${cmd} -> ${p}"
  else
    if [[ -x "/usr/sbin/${cmd}" ]]; then
      echo "TOOL_IN_SBIN | ${cmd} -> /usr/sbin/${cmd}"
    else
      echo "TOOL_AUSENTE_OU_NAO_NO_PATH | ${cmd}"
    fi
  fi
done

echo "=== 18. BACKUPS ANTERIORES ==="
if [[ -r /root ]]; then
  ls -ld /root/territorios-r14-* /root/.territorios-* 2>/dev/null || echo "NENHUM_BACKUP_ANTERIOR_EM_/root"
else
  echo "REQUER_SESSAO_ROOT_PARA_INSPECIONAR_/root: ls -ld /root/territorios-r14-*"
fi

echo "=== FIM DA PRE-INSPECAO READ-ONLY ==="
