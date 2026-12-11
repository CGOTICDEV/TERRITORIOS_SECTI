# Plano Operacional de Instalação Controlada — R14.15 (Uso Futuro Autorizado)

> **AVISO:** Este documento descreve o procedimento operacional padrão para uma **eventual** instalação futura do pacote **R14.15** mediante autorização administrativa explícita. **Nenhuma instalação, transferência (SSH/SCP) ou alteração na VPS ocorre durante esta etapa documental.**

---

## 1. Pré-condições e Artefato Oficial R14.15

- Autorização administrativa formal registrada para janela de manutenção na VPS `srv1070397` (`72.61.132.112`).
- Sessão administrativa `root` disponível para executar verificações, instalação e eventual reversão.
- Artefato único congelado e validado da release **R14.15**:
  - Pacote TAR: `audit-r14.15/release-r14.15/territorios-r14-15-install-pkg.tar.gz`
  - **SHA-256 do TAR:** `c557e6d783e60106ee64317184a6c7fbdee2ffd7c2c0e80533e73bdb9528686b`
  - Manifesto: `audit-r14.15/release-r14.15/COMPONENT_HASHES.sha256`
- Os **9 componentes** empacotados em `territorios-r14-15-install-pkg.tar.gz` (proprietário `0:0`) devem corresponder exatamente aos hashes de `audit-r14.15/release-r14.15/COMPONENT_HASHES.sha256`:

| Componente | Modo POSIX | SHA-256 Esperado (`COMPONENT_HASHES.sha256`) |
|---|---|---|
| `install.sh` | `0755` | `08256a261a1b2c032bbc623d23559d40f0801b643b5af53d2f59e31b174a38e3` |
| `restore.sh` | `0755` | `98f2cab1c3c87841ac57726b95130bd8530ba0a7d01a37a02f52c49211afcd82` |
| `restore-lib.sh` | `0755` | `6f35352be171a4db9b87d28ff5f40238811ab0bc582af9c91ba476c0dc242b3b` |
| `remote-deploy.sh` | `0755` | `1f3b707b0374c9f7ccdee10859b22d543a64e59fa19d60ddc2fe4d486ee241bb` |
| `territorios-deploy.sudoers` | `0440` | `ab7ea912ac1873b5bc14350d1394d390e61683a73d355f49d9d242d7a09e9411` |
| `uninstall.sh` | `0755` | `5b0174bbe621d732ded7053914c22f8d5980642b838d8cbf58936ace953c24b2` |
| `docker-compose.yml` | `0644` | `ee8682057205079e795f8fd47811faefe8bb226051dd5da4f8799938e5866d89` |
| `VALIDATION_CHECKLIST.md` | `0644` | `d7f7fdd7991f20038f55f5aa2dac89ca8584eb8e7486dae7fe4fe679e2fd76a6` |
| `REVERSION_PLAN.md` | `0644` | `6dccd77f2fd29e689ef2942b52ffdd6496713ed95f73b599baed276a8d55e358` |

- Espaço livre suficiente em `/root` e `/opt` para comportar o backup integral de `/opt/territorios` e históricos.
- **Invariante obrigatória de preservação dos serviços de infraestrutura:** a instalação **não** deve executar `docker compose down`, **não** pode reiniciar, parar ou recriar `territorios-export`, e **não** pode alterar, reiniciar ou interromper `territorios-postgres` (PostgreSQL).

---

## 2. Confirmação Independente da Identidade do Servidor (SSH Fingerprint)

Os fingerprints historicamente observados para `72.61.132.112`:
- `ED25519`: `SHA256:TQ0KkxrYTRmom3hBV+vhBqaJ2g9IYrxaAngUfFHBsuU`
- `RSA`: `SHA256:nJbITJUIfhuB9YSM38GNsnpPJpPwN/tZgAAfyGjsWIc`
- `ECDSA`: `SHA256:Cs735XPDMKD0DH13isX+NEuJQSIvta2kFGGkJOyc0lo`

