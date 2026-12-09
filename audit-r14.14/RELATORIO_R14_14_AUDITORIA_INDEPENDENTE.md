# Relatório de Auditoria Independente R14.14 — Pacote de Instalação R14.13

**Veredito:** `APPROVED`  
**Escopo da aprovação:** Aprovação técnica do pacote `audit-r14.13/` com base em inspeção direta e testes independentes em laboratório isolado (`WSL2 Ubuntu-24.04`). A VPS de produção (`srv1070397`) não foi acessada nem modificada.

---

## 1. Escopo e Ambiente

- **Objeto auditado:** `audit-r14.13/package/*`, `audit-r14.13/COMPONENT_HASHES.sha256` e `audit-r14.13/territorios-r14-13-install-pkg.tar.gz`.
- **Restrições cumpridas:** ZERO acesso à VPS de produção, ZERO SSH/SCP/deploy real, ZERO alteração em `audit-r14.13/` ou auditorias anteriores (`audit-r14.5/`..`audit-r14.12/`).
- **Ambiente de testes:** Fixtures e backups próprios criados em laboratório descartável isolado (`/var/lib/territorios-r14-14-lab`, `ext4` em WSL2 Ubuntu 24.04.5) e laboratório Docker isolado (`/var/lib/territorios-r14-7-lab/app`).

---

## 2. Hashes e Integridade do Pacote

Extraído `audit-r14.13/territorios-r14-13-install-pkg.tar.gz` em diretório limpo e validado integralmente (`PASS_SEC3_INTEGRITY_EXACT`, `audit-r14.14/logs/r14-14-audit.log`):

| Membro do TAR | SHA-256 Verificado | Modo / Dono no TAR |
|---|---|---|
| `.` | — | `0755` / `0:0` |
| `./install.sh` | `62ae4d1ca16eb8437fa0787b79522cf7f5a8c4fdd1c001df380026d664ca69ce` | `0755` / `0:0` |
| `./restore.sh` | `98f2cab1c3c87841ac57726b95130bd8530ba0a7d01a37a02f52c49211afcd82` | `0755` / `0:0` |
| `./restore-lib.sh` | `6f35352be171a4db9b87d28ff5f40238811ab0bc582af9c91ba476c0dc242b3b` | `0755` / `0:0` |
| `./remote-deploy.sh` | `702b673337377f25ac054a8f764a84fbd903c51cfe6b10c4cbbedc2bdb46128d` | `0755` / `0:0` |
| `./uninstall.sh` | `5b0174bbe621d732ded7053914c22f8d5980642b838d8cbf58936ace953c24b2` | `0755` / `0:0` |
| `./territorios-deploy.sudoers` | `ab7ea912ac1873b5bc14350d1394d390e61683a73d355f49d9d242d7a09e9411` | `0440` / `0:0` |
| `./docker-compose.yml` | `ee8682057205079e795f8fd47811faefe8bb226051dd5da4f8799938e5866d89` | `0644` / `0:0` |
| `./VALIDATION_CHECKLIST.md` | `d7f7fdd7991f20038f55f5aa2dac89ca8584eb8e7486dae7fe4fe679e2fd76a6` | `0644` / `0:0` |
| `./REVERSION_PLAN.md` | `6dccd77f2fd29e689ef2942b52ffdd6496713ed95f73b599baed276a8d55e358` | `0644` / `0:0` |
| `territorios-r14-13-install-pkg.tar.gz` | `ae07f23e8ec9b0bc24008afe96911d9b7fee888839731e4a1d1fcfbcd32a4275` | `sha256sum -c` OK |

- `diff -ru` entre `audit-r14.13/package/` e o conteúdo extraído do TAR retornou zero diferenças; zero arquivos extras ou omitidos; `bash -n` e `visudo -c -f` aprovados.

---

## 3. Análise Individual de F1–F6

### F1 — Tratamento de sinais (`CORRIGIDO E VERIFICADO INDEPENDENTEMENTE`)
- `install.sh` captura `SIGINT` (`130`), `SIGTERM` (`143`), `SIGHUP` (`129`) e `EXIT`, com guarda `CLEANUP_DONE=1` contra execução dupla, bloqueio de sinais durante a recuperação (`trap '' INT TERM HUP`) e registro em `install-state.log`.
- **Teste independente com 2º sinal durante a recuperação:** `PASS_F1_SECOND_SIGTERM_DURING_RECOVERY_BLOCKED_AND_RESTORED rc=143` (segundo `SIGTERM` disparado dentro do `setfacl` durante `restore_from_backup()` não interrompeu a restauração, mantendo `RESTORE_OK` e `rc=143`).
- `SIGINT`, `SIGHUP` e `SIGKILL` + recuperação manual posterior via `restore.sh` aprovados (`PASS_F1_INT_RC_130`, `PASS_F1_HUP_RC_129`, `PASS_F1_SIGKILL_RECOVERED_BY_RESTORE_SH rc_kill=137`).

