# Plano de Reversão Administrativa — R14.13

Para reverter integralmente a instalação administrativa R14.13 na VPS (incluindo conteúdo de arquivos, executor anterior, `sudoers`, propriedade, permissões Unix, ACLs, xattrs e timestamps de `/opt/territorios`, `docker-compose.yml`, `.env`, `web/` e `export/`), **sem alterar ou reiniciar `territorios-export`**:

1. **Validar a integridade do pacote antes de executar qualquer script administrativo:**
   ```bash
   sha256sum -c COMPONENT_HASHES.sha256
   ```
   Confirmar que `restore.sh`, `restore-lib.sh` e `territorios-deploy.sudoers` passaram sem divergências.

2. **Executar o script de restauração verificada (inclui recuperação após `SIGKILL` ou queda abrupta):**
   ```bash
   chmod +x /caminho/do/pacote/restore.sh /caminho/do/pacote/restore-lib.sh
   /caminho/do/pacote/restore.sh /root/territorios-r14-13-backup-<TS>
   ```
   O script:
   - Verifica ferramentas obrigatórias (`tar`, `python3`, `sha256sum`, `stat`, `find`, `visudo`, `getfacl`, `setfacl`, `flock`) antes de qualquer alteração.
   - Valida a cadeia ancestral de `/opt/territorios` (sem symlinks) e a vinculação do backup (`format_version=r14.13`, `install_id`, `attempt_id`, `base_dir`).
   - Valida completude e hashes de `MANIFEST.sha256` (rejeitando arquivos omitidos, extras, duplicados ou adulterados) e inspeciona `app-tree.tar` e `metadata.json`.
   - Restaura `/etc/sudoers.d/territorios-deploy` e `/usr/local/libexec/territorios/remote-deploy.sh` (ou remove se não existiam) e valida `visudo -c`.
   - Restaura o conteúdo integral de `docker-compose.yml`, `.env`, `web/`, `export/` e `.deploy-history` (se existente) a partir de `app-tree.tar`, além de UID, GID, modos, timestamps, xattrs e ACLs.
   - Executa verificação pós-restauração por caminho (conteúdo SHA-256, metadados, ACLs e xattrs) e só imprime `REVERSION_OK` se zero falhas ocorrerem.

3. **Preservar containers e verificar serviço de exportação:**
   - **Não** executar `docker compose down`, `restart` ou recriar `territorios-export`.
   - Conferir `docker ps`, `https://observatoriocti.secti.ba.gov.br/territorios/`, `/api/export-png` e `/api/export-pdf`.
