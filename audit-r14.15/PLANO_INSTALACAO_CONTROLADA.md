# Plano Operacional de Instalação Controlada — R14.13 (Uso Futuro Autorizado)

> **AVISO:** Este documento descreve o procedimento padrão para uma **eventual** instalação futura mediante autorização explícita. **Nenhuma etapa abaixo deve ser executada durante a R14.15.**

---

## 1. Pré-condições

- Autorização administrativa formal registrada para janela de manutenção na VPS `srv1070397`.
- Sessão administrativa `root` disponível para executar instalação, verificações e eventual reversão.
- Artefato único congelado e validado: `audit-r14.13/territorios-r14-13-install-pkg.tar.gz` (SHA-256 `ae07f23e8ec9b0bc24008afe96911d9b7fee888839731e4a1d1fcfbcd32a4275`).
- Espaço livre suficiente em `/root` e `/opt` para comportar o backup integral de `/opt/territorios` + históricos.

## 2. Confirmação Independente da Identidade do Servidor (SSH Fingerprint)

Os fingerprints historicamente observados:
- ED25519: `SHA256:TQ0KkxrYTRmom3hBV+vhBqaJ2g9IYrxaAngUfFHBsuU`
- RSA: `SHA256:nJbITJUIfhuB9YSM38GNsnpPJpPwN/tZgAAfyGjsWIc`
- ECDSA: `SHA256:Cs735XPDMKD0DH13isX+NEuJQSIvta2kFGGkJOyc0lo`

**Procedimento obrigatório antes de qualquer conexão SSH da estação de deploy:**
1. Acessar o painel web/console serial out-of-band do provedor da VPS (canal independente do SSH).
2. No console do provedor, executar apenas leitura das chaves públicas do host:
   ```bash
   for k in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$k" -E sha256; done
   ```
3. Comparar caractere por caractere os fingerprints exibidos no console do provedor com os registros do `%USERPROFILE%\.ssh\known_hosts` na estação Windows.
4. Somente após confirmação independente, declarar o fingerprint oficial e remover alertas de TOFU.

## 3. Conferência dos Hashes Locais e Pós-Transferência

1. Conferir localmente antes de enviar:
   ```bash
   sha256sum -c audit-r14.13/COMPONENT_HASHES.sha256
   ```
2. Na VPS (em diretório temporário restrito de `root`, modo `0700`), após copiar `territorios-r14-13-install-pkg.tar.gz` e `COMPONENT_HASHES.sha256`:
   ```bash
   sha256sum territorios-r14-13-install-pkg.tar.gz
   mkdir -m 0700 /root/r14-13-stage
   tar --same-permissions --same-owner -xzf territorios-r14-13-install-pkg.tar.gz -C /root/r14-13-stage
   (cd /root/r14-13-stage && sha256sum -c ../COMPONENT_HASHES.sha256 --ignore-missing)
   ```
3. Verificar `bash -n install.sh restore.sh restore-lib.sh remote-deploy.sh` e `visudo -c -f territorios-deploy.sudoers`.

## 4. Inspeção Final Read-Only do Estado da VPS

Em sessão `root`, executar sem modificações o checklist `audit-r14.15/VPS_READONLY_PREFLIGHT.sh` e salvar a saída localmente com data/hora. Confirmar especialmente:
- `/etc/territorios/lab.conf` **ausente**.
- Integridade e conteúdo esperado de `/opt/territorios/docker-compose.yml` e `/opt/territorios/.env` (`WEB_TAG`, `EXPORT_TAG`).
- Todas as ferramentas obrigatórias presentes (`tar`, `python3`, `sha256sum`, `stat`, `find`, `visudo`, `getfacl`, `setfacl`, `flock`).
- Estado `healthy` e registro completo do container `territorios-export` (Container ID, Image ID, `StartedAt`, Config Hash).

## 5. Backup Verificável

