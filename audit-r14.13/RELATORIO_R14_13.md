# Relatório Técnico R14.13 — Correção Crítica de Sinais, Restauração Integral e Integridade do Backup

**Veredito:** `APPROVED` (validação local e em laboratório isolado; produção não acessada nem modificada).

---

## 1. Resumo Executivo

A revisão **R14.13** corrigiu integralmente todos os seis achados (`F1`–`F6`) apontados pela auditoria independente R14.12 (`BLOCKED`), gerando um novo pacote versionado em `audit-r14.13/` sem alterar nenhum artefato das versões anteriores (`audit-r14.5/`, `audit-r14.7.2/`, `audit-r14.9/`, `audit-r14.10/`, `audit-r14.11/` ou `audit-r14.12/`).

Todos os 14 testes obrigatórios da R14.13 (`ALL_R14_13_TESTS_PASSED`) e as regressões frontend-only foram executados no laboratório isolado WSL2 (`Ubuntu-24.04`) e localmente no repositório Windows, mantendo inalterado o modelo exclusivamente frontend e o container `territorios-export`.

---

## 2. Classificação dos Achados R14.12 (`F1`–`F6`)

| ID | Achado Original R14.12 | Classificação R14.13 | Implementação e Evidência |
|---|---|---|---|
| **F1** | Ausência de tratamento para `SIGINT`, `SIGTERM` e `SIGHUP` em `install.sh` | **CORRIGIDO E TESTADO** | `install.sh` registra `handle_signal` para `INT` (`130`), `TERM` (`143`) e `HUP` (`129`), com guarda anti-reentrância (`CLEANUP_DONE=1`), bloqueio de sinais durante rollback (`trap '' INT TERM HUP`), trava exclusiva `flock` em `${BACKUP_DIR}/.restore.lock`, log de estado em `install-state.log` e recuperação administrativa pós-`SIGKILL` via `restore.sh`. Testado em `T1` (`PASS_T1_SIGINT_RC_130_AUTO_RESTORED`, `PASS_T1_SIGTERM_RC_143_AUTO_RESTORED`, `PASS_T1_SIGHUP_RC_129_AUTO_RESTORED`) e `T2` (`PASS_T2_SIGKILL_RECOVERED_BY_RESTORE_SH`). |
| **F2** | `restore_from_backup()` e `restore.sh` não extraíam `app-tree.tar` / conteúdo | **CORRIGIDO E TESTADO** | Ambos passaram a compartilhar `restore-lib.sh`, que extrai integralmente `web/`, `export/`, `docker-compose.yml`, `.env` e `.deploy-history` (quando existente) a partir de `app-tree.tar` via arquivo temporário + `os.replace`, reaplica UID/GID/modo/timestamps/`xattrs`/`ACLs` e valida hashes SHA-256 pós-restauração. Testado em `T3 & T14` após corrupção de HTML/compose/`.env` e remoção de `export/server.js` (`PASS_T3_AND_T14_FULL_CONTENT_AND_METADATA_RESTORED`). |
| **F3** | `restore.sh` sem validação de symlinks em `BASE_DIR`, pré-checagem de ferramentas ou verificação pós-restauração | **CORRIGIDO E TESTADO** | `restore.sh` delega a `restore_from_backup()` em `restore-lib.sh`: exige `tar`, `python3`, `sha256sum`, `stat`, `find`, `visudo`, `getfacl`, `setfacl` e `flock` antes de qualquer escrita (`T12`), valida cadeia ancestral sem symlinks (`T10`), coleta falhas por caminho sem ocultar a falha inicial (`T4`), verifica conteúdo/metadados/xattrs/ACLs pós-restauração e permite segunda tentativa (`T5`). |
| **F4** | Membros do TAR com permissões `0o777` de montagem `/mnt/c` | **CORRIGIDO E TESTADO** | Empacotamento via staging Linux com `install -m 0755`/`0644`/`0440` e `tar --numeric-owner --owner=0 --group=0`. Validado em `T13` (`PASS_T13_TAR_MODES_STRICT_POSIX`: zero bits `0022`, exatamente `0755`, `0644` e `0440`). |
| **F5** | Manifesto aceitava arquivos omitidos/extras/duplicados ou TAR inválido | **CORRIGIDO E TESTADO** | `validate_backup_integrity()` deriva o conjunto esperado independentemente de `state.env`, rejeita arquivos omitidos (`T7A`), extras (`T7B`), duplicados (`T7C`), hashes divergentes (`T8`), symlinks de escape, traversal `..` e caminhos absolutos (`T10`), além de conferir correspondência entre `app-tree.tar` e `metadata.json`. |
| **F6** | Backup aceito em outro `BASE_DIR` | **CORRIGIDO E TESTADO** | `BACKUP_COMPLETE` vincula `format_version=r14.13`, `install_id`, `attempt_id`, `base_dir`, `dest_exec` e `dest_sudoers`; `validate_backup_integrity()` rejeita qualquer `BASE_DIR` divergente (`PASS_T9_OTHER_BASE_DIR_REJECTED`). |