### F2 — Restauração integral de conteúdo e metadados (`CORRIGIDO E VERIFICADO INDEPENDENTEMENTE`)
- Corrupção independente de `docker-compose.yml` e `.env`, remoção de `export/server.js` e substituição do symlink `web/alias.html` por arquivo regular foram integralmente revertidas pelo `restore.sh` (`PASS_F2_FULL_CONTENT_TIMESTAMPS_SYMLINKS_ACLS_XATTRS`), com igualdade de hashes SHA-256, UID, GID, modos (`1775`), ACLs, `xattrs`, links simbólicos e `mtime_ns` (de arquivos regulares e diretórios).

### F3 — Segurança do `restore.sh` (`CORRIGIDO E VERIFICADO INDEPENDENTEMENTE`)
- `restore.sh` utiliza a mesma biblioteca `restore-lib.sh` do instalador: valida ferramentas obrigatórias antes de remover/alterar destinos, bloqueia symlinks na cadeia ancestral de `BASE_DIR`, adquire trava exclusiva `flock` em `${BACKUP_DIR}/.restore.lock` (`PASS_F3_FLOCK_EXCLUSIVE_HELD`), acumula falhas sem interromper no primeiro item e executa verificação pós-restauração completa.

### F4 — Permissões do TAR (`CORRIGIDO E VERIFICADO INDEPENDENTEMENTE`)
- Todos os 10 membros do TAR de distribuição possuem proprietário `0:0` e modos estritos (`0755`, `0644`, `0440`, zero bits `0022`). Na origem do backup (`install.sh`), `FIFO` e `hardlink` foram rejeitados antes de qualquer mutação (`PASS_F4_FIFO_REJECTED`, `PASS_F4_HARDLINK_REJECTED`).

### F5 — Integridade e completude do manifesto (`CORRIGIDO E VERIFICADO INDEPENDENTEMENTE`)
- Conjunto esperado derivado independentemente de `state.env`. Rejeição comprovada para manifesto vazio, truncado, com arquivo omitido, arquivo extra, entrada duplicada, hash incorreto, caminho com `./` ou `/`, e TAR com symlink escapando da árvore (`PASS_F5_MANIFEST_*_REJECTED`, `PASS_F5_TAR_SYMLINK_ESCAPE_REJECTED`).

### F6 — Vínculo entre backup e instalação (`CORRIGIDO E VERIFICADO INDEPENDENTEMENTE`)
- Rejeição comprovada para outro `BASE_DIR`, `format_version` adulterado, `install_id` vazio e `attempt_id` vazio (`PASS_F6_OTHER_BASE_DIR_REJECTED`, `PASS_F6_BAD_VER_REJECTED`, `PASS_F6_NO_INST_REJECTED`, `PASS_F6_NO_ATT_REJECTED`).
- Comportamento observado: cópia do mesmo diretório de backup no mesmo host para outro caminho mantendo o mesmo `BASE_DIR` é aceita (`INFO_F6_COPIED_BACKUP_SAME_BASE_ALLOWED=0`).

---

## 4. Achados Adicionais e Análise de Segurança

- **Variáveis de ambiente e sudoers (`INFO` — mitigado):** `install.sh`, `restore.sh` e `restore-lib.sh` são executados exclusivamente pelo administrador `root` e não constam no `territorios-deploy.sudoers`. O único binário autorizado para `secti-gustavo` via `sudo -n` (`remote-deploy.sh`) possui `Defaults!... env_reset, !setenv, !use_pty` e ativa `STRICT_PRIVILEGED=1` quando `EUID=0`, travando `PATH`, `BASE_DIR=/opt/territorios`, alvo `web`, argumentos via regex estrita e cadeia ancestral sem symlinks.
- **`mtime_ns` em symlinks (`NOVO ACHADO — LOW`):** Observado empiricamente em `task-2312` (`web/alias.html`) que `restore-lib.sh` recria symlinks do TAR sem restaurar `mtime_ns` (`os.utime` pula `e["type"] == "l"`). Não afeta conteúdo, alvo do symlink, permissões efetivas nem segurança.
- **Campos `dest_exec`/`dest_sudoers` em `BACKUP_COMPLETE` (`NOVO ACHADO — LOW`):** `validate_backup_integrity()` valida obrigatoriamente `base_dir`, `install_id`, `attempt_id` e `format_version`, mas não bloqueia divergência textual de `dest_exec`/`dest_sudoers` no `BACKUP_COMPLETE` (`INFO_F6_OTHER_DEST_EXEC_RC=1` em teste falhou por ausência do diretório alvo, não por comparação do marcador). Risco residual baixo (requer `root` especificando variáveis de ambiente customizadas).
- **Janela sequencial na geração do backup (`INFO`):** `cp -a`, `metadata.json`, `tar` e `getfacl` executam sequencialmente; mitigado por execução administrativa exclusiva em manutenção e auto-validação cruzada (`validate_backup_integrity`) imediata entre `app-tree.tar` e `metadata.json`.

---

## 5. Testes Independentes Realizados