**Procedimento obrigatório antes de qualquer transferência ou conexão SSH administrativa da estação de deploy:**
1. Acessar o painel web/console serial out-of-band do provedor da VPS (canal independente do SSH).
2. No console do provedor, executar apenas leitura das chaves públicas do host:
   ```bash
   for k in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$k" -E sha256; done
   ```
3. Comparar caractere por caractere os fingerprints exibidos no console do provedor com os registros do `%USERPROFILE%\.ssh\known_hosts` na estação Windows.
4. Somente após confirmação independente, declarar o fingerprint oficial e remover alertas de TOFU.

---

## 3. Conferência dos Hashes Locais e Pós-Transferência (R14.15)

1. Conferir localmente antes de enviar (`audit-r14.15/release-r14.15/`):
   ```bash
   (cd audit-r14.15/release-r14.15 && grep 'territorios-r14-15-install-pkg.tar.gz' COMPONENT_HASHES.sha256 | sha256sum -c -)
   ```
   Confirmar `territorios-r14-15-install-pkg.tar.gz: OK` (`c557e6d783e60106ee64317184a6c7fbdee2ffd7c2c0e80533e73bdb9528686b`).
2. Na VPS (em diretório temporário restrito de `root`, modo `0700`), após transferir exclusivamente em janela autorizada `territorios-r14-15-install-pkg.tar.gz` e `COMPONENT_HASHES.sha256`:
   ```bash
   sha256sum territorios-r14-15-install-pkg.tar.gz
   mkdir -m 0700 /root/r14-15-stage
   tar --same-permissions --same-owner -xzf territorios-r14-15-install-pkg.tar.gz -C /root/r14-15-stage
   (cd /root/r14-15-stage && grep -v 'territorios-r14-15-install-pkg.tar.gz' ../COMPONENT_HASHES.sha256 | sha256sum -c -)
   ```
3. Validar sintaxe shell e regras sudoers antes de prosseguir:
   ```bash
   (cd /root/r14-15-stage && bash -n install.sh restore.sh restore-lib.sh remote-deploy.sh uninstall.sh && visudo -c -f territorios-deploy.sudoers)
   ```

---

## 4. Inspeção Final Read-Only do Estado da VPS e ACLs Originais

Em sessão `root`, executar sem modificações o script `audit-r14.15/VPS_READONLY_PREFLIGHT.sh` e registrar a saída com data/hora. Antes de qualquer alteração no sistema de arquivos, confirmar obrigatoriamente:

1. **Inexistência de laboratório e integridade da cadeia de diretórios:**
   - `/etc/territorios/lab.conf` **ausente** e nenhum symlink em `/opt`, `/opt/territorios`, `web/`, `export/`, `docker-compose.yml` ou `.env`.
   - Integridade e variáveis atuais de `/opt/territorios/docker-compose.yml` e `/opt/territorios/.env` (`WEB_TAG`, `EXPORT_TAG=e1`, sem expor segredos em logs).
2. **Ferramentas obrigatórias presentes:**
   - `tar`, `python3`, `sha256sum`, `stat`, `find`, `visudo`, `getfacl`, `setfacl` e `flock`.
3. **Verificação explícita das ACLs originais antes de qualquer alteração:**
   ```bash
   getfacl -p /opt/territorios /opt/territorios/docker-compose.yml /opt/territorios/.env /opt/territorios/web /opt/territorios/export
   ```
   - Verificar e registrar especificamente o acesso nomeado original de **`joaovsantos`** em `/opt/territorios/.env` (ex.: entrada `user:joaovsantos:...`) e eventuais ACLs em `web/` e `export/` antes de o `install.sh` iniciar a criação do backup e a blindagem root-only.
4. **Linha de base obrigatória de preservação de containers:**
   Registrar antes da instalação:
   - `territorios-export`: **Container ID**, **Image ID**, **`StartedAt`**, **Config Hash**, **`EXPORT_TAG=e1`** e estado `healthy`.
   - `territorios-postgres`: Container ID, Image ID, `StartedAt` e estado `healthy`.
   ```bash
   docker inspect territorios-export --format 'ID={{.Id}} ImageID={{.Image}} StartedAt={{.State.StartedAt}} Status={{.State.Status}} Health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}'
   docker inspect territorios-export --format '{{json .Config}} {{json .HostConfig}}' | sha256sum
   docker inspect territorios-postgres --format 'ID={{.Id}} ImageID={{.Image}} StartedAt={{.State.StartedAt}} Status={{.State.Status}} Health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}'
   ```