- O próprio `/root/r14-13-stage/install.sh` cria automaticamente o backup integral antes de qualquer mutação em `/root/territorios-r14-13-backup-<INSTALL_ID>-<ATTEMPT_ID>` (modo `0700`, `0:0`), gerando:
  - `state.env`, `docker-compose.yml.bak`, `env.bak`, `.bak` administrativos (se existentes),
  - `app-tree.tar` (`--acls --xattrs --numeric-owner`),
  - `metadata.json` (UID, GID, modo, xattrs, `mtime_ns`, SHA-256),
  - `base-dir.facl` e `acls.facl`,
  - `MANIFEST.sha256` e marcador atômico `BACKUP_COMPLETE` vinculado a `format_version=r14.13`, `install_id`, `attempt_id` e `base_dir=/opt/territorios`.

## 6. Instalação Controlada

Em sessão administrativa `root` na VPS:
```bash
/root/r14-13-stage/install.sh
```
Confirmar saída `INSTALL_OK backup=/root/territorios-r14-13-backup-...` com código de saída `0`.

## 7. Validação do Executor

```bash
stat -c '%U:%G %a %n' /usr/local/libexec/territorios /usr/local/libexec/territorios/remote-deploy.sh
sha256sum /usr/local/libexec/territorios/remote-deploy.sh
test ! -e /etc/territorios/lab.conf && echo "LAB_CONF_AUSENTE_OK"
```
Confirmar `root:root 755` e SHA-256 `702b673337377f25ac054a8f764a84fbd903c51cfe6b10c4cbbedc2bdb46128d`.

## 8. Validação do Sudoers

```bash
stat -c '%U:%G %a %n' /etc/sudoers.d/territorios-deploy
visudo -c
sudo -l -U secti-gustavo
id secti-gustavo
```
Confirmar:
- Modo `0440` `root:root` e `visudo -c` OK.
- `secti-gustavo` **não** pertence ao grupo `docker`.
- `sudo -l -U secti-gustavo` autoriza exclusivamente `^rollback$` e `^deploy --target web --stream-tar --sha256 [0-9a-f]{64} --size [1-9][0-9]{0,9}$`.

## 9. Validação Controlada do Fluxo Frontend-Only

Na estação Windows autorizada (somente após aprovação para teste operacional):
1. Testar recusa negativa de alvo proibido (ex.: verificar que `--target export` falha na validação de `deploy.ps1` e seria negado pelo `sudoers`).
2. Opcionalmente em janela validada, executar um deploy `web` seguido de `-Rollback` observando preservação idêntica de `territorios-export`.

## 10. Critérios de Interrupção Imediata

Abortar imediatamente e acionar recuperação se ocorrer qualquer um dos eventos:
- Divergência de hash SHA-256 no pacote ou em `docker-compose.yml`/`.env` da VPS.
- Presença de `/etc/territorios/lab.conf` ou symlink em `/opt` / `/opt/territorios`.
- Ausência de qualquer ferramenta obrigatória (`getfacl`/`setfacl`/`flock`/`visudo`).
- Falha no `visudo -c` ou alteração inesperada do container `territorios-export`.

## 11. Procedimento de Recuperação

- Em caso de erro ou sinal (`SIGINT`, `SIGTERM`, `SIGHUP`) durante `install.sh`, o rollback transacional é acionado automaticamente.
- Em caso de `SIGKILL`, queda abrupta de conexão ou necessidade de reversão manual pós-instalação:
  ```bash
  /root/r14-13-stage/restore.sh /root/territorios-r14-13-backup-<INSTALL_ID>-<ATTEMPT_ID>
  ```
  Confirmar saída `REVERSION_OK backup=...` e código `0`. Não executar `docker compose down` nem reiniciar `territorios-export`.

## 12. Verificação Pós-Instalação

Cumprir integralmente `audit-r14.13/package/VALIDATION_CHECKLIST.md`:
- `territorios-export` com exatamente o mesmo Container ID, Image ID, `StartedAt`, `EXPORT_TAG=e1` e `healthy`.
- `territorios-postgres` e Nginx operando normalmente.
- Endpoints `https://observatoriocti.secti.ba.gov.br/territorios/`, `/api/export-png` e `/api/export-pdf` respondendo com conteúdo válido.
- Remover `/root/r14-13-stage` somente após estabilização; **preservar** `/root/territorios-r14-13-backup-*`.