Suíte autoral R14.14: `audit-r14.14/tests/run-r14-14-audit.sh` (saída completa em `audit-r14.14/logs/r14-14-audit.log`, exit `0`, `ALL_R14_14_INDEPENDENT_TESTS_COMPLETED`):
- `PASS_SEC3_INTEGRITY_EXACT`
- `PASS_F1_SECOND_SIGTERM_DURING_RECOVERY_BLOCKED_AND_RESTORED rc=143`
- `PASS_F1_INT_RC_130`, `PASS_F1_HUP_RC_129`, `PASS_F1_SIGKILL_RECOVERED_BY_RESTORE_SH rc_kill=137`
- `PASS_F2_FULL_CONTENT_TIMESTAMPS_SYMLINKS_ACLS_XATTRS`
- `PASS_F3_FLOCK_EXCLUSIVE_HELD`
- `PASS_F4_FIFO_REJECTED`, `PASS_F4_HARDLINK_REJECTED`
- `PASS_F5_MANIFEST_EMPTY_REJECTED`, `PASS_F5_MANIFEST_TRUNCATED_REJECTED`, `PASS_F5_MANIFEST_OMITTED_REJECTED`, `PASS_F5_MANIFEST_EXTRA_REJECTED`, `PASS_F5_MANIFEST_DUP_REJECTED`, `PASS_F5_MANIFEST_BADHASH_REJECTED`, `PASS_F5_MANIFEST_SLASHPATH_REJECTED`, `PASS_F5_TAR_SYMLINK_ESCAPE_REJECTED`
- `PASS_F6_OTHER_BASE_DIR_REJECTED`, `PASS_F6_BAD_VER_REJECTED`, `PASS_F6_NO_INST_REJECTED`, `PASS_F6_NO_ATT_REJECTED`

---

## 6. Evidências e Logs

- `audit-r14.14/logs/r14-14-audit.log`
- `audit-r14.14/logs/fe-lab-regression.log`
- `audit-r14.14/logs/export-preservation.log`

---

## 7. Regressão Frontend-Only

Executada em laboratório isolado (`audit-r14.7.2/run-r14-7-2-tests.sh` -> `audit-r14.14/logs/fe-lab-regression.log`, exit `0`, `ALL_R14_7_2_TESTS_PASSED`):
- Valida cadeia ancestral sem symlinks, recuperação de snapshot ausente/simbólico, `ENOSPC` em stream (`tmpfs 2MiB`), instalação/idempotência com `visudo` antes e depois, atualização exclusiva de `territorios-web` via `WEB_TAG` e rollback manual exclusivo do frontend.

---

## 8. Preservação do Container `export`

Verificado no laboratório em `audit-r14.14/logs/fe-lab-regression.log` e `audit-r14.14/logs/export-preservation.log`:
- **Antes/Depois inalterados:**
  - Container ID: `f15bcd732b4b06db7823e0663661cd35b3928e589fb6a0f19fdf3273c406e2d1`
  - Image: `territorios-export:r147-e0` (`sha256:9d76e17f9b1bfddb0b977d5a95251a4caa18811ae42ebdd1579eda20a6504a6e`)
  - `StartedAt`: `2026-12-09T17:32:42.80089345Z`
  - `Health`: `healthy`
  - Config/HostConfig SHA-256: `787d1c401fefc10c6381c7281668f48eae59f19e4162bf900cc4fabda46debf1`
  - `.env`: `WEB_TAG=r147-w0`, `EXPORT_TAG=r147-e0` (inalterada)
  - `docker-compose.yml` SHA-256: `7d48a8c49e01a3dd02136828d2db97143ddfd06ab945a5b916153455f74bc659`
- **Conteúdo real PNG e PDF (via proxy web `127.0.0.1:28290`):**
  - `/api/export-png`: `600802` bytes, cabeçalho `89 50 4e 47 0d 0a 1a 0a`
  - `/api/export-pdf`: `645357` bytes, cabeçalho `%PDF-`

---

## 9. Riscos Residuais

- **`SIGKILL` (`kill -9`)** não pode ser interceptado pelo shell; mitigado integralmente pelo backup atômico prévio (`BACKUP_COMPLETE`) e pelo procedimento administrativo via `restore.sh` comprovado em `T_KILL`.
- **Diferença de `mtime_ns` em symlinks** após restauração (`LOW`, sem impacto funcional).
- **Confiabilidade dependente do estado prévio na VPS real (`srv1070397`)**, não modificada nesta auditoria.

---

## 10. Condições para Eventual Instalação na VPS

Caso seja autorizada futuramente uma instalação administrativa em `srv1070397`, devem ser cumpridas:
1. Conferir `sha256sum -c COMPONENT_HASHES.sha256` após transferência/extração em diretório protegido (`root:root`).
2. Executar `install.sh` exclusivamente em sessão `root` administrativa com `/opt/territorios/docker-compose.yml` e `.env` íntegros (conforme R14.8).
3. Validar `VALIDATION_CHECKLIST.md` pós-instalação (permissões, `visudo -c`, ausência de `/etc/territorios/lab.conf`, preservação de `territorios-export` e testes PNG/PDF).
4. Manter `/root/territorios-r14-13-backup-*` preservado para eventual reversão via `restore.sh`.