---

## 3. Novo Pacote e Hashes (`audit-r14.13/COMPONENT_HASHES.sha256`)

Todos os artefatos verificados com `sha256sum -c`, `bash -n` e `visudo -c -f`:

| Componente | SHA-256 | Permissões no TAR |
|---|---|---|
| `install.sh` | `62ae4d1ca16eb8437fa0787b79522cf7f5a8c4fdd1c001df380026d664ca69ce` | `0755` (`0/0`) |
| `restore.sh` | `98f2cab1c3c87841ac57726b95130bd8530ba0a7d01a37a02f52c49211afcd82` | `0755` (`0/0`) |
| `restore-lib.sh` | `6f35352be171a4db9b87d28ff5f40238811ab0bc582af9c91ba476c0dc242b3b` | `0755` (`0/0`) |
| `remote-deploy.sh` | `702b673337377f25ac054a8f764a84fbd903c51cfe6b10c4cbbedc2bdb46128d` | `0755` (`0/0`) |
| `territorios-deploy.sudoers` | `ab7ea912ac1873b5bc14350d1394d390e61683a73d355f49d9d242d7a09e9411` | `0440` (`0/0`) |
| `uninstall.sh` | `5b0174bbe621d732ded7053914c22f8d5980642b838d8cbf58936ace953c24b2` | `0755` (`0/0`) |
| `docker-compose.yml` | `ee8682057205079e795f8fd47811faefe8bb226051dd5da4f8799938e5866d89` | `0644` (`0/0`) |
| `VALIDATION_CHECKLIST.md` | `d7f7fdd7991f20038f55f5aa2dac89ca8584eb8e7486dae7fe4fe679e2fd76a6` | `0644` (`0/0`) |
| `REVERSION_PLAN.md` | `6dccd77f2fd29e689ef2942b52ffdd6496713ed95f73b599baed276a8d55e358` | `0644` (`0/0`) |
| `territorios-r14-13-install-pkg.tar.gz` | `ae07f23e8ec9b0bc24008afe96911d9b7fee888839731e4a1d1fcfbcd32a4275` | — |

---

## 4. Testes Obrigatórios R14.13 (`audit-r14.13/logs/r14-13-tests.log`)