---

## 5. Backup Verificável — Contrato Legado Compatível (`format_version=r14.13`)

- O próprio `/root/r14-15-stage/install.sh` cria automaticamente o backup integral **antes de qualquer mutação** no diretório:
  `/root/territorios-r14-13-backup-<INSTALL_ID>-<ATTEMPT_ID>` (modo `0700`, proprietário `0:0`).
- **Contrato de compatibilidade do backup:**
  - Tanto o prefixo histórico do diretório (`/root/territorios-r14-13-backup-*`) quanto o campo `format_version=r14.13` gravado em `BACKUP_COMPLETE` pelo `install.sh` e validado pelo `restore-lib.sh` compõem o **contrato de backup legado compatível** mantido intencionalmente pelo pacote congelado R14.15.
  - **`format_version=r14.13` identifica o formato estrutural do backup e da restauração transacional, não a versão do release instalado (R14.15).** Esse contrato e seus prefixos históricos não devem ser alterados.
- Artefatos gerados e verificados dentro do diretório de backup antes de qualquer `chown`/`chmod`:
  - `state.env`, `docker-compose.yml.bak`, `env.bak`, `.bak` administrativos pré-existentes (se aplicável);
  - `app-tree.tar` (`--acls --xattrs --numeric-owner --preserve-permissions --same-owner`);
  - `metadata.json` (UID, GID, modo, xattrs, `mtime_ns`, SHA-256 por caminho);
  - `base-dir.facl` e `acls.facl` (preservando integralmente as ACLs originais de `/opt/territorios` e de toda a árvore, incluindo o acesso nomeado de `joaovsantos` em `/opt/territorios/.env`);
  - `MANIFEST.sha256` e marcador atômico `BACKUP_COMPLETE` vinculado a `format_version=r14.13`, `install_id`, `attempt_id`, `base_dir=/opt/territorios`, `dest_exec` e `dest_sudoers`.

---

## 6. Instalação Controlada (R14.15)

Em sessão administrativa `root` na VPS:
```bash
/root/r14-15-stage/install.sh
```
- Confirmar saída `INSTALL_OK backup=/root/territorios-r14-13-backup-<INSTALL_ID>-<ATTEMPT_ID>` e código de saída `0`.
- Durante a execução, o `install.sh`:
  - Define `root:root` e modo `755` em `/opt/territorios`, `644` em `docker-compose.yml`, `600` + `setfacl -b` em `.env` (removendo ACLs estendidas do `.env` operacional ativo, inclusive `joaovsantos`, enquanto mantém a cópia original íntegra no backup `acls.facl`/`app-tree.tar`), `chown -R root:root` em `web/` e `export/`, e cria `.deploy-history/contexts` (`root:root`, `0700`).
  - Instala `/usr/local/libexec/territorios/remote-deploy.sh` (`root:root`, `0755`) e instala atomicamente `/etc/sudoers.d/territorios-deploy` (`root:root`, `0440`) validado via `visudo -c`.
  - **Não** executa `docker compose down`, **não** reinicia ou recria `territorios-export`, **não** altera `territorios-postgres` e **não** modifica configurações de Nginx.

---

## 7. Validação do Executor R14.15 e Blindagem do `.env`

```bash
stat -c '%U:%G %a %n' /usr/local/libexec/territorios /usr/local/libexec/territorios/remote-deploy.sh /opt/territorios/.env
sha256sum /usr/local/libexec/territorios/remote-deploy.sh
getfacl -p --omit-header --numeric /opt/territorios/.env
test ! -e /etc/territorios/lab.conf && echo "LAB_CONF_AUSENTE_OK"
```
Confirmar obrigatoriamente:
- `/usr/local/libexec/territorios` e `/usr/local/libexec/territorios/remote-deploy.sh`: `root:root 755`.
- SHA-256 de `/usr/local/libexec/territorios/remote-deploy.sh`:
  `1f3b707b0374c9f7ccdee10859b22d543a64e59fa19d60ddc2fe4d486ee241bb`.
