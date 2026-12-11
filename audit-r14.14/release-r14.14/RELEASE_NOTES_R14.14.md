# Release Notes — Pacote R14.14 (`release-r14.14`)

**Origem:** `audit-r14.14/audit-r14.13/package/`  
**Pacote TAR:** `territorios-r14-14-install-pkg.tar.gz`  
**SHA-256 do TAR:** `89017f3d4604bfabb2ae14b1e9e20a9a99dd57b45c1f23466e72b88d81c38d5a`  
**Base anterior:** Pacote R14.13 (`territorios-r14-13-install-pkg.tar.gz`, SHA-256 `ae07f23e8ec9b0bc24008afe96911d9b7fee888839731e4a1d1fcfbcd32a4275`, preservado intacto em `audit-r14.13/`).

---

## 1. Resumo das Alterações (R14.13 -> R14.14)

Somente **2 arquivos** foram alterados para impor e verificar a política estrita **root-only (`0:0`, `0600`, sem ACLs POSIX estendidas)** no arquivo `.env` operacional e nos arquivos temporários usados em substituições atômicas:

1. **`install.sh`** (`62ae4d1ca16eb8437fa0787b79522cf7f5a8c4fdd1c001df380026d664ca69ce` -> `08256a261a1b2c032bbc623d23559d40f0801b643b5af53d2f59e31b174a38e3`):
   - Aplica `setfacl -b "${BASE_DIR}/.env"` e `chmod 600 "${BASE_DIR}/.env"` após `chown root:root` e `chmod 600` (mantendo o backup prévio de ACLs em `acls.facl` inalterado).
   - Valida via Python/`getfacl` que `.env` é arquivo regular (não symlink), pertence a `0:0`, tem modo `0600`, não possui xattrs `system.posix_acl_*` e contém exclusivamente `user::rw-`, `group::---`, `other::---`.

2. **`remote-deploy.sh`** (`702b673337377f25ac054a8f764a84fbd903c51cfe6b10c4cbbedc2bdb46128d` -> `99cddff39dc87dbb95c0c2f0ebd80acadb2ce5c8dffedff545d3c1a957e6911b`):
   - Adiciona `verify_env_root_only_policy()` e `enforce_env_root_only_policy()`.
   - Em `update_env_atomic()`: aplica `enforce_env_root_only_policy` em `tmp_env` antes de `mv -f` (abortando sem substituir `.env` em falha) e revalida com `verify_env_root_only_policy "$ENV_FILE"` após a substituição.
   - Em `restore_env_from_backup()`: aplica `enforce_env_root_only_policy` em `tmp_restore` e em `tmp_rec` antes de `mv -f`, validando tags e ausência de ACL estendida após a substituição.

### Componentes Idênticos ao R14.13 Original (7 arquivos)
- `restore.sh`: `98f2cab1c3c87841ac57726b95130bd8530ba0a7d01a37a02f52c49211afcd82`
- `restore-lib.sh`: `6f35352be171a4db9b87d28ff5f40238811ab0bc582af9c91ba476c0dc242b3b`
- `territorios-deploy.sudoers`: `ab7ea912ac1873b5bc14350d1394d390e61683a73d355f49d9d242d7a09e9411`
- `uninstall.sh`: `5b0174bbe621d732ded7053914c22f8d5980642b838d8cbf58936ace953c24b2`
- `docker-compose.yml`: `ee8682057205079e795f8fd47811faefe8bb226051dd5da4f8799938e5866d89`
- `VALIDATION_CHECKLIST.md`: `d7f7fdd7991f20038f55f5aa2dac89ca8584eb8e7486dae7fe4fe679e2fd76a6`
- `REVERSION_PLAN.md`: `6dccd77f2fd29e689ef2942b52ffdd6496713ed95f73b599baed276a8d55e358`

---

## 2. Escopo Funcional Mantido

Nenhuma alteração em `WEB_TAG`/`EXPORT_TAG`, segredos do `.env`, lógica Docker, Compose, `territorios-export`, PostgreSQL, Nginx, SSH ou regras `sudoers`. Continua exigindo `acl` (`getfacl`/`setfacl`) na VPS.

---

## 3. Evidências e Validações Executadas Localmente

- `audit-r14.14/tests/test-env-acl-hardening.sh`: **9/9 cenários aprovados** (`ALL_ENV_ACL_HARDENING_TESTS_PASSED`, incluindo falha simulada de `setfacl -b` em `tmp_restore` e `tmp_rec`, além de herança `d:u:nobody:rwx`), registrados em `audit-r14.14/logs/env-acl-hardening.log`.
- Empacotamento e conferência (`audit-r14.14/logs/release-r14-14-packaging.log`): `tar -tzf`, `tar -tvzf` (`0/0`, modos `0755`/`0644`/`0440`), `diff -ru` zerado contra a origem, `sha256sum -c COMPONENT_HASHES.sha256` (`10/10 OK`), `bash -n` (`BASH_N_RELEASE_ALL_OK`) e `visudo -c -f` (`parsed OK`).
- Nenhum acesso ou alteração realizada na VPS de produção (`srv1070397`).
