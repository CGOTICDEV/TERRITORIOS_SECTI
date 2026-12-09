# Relatório R14.15 — Pré-Validação e Prontidão para Instalação em Produção

**Classificação de Prontidão:** `READY_WITH_CONDITIONS`  
**Observação crítica:** A aprovação técnica do pacote em laboratório (`R14.14`) e a prontidão pré-instalação (`R14.15`) **não equivalem à autorização de instalação**. Nenhuma conexão, transferência ou alteração foi executada na VPS de produção (`srv1070397`) nesta etapa.

---

## 1. Integridade do Pacote R14.13 Congelado

Conferência direta em `audit-r14.15/logs/package-freeze-check.log` contra `audit-r14.13/COMPONENT_HASHES.sha256` (sem reconstrução ou modificação de `audit-r14.13/`):

| Artefato | Hash SHA-256 Verificado | Status |
|---|---|---|
| `audit-r14.13/territorios-r14-13-install-pkg.tar.gz` | `ae07f23e8ec9b0bc24008afe96911d9b7fee888839731e4a1d1fcfbcd32a4275` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/install.sh` | `62ae4d1ca16eb8437fa0787b79522cf7f5a8c4fdd1c001df380026d664ca69ce` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/restore.sh` | `98f2cab1c3c87841ac57726b95130bd8530ba0a7d01a37a02f52c49211afcd82` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/restore-lib.sh` | `6f35352be171a4db9b87d28ff5f40238811ab0bc582af9c91ba476c0dc242b3b` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/remote-deploy.sh` | `702b673337377f25ac054a8f764a84fbd903c51cfe6b10c4cbbedc2bdb46128d` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/territorios-deploy.sudoers` | `ab7ea912ac1873b5bc14350d1394d390e61683a73d355f49d9d242d7a09e9411` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/uninstall.sh` | `5b0174bbe621d732ded7053914c22f8d5980642b838d8cbf58936ace953c24b2` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/docker-compose.yml` | `ee8682057205079e795f8fd47811faefe8bb226051dd5da4f8799938e5866d89` | `FROZEN_HASH_OK` |
| `audit-r14.13/package/VALIDATION_CHECKLIST.md` | `d7f7fdd7991f20038f55f5aa2dac89ca8584eb8e7486dae7fe4fe679e2fd76a6` | `OK` |
| `audit-r14.13/package/REVERSION_PLAN.md` | `6dccd77f2fd29e689ef2942b52ffdd6496713ed95f73b599baed276a8d55e358` | `OK` |

---

## 2. Compatibilidade do Instalador

Examinados integralmente `install.sh`, `restore.sh`, `restore-lib.sh`, `remote-deploy.sh`, `territorios-deploy.sudoers`, `uninstall.sh`, `docker-compose.yml`, `VALIDATION_CHECKLIST.md` e `REVERSION_PLAN.md`:
- `install.sh` atua apenas nos metadados (`chown`/`chmod`) de `/opt/territorios`, `docker-compose.yml`, `.env`, `web/` e `export/`, cria `.deploy-history/contexts` (`0700` `root:root`), instala `/usr/local/libexec/territorios/remote-deploy.sh` (`0755` `root:root`) e valida/instala atomicamente `/etc/sudoers.d/territorios-deploy` (`0440` `root:root`).
- **Não sobrescreve** o `docker-compose.yml` nem o `.env` existentes na VPS com o Compose do pacote.
- **Impacto de `chown -R root:root` em `web/` e `export/`:** seguro para containers ativos (`Mounts=[]` na referência R14.8), compatível com `docker compose build web` e `up -d --no-deps web` via `remote-deploy.sh` como `root`, e remove a possibilidade de `secti-gustavo` adulterar o Compose, `.env` ou o diretório `export/`. Manutenção direta de `.env`/`export/` passará a exigir sessão administrativa `root`.

---

## 3. Inspeção da VPS e Data das Evidências

- **Dados históricos da VPS (`srv1070397`):** provenientes da inspeção administrativa **R14.8 (`2026-12-04`)**, nos quais foram observados: Ubuntu 24.04.3 LTS, `/opt/territorios` (`secti-gustavo:secti-gustavo`, `770`), `docker-compose.yml` (`664`, SHA-256 `6e318785...`), `.env` (`640`, `WEB_TAG=t3`, `EXPORT_TAG=e1`), `web/` (`750`), `export/` (`775`), ausência de `/opt/territorios/.deploy-history`, `/usr/local/libexec/territorios` e `/etc/territorios/lab.conf`, `secti-gustavo` fora do grupo `docker`, containers `territorios-web`, `territorios-export`, `territorios-postgres` e Nginx `1.24.0` ativos.
- **Data atual da R14.15 (`2026-12-09`):** **nenhuma nova consulta foi executada contra a VPS de produção** nesta etapa. Foi preparado e validado localmente (`bash -n`, checagem estática read-only e dry-run local em `audit-r14.15/logs/preflight-validation.log`) o script `audit-r14.15/VPS_READONLY_PREFLIGHT.sh` para coleta atualizada imediata em sessão administrativa autorizada antes da instalação.

---

## 4. Matriz de Impacto

Elaborada em `audit-r14.15/MATRIZ_IMPACTO_PRODUCAO.md`, cobrindo sistema de arquivos, executor, sudoers, containers (`territorios-web`, `territorios-export`, `territorios-postgres`) e Nginx.

---

## 5. Segurança do Backup e Restauração

- Verificado em R14.13/R14.14 que o `install.sh` só inicia mutações após gerar e validar integralmente em `/root/territorios-r14-13-backup-<INSTALL_ID>-<ATTEMPT_ID>` (`0700` `root:root`): conteúdo recursivo em `app-tree.tar`, metadados POSIX + `xattrs` + `mtime_ns` + hashes SHA-256 em `metadata.json`, ACLs (`base-dir.facl` e `acls.facl`), `docker-compose.yml.bak`, `env.bak`, `.bak` de executor/sudoers pré-existentes, `state.env`, `MANIFEST.sha256` completo e marcador `BACKUP_COMPLETE` vinculado a `base_dir`.
- Cobertura comprovada para restauração automática após falhas/sinais (`SIGINT`, `SIGTERM`, `SIGHUP`) e recuperação manual integral via `restore.sh` (inclusive pós-`SIGKILL` e após falha parcial).
- Pré-requisito crítico a confirmar via `VPS_READONLY_PREFLIGHT.sh` na VPS real: espaço livre em `/root` para o backup integral e disponibilidade de `tar`, `python3`, `sha256sum`, `stat`, `find`, `visudo`, `getfacl`, `setfacl` e `flock`.

---

## 6. Compatibilidade Docker / Nginx e Fluxo Frontend-Only

- **Docker Compose e `.env`:** conteúdo, variáveis (`WEB_TAG`, `EXPORT_TAG` e segredos), imagens, portas (`18090`, `18092`, `5432`), redes e volumes não são alterados pelo instalador.
- **Nginx:** nenhuma operação lê, altera ou reinicia `/etc/nginx` ou `/var/www/territorios-secti`; proxies `/territorios/` e `/api/export-pdf` permanecem inalterados.
- **`secti-gustavo`:** permanece fora do grupo `docker` e sem escrita em `/opt/territorios`, executando exclusivamente `rollback` e `deploy --target web --stream-tar --sha256 <64-hex> --size <bytes>` via `sudo -n` com `env_reset, !setenv, !use_pty`.

---

## 7. Fingerprint SSH e Estado de Confirmação

- Fingerprints historicamente observados (pendentes de confirmação oficial):
  - ED25519: `SHA256:TQ0KkxrYTRmom3hBV+vhBqaJ2g9IYrxaAngUfFHBsuU`
  - RSA: `SHA256:nJbITJUIfhuB9YSM38GNsnpPJpPwN/tZgAAfyGjsWIc`
  - ECDSA: `SHA256:Cs735XPDMKD0DH13isX+NEuJQSIvta2kFGGkJOyc0lo`
- **Estado atual:** **NÃO CONFIRMADO POR CANAL INDEPENDENTE.** Procedimento de verificação out-of-band pelo console do provedor documentado na Seção 2 de `audit-r14.15/PLANO_INSTALACAO_CONTROLADA.md`.

---

## 8. Riscos Residuais

- **`SIGKILL` durante instalação:** exige execução manual subsequente de `restore.sh` pelo administrador (procedimento testado em R14.13/R14.14).
- **Possível mudança na VPS desde `2026-12-04`:** o estado vivo da VPS (`secti-gustavo`, ferramentas instaladas como `acl`/`setfacl`, espaço livre em `/root`, integridade do Compose e `territorios-export`) precisa ser reconfirmado pelo `VPS_READONLY_PREFLIGHT.sh` no momento da janela.
- **`mtime_ns` em symlinks** (`LOW`, já documentado na R14.14): não afeta segurança ou funcionalidade.

---

## 9. Plano de Reversão e Plano Operacional

- Procedimento operacional completo de eventual instalação futura: `audit-r14.15/PLANO_INSTALACAO_CONTROLADA.md`.
- Plano de reversão: `audit-r14.13/REVERSION_PLAN.md` + `/caminho/do/pacote/restore.sh /root/territorios-r14-13-backup-...` (sem alterar ou reiniciar `territorios-export`).

---

## 10. Decisão Final e Pendências Administrativas

**Decisão:** **`READY_WITH_CONDITIONS`**

Não há bloqueadores técnicos no pacote congelado R14.13 nem incompatibilidades conhecidas com a arquitetura Docker/Nginx/frontend-only. Para conceder autorização futura de instalação na VPS, permanecem exclusivamente as seguintes **condições administrativas**:
1. Confirmar de forma independente os fingerprints SSH da VPS `srv1070397` via console do provedor.
2. Executar `audit-r14.15/VPS_READONLY_PREFLIGHT.sh` em sessão administrativa `root` atualizada e confirmar: ausência de `/etc/territorios/lab.conf`, espaço suficiente em `/root`, presença de `getfacl`/`setfacl`/`flock`/`visudo`, integridade de `docker-compose.yml`/`.env` e `territorios-export` `healthy`.
3. Registrar autorização explícita para a janela de instalação controlada (etapa posterior).