Execução integral em `/var/lib/territorios-r14-13-lab` (`WSL2 Ubuntu-24.04`, exit code `0`, `ALL_R14_13_TESTS_PASSED`):
1. `PASS_T1_SIGINT_RC_130_AUTO_RESTORED`, `PASS_T1_SIGTERM_RC_143_AUTO_RESTORED`, `PASS_T1_SIGHUP_RC_129_AUTO_RESTORED`.
2. `PASS_T2_SIGKILL_RECOVERED_BY_RESTORE_SH` (morte por `SIGKILL` com `kill -9` durante `chown`, seguida de recuperação integral via `restore.sh`).
3. `PASS_T3_AND_T14_FULL_CONTENT_AND_METADATA_RESTORED` (corrupção de `web/index.html`, `docker-compose.yml`, `.env` e exclusão de `export/server.js`, restaurados com `diff -u before.json after.json` zerado).
4. `PASS_T4_AND_T5_DOUBLE_FAILURE_AND_SECOND_ATTEMPT` (falha de `setfacl` durante `restore_from_backup()` preservando `BACKUP_COMPLETE`, sem declarar `RESTORE_OK`, seguida de segunda tentativa bem-sucedida).
5. `PASS_T6_INCOMPLETE_BACKUP_REJECTED`.
6. `PASS_T7A_MANIFEST_OMITTED_FILE_REJECTED`, `PASS_T7B_MANIFEST_EXTRA_FILE_REJECTED`, `PASS_T7C_MANIFEST_DUPLICATE_REJECTED`.
7. `PASS_T8_TAMPERED_BACKUP_REJECTED`.
8. `PASS_T9_OTHER_BASE_DIR_REJECTED`.
9. `PASS_T10_SYMLINKS_AND_MALICIOUS_TAR_REJECTED`.
10. `PASS_T11_ENOSPC_NO_MUTATION` (`tmpfs 1M`).
11. `PASS_T12_MISSING_TOOLS_NO_MUTATION` (sem `setfacl`, rejeição antes de remover `sudoers`/executor).
12. `PASS_T13_TAR_MODES_STRICT_POSIX`.

---

## 5. Regressão Frontend-Only e Preservação do Container `export`

- **Laboratório Docker R14.7.2 (`audit-r14.13/logs/fe-lab-regression.log`):** `ALL_R14_7_2_TESTS_PASSED` (exit `0`) — deploy somente `web`, rollback somente `web`, `PASS_EXPORT_IDENTICAL_AFTER_VALID_DEPLOY`, `PASS_EXPORT_IDENTICAL_AFTER_FINAL_MANUAL_ROLLBACK`, `PASS_FINAL_PNG_AND_PDF_VALID`.
- **Inspeção do `territorios-export` no laboratório (`audit-r14.13/logs/export-preserve-r14-13.log`):**
  - Container ID: `433925ec0af3b157bb47dbb0d5ad407731bc61378854fd8e7535ee6e5b593d97` (idêntico antes e depois do fluxo de rollback/deploy `web`)
  - Image: `territorios-export:r147-e0` / `sha256:23cf6eed819c3205bb78998bc7fce9e617af02d69a1c4fdeefad4cc3a2d56961`
  - Config/HostConfig SHA-256: `fc7bbcf57fad27fee46441db2a55a21537d2f071bfb70584f12c77757fbcd814`
  - Tags no `.env` do laboratório: `WEB_TAG=r147-w0`, `EXPORT_TAG=r147-e0`
  - Endpoints reais no laboratório (`127.0.0.1:28290`): PNG (`89 50 4e 47 0d 0a 1a 0a`) e PDF (`%PDF-`) válidos.
- **PowerShell (`audit-r14.13/logs/ps-regression.log`):** todos os cenários concluídos com `ALL_R14_5_FE_POWERSHELL_TESTS_COMPLETED` (com aviso informativo `npm notice` no stderr tratado como record não fatal pelo `2>&1 | Tee-Object`, utilizando o harness local sem conexão à VPS real).
- **Vitest (`audit-r14.13/logs/vitest-regression.log`):** `Test Files 10 passed (10)`, `Tests 72 passed (72)` (exit `0`).

---

## 6. Veredito Final

**`APPROVED`** — Todos os seis achados (`F1`–`F6`) da auditoria R14.12 foram corrigidos e comprovados experimentalmente em laboratório isolado, sem impacto no fluxo frontend-only nem no container `territorios-export`. Nenhuma operação foi executada na VPS de produção (`srv1070397`).