- `/opt/territorios/.env`: `root:root 600` e exclusivamente `user::rw-`, `group::---`, `other::---` (zero ACLs estendidas ativas).
- `/etc/territorios/lab.conf`: ausente.

---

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
- `sudo -l -U secti-gustavo` autoriza exclusivamente `^rollback$` e `^deploy --target web --stream-tar --sha256 [0-9a-f]{64} --size [1-9][0-9]{0,9}$` com `env_reset, !setenv, !use_pty`.

---

## 9. Validação Controlada do Fluxo Frontend-Only

Na estação Windows ou usuário autorizado (somente após aprovação operacional):
1. Verificar recusa de alvo proibido (invocação com `--target export` ou `--target both` deve falhar na validação do comando / ser negada pelo `sudo`).
2. Opcionalmente em janela validada, executar um deploy `web` e rollback `web`, confirmando que `EXPORT_TAG=e1`, `territorios-export` e `territorios-postgres` permanecem intocados.

---

## 10. Critérios de Interrupção Imediata

Abortar imediatamente e acionar recuperação se ocorrer qualquer um dos eventos:
- Divergência de hash SHA-256 no pacote R14.15 (`COMPONENT_HASHES.sha256`), em `docker-compose.yml` ou no `.env` da VPS.
- Presença de `/etc/territorios/lab.conf` ou symlink em `/opt`, `/opt/territorios`, `web/`, `export/`, `.deploy-history`, `docker-compose.yml` ou `.env`.
- Ausência de qualquer ferramenta obrigatória (`tar`, `python3`, `sha256sum`, `stat`, `find`, `visudo`, `getfacl`, `setfacl`, `flock`).
- Falha no `visudo -c`, falha na verificação de política root-only do `.env`, ou qualquer alteração inesperada em `territorios-export` ou `territorios-postgres`.

---

## 11. Procedimento de Recuperação e Reversão Integral

- **Falha ou sinal tratável (`SIGINT`, `SIGTERM`, `SIGHUP`) durante `install.sh`:** a restauração transacional automática via `restore_from_backup` é acionada pelo próprio instalador.
- **Falha por `SIGKILL`, queda abrupta de conexão ou necessidade de reversão manual pós-instalação:**
  ```bash
  /root/r14-15-stage/restore.sh /root/territorios-r14-13-backup-<INSTALL_ID>-<ATTEMPT_ID>
  ```
  - Conferir saída `REVERSION_OK backup=/root/territorios-r14-13-backup-...` e código de saída `0`.
  - O `restore.sh` valida `format_version=r14.13` (contrato compatível), verifica `MANIFEST.sha256`, restaura conteúdo integral, proprietários, modos, timestamps, xattrs e ACLs originais de toda a árvore (restaurando inclusive a ACL nomeada de `joaovsantos` no `/opt/territorios/.env`, quando presente antes da instalação).
  - **Proibido** executar `docker compose down`, reiniciar/recriar `territorios-export` ou alterar `territorios-postgres`.

---

## 12. Verificação Pós-Instalação e Preservação Obrigatória dos Serviços

Cumprir integralmente `/root/r14-15-stage/VALIDATION_CHECKLIST.md` (do pacote R14.15 extraído) e conferir:
1. **Preservação obrigatória de `territorios-export` (comparar com a linha de base da Seção 4):**
   - Mesmo **Container ID**;
   - Mesmo **Image ID**;
   - Mesmo **`StartedAt`**;
   - Mesmo **Config Hash**;
   - **`EXPORT_TAG=e1`** inalterada no `.env` e estado `healthy`.
2. **Preservação de infraestrutura associada:**
   - `territorios-postgres` ativo e `healthy`, sem reinício ou recriação;
   - Nginx operando normalmente e endpoints `https://observatoriocti.secti.ba.gov.br/territorios/`, `/api/export-png` e `/api/export-pdf` respondendo com conteúdo válido.
3. Remover `/root/r14-15-stage` somente após estabilização; **preservar** integralmente `/root/territorios-r14-13-backup-*`.
