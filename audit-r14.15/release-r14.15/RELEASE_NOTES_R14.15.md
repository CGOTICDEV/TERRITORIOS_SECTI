# RELEASE NOTES — Pacote de Instalação R14.15 (`territorios-r14-15-install-pkg.tar.gz`)

**Data de congelamento:** 2026-12-10T14:46:54-03:00  
**Origem autorizada:** `audit-r14.14/audit-r14.13/package/`  
**Destino congelado:** `audit-r14.15/release-r14.15/`  
**Log de empacotamento e validação:** `audit-r14.15/logs/release-r14-15-packaging.log`

---

## 1. Arquivos Gerados

- `audit-r14.15/release-r14.15/territorios-r14-15-install-pkg.tar.gz`  
  **SHA-256:** `c557e6d783e60106ee64317184a6c7fbdee2ffd7c2c0e80533e73bdb9528686b`
- `audit-r14.15/release-r14.15/COMPONENT_HASHES.sha256`
- `audit-r14.15/release-r14.15/RELEASE_NOTES_R14.15.md`

---

## 2. Inventário, Permissões POSIX e Hashes SHA-256 dos Componentes

Todos os 9 componentes empacotados possuem proprietário `0/0` (`root:root`) no arquivo TAR:

| Componente | Modo POSIX | Tamanho (bytes) | SHA-256 | Comparação vs R14.14 | Comparação vs R14.13 |
|---|---:|---:|---|---|---|
| `install.sh` | `0755` | 12771 | `08256a261a1b2c032bbc623d23559d40f0801b643b5af53d2f59e31b174a38e3` | Idêntico | Alterado (hardening ACL `.env`) |
| `remote-deploy.sh` | `0755` | 103119 | `1f3b707b0374c9f7ccdee10859b22d543a64e59fa19d60ddc2fe4d486ee241bb` | Alterado (`restore_env_from_backup()` pré-validado) | Alterado (hardening ACL `.env` + `restore_env_from_backup()`) |
| `restore.sh` | `0755` | 1143 | `98f2cab1c3c87841ac57726b95130bd8530ba0a7d01a37a02f52c49211afcd82` | Idêntico | Idêntico |
| `restore-lib.sh` | `0755` | 21847 | `6f35352be171a4db9b87d28ff5f40238811ab0bc582af9c91ba476c0dc242b3b` | Idêntico | Idêntico |
| `territorios-deploy.sudoers` | `0440` | 343 | `ab7ea912ac1873b5bc14350d1394d390e61683a73d355f49d9d242d7a09e9411` | Idêntico | Idêntico |
| `uninstall.sh` | `0755` | 442 | `5b0174bbe621d732ded7053914c22f8d5980642b838d8cbf58936ace953c24b2` | Idêntico | Idêntico |
| `docker-compose.yml` | `0644` | 1832 | `ee8682057205079e795f8fd47811faefe8bb226051dd5da4f8799938e5866d89` | Idêntico | Idêntico |
| `VALIDATION_CHECKLIST.md` | `0644` | 1261 | `d7f7fdd7991f20038f55f5aa2dac89ca8584eb8e7486dae7fe4fe679e2fd76a6` | Idêntico | Idêntico |
| `REVERSION_PLAN.md` | `0644` | 2189 | `6dccd77f2fd29e689ef2942b52ffdd6496713ed95f73b599baed276a8d55e358` | Idêntico | Idêntico |

---

## 3. Evolução e Diferenças Entre Versões

- **R14.13 (`ae07f23e8ec9b0bc24008afe96911d9b7fee888839731e4a1d1fcfbcd32a4275`):** Pacote base auditado em R14.14.
- **R14.14 (`89017f3d4604bfabb2ae14b1e9e20a9a99dd57b45c1f23466e72b88d81c38d5a`):** Adicionou hardening root-only (`root:root`, `0600`, sem ACLs POSIX estendidas via `setfacl -b`) em `install.sh` (`08256a261a1b2c032bbc623d23559d40f0801b643b5af53d2f59e31b174a38e3`) e em `remote-deploy.sh` (`99cddff39dc87dbb95c0c2f0ebd80acadb2ce5c8dffedff545d3c1a957e6911b`).
- **R14.15 (`c557e6d783e60106ee64317184a6c7fbdee2ffd7c2c0e80533e73bdb9528686b`):** Mantém o `install.sh` de R14.14 (`08256a26...`), os outros 7 arquivos idênticos a R14.13/R14.14, e incorpora em `remote-deploy.sh` (`1f3b707b0374c9f7ccdee10859b22d543a64e59fa19d60ddc2fe4d486ee241bb`) a correção de `restore_env_from_backup()` validada na suíte `test-env-acl-hardening.sh` (`ALL_ENV_ACL_HARDENING_TESTS_PASSED`), garantindo pré-hardening e pré-validação de `tmp_rec` e `tmp_restore` antes de `mv -f "$tmp_restore" "$ENV_FILE"`, evitando que `.env` ativo fique em estado divergente em caso de falha de `setfacl` durante a recuperação.

---

## 4. Validações Executadas no Empacotamento

1. **Listagem e permissões do TAR (`tar -tzf` / `tar -tvzf`):** Exatos 9 arquivos esperados (mais `./`), proprietário `0/0`, modos `0755` para scripts shell, `0440` para `territorios-deploy.sudoers` e `0644` para documentação e `docker-compose.yml`.
2. **Extração limpa e comparação (`diff -ru`):** 0 diferenças entre `audit-r14.14/audit-r14.13/package/` e a extração em `/tmp/r14-15-verify`.
3. **Verificação SHA-256 (`sha256sum -c`):** 10/10 (`OK`) para os 9 componentes e para `territorios-r14-15-install-pkg.tar.gz`.
4. **Sintaxe shell (`bash -n`):** `OK` para `install.sh`, `restore.sh`, `restore-lib.sh`, `remote-deploy.sh` e `uninstall.sh`.
5. **Validação sudoers (`visudo -c -f`):** `/tmp/r14-15-verify/territorios-deploy.sudoers: parsed OK`.
6. **Integridade de versões anteriores:**
   - `audit-r14.13/COMPONENT_HASHES.sha256`: 10/10 `OK`.
   - `audit-r14.14/release-r14.14/COMPONENT_HASHES.sha256`: 10/10 `OK`.

---

## 5. Ressalvas Operacionais Antes da Instalação na VPS

- **Dependência de sistema na VPS:** O pacote requer utilitários `acl` (`getfacl` e `setfacl`) presentes no host para aplicação e verificação da política root-only do `.env`.
- **Pré-requisitos operacionais pendentes:** Confirmação dos fingerprints SSH oficiais da VPS e execução da auditoria ao vivo pré-instalação (Etapa D1) ainda são necessárias antes de qualquer instalação em produção.
- **Nenhuma operação em produção:** Nenhuma conexão SSH/SCP, instalação, deploy ou rollback foi executada nesta etapa.
