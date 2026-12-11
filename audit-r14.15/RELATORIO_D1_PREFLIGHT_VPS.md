# Relatório Etapa D1 — Preflight Ao Vivo da VPS (R14.15)

**Conclusão:** `INCOMPLETE`  
**Data/Hora de início:** `2026-12-10T14:49:36-03:00`  
**Alvo previsto:** `72.61.132.112` (`srv1070397`, usuários `secti-gustavo` / `root`)  
**Log da tentativa:** `audit-r14.15/logs/d1-live-preflight-2026-12-10.log`

---

## 1. Verificações Locais Pré-Conexão (Concluídas)

| Artefato | SHA-256 Verificado | Validação |
|---|---|---|
| `audit-r14.15/release-r14.15/territorios-r14-15-install-pkg.tar.gz` | `c557e6d783e60106ee64317184a6c7fbdee2ffd7c2c0e80533e73bdb9528686b` | Confere integralmente com `COMPONENT_HASHES.sha256` |
| `audit-r14.15/release-r14.15/COMPONENT_HASHES.sha256` | `1ce34d2ee5f7dacd22a74c8fab366daf38d7424b7f8e5d3be34e548fe3cd6d57` | Presente e legível |
| `audit-r14.15/VPS_READONLY_PREFLIGHT.sh` | `b5a7750422864b848fd8fb19a95ddd6b851f792b4be787573cef3347550565df` | `bash -n` OK (`BASH_N_OK`); inspeção integral das 185 linhas confirmou script estritamente somente leitura (sem `chown`, `chmod`, `setfacl`, `apt`, `rm`, `mv`, `cp`, mutações Docker/Nginx ou impressão de valores secretos do `.env`) |

### Configuração SSH Local (`C:\Users\gustavo.silva\.ssh\`)
- `known_hosts` existente e preservado sem alterações, com 3 entradas para `72.61.132.112`:
  - `ED25519`: `SHA256:TQ0KkxrYTRmom3hBV+vhBqaJ2g9IYrxaAngUfFHBsuU`
  - `RSA`: `SHA256:nJbITJUIfhuB9YSM38GNsnpPJpPwN/tZgAAfyGjsWIc`
  - `ECDSA`: `SHA256:Cs735XPDMKD0DH13isX+NEuJQSIvta2kFGGkJOyc0lo`
- Arquivo `config`: ausente.
- Chave pública local encontrada: `id_ed25519.pub`.

---

## 2. Resultado da Conexão SSH Não Interativa

As sondas somente leitura foram executadas com as flags estritas:
`-o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15 -i "$env:USERPROFILE\.ssh\id_ed25519"`

1. **Sonda 1 (`secti-gustavo@72.61.132.112`):**
   - Comando: `'id; hostname -f; sudo -n true 2>&1; echo "SUDO_N_RC=$?"'`
   - Saída: `secti-gustavo@72.61.132.112: Permission denied (publickey,password).`
   - Código de retorno: `255`
2. **Sonda 2 (`root@72.61.132.112`):**
   - Comando: `'id; hostname -f'`
   - Saída: `root@72.61.132.112: Permission denied (publickey,password).`
   - Código de retorno: `255`

- Não houve divergência de host key (`known_hosts` permaneceu íntegro e compatível com `StrictHostKeyChecking=yes`).
- Como a autenticação SSH não interativa foi recusada (`Permission denied (publickey,password).`) para ambos os usuários com `BatchMode=yes` e `id_ed25519` — possivelmente por exigência de passphrase na chave privada (sem `ssh-agent` carregado) ou ausência de chave autorizada nesse modo —, as tentativas SSH foram interrompidas imediatamente conforme o protocolo do plano.

---

## 3. Matriz das Verificações Previstas na VPS (Seção 3)

Nenhuma das 12 verificações ao vivo na VPS pôde ser executada nesta sessão porque o acesso SSH não interativo falhou na etapa de autenticação:

| # | Verificação Prevista | Estado nesta Execução |
|---|---|---|
| 1 | Sistema operacional e versões | **Não verificado (`INCOMPLETE`)** — falha de autenticação SSH |
| 2 | Disponibilidade de `tar`, `python3`, `sha256sum`, `stat`, `find`, `visudo`, `getfacl`, `setfacl`, `flock` | **Não verificado (`INCOMPLETE`)** |
| 3 | Existência de `/etc/territorios/lab.conf` | **Não verificado (`INCOMPLETE`)** |
| 4 | Symlinks suspeitos nos caminhos do plano | **Não verificado (`INCOMPLETE`)** |
| 5 | Estado de `/opt/territorios/docker-compose.yml` e `.env` | **Não verificado (`INCOMPLETE`)** |
| 6 | Tags atuais `WEB_TAG` e `EXPORT_TAG` | **Não verificado (`INCOMPLETE`)** |
| 7 | Permissões, proprietários e ACLs | **Não verificado (`INCOMPLETE`)** |
| 8 | Diretórios/symlinks em `/usr/local/libexec/territorios`, `/etc/territorios`, `/usr/local/bin`, `/usr/local/sbin` | **Não verificado (`INCOMPLETE`)** |
| 9 | Espaço livre em `/root` e `/opt` | **Não verificado (`INCOMPLETE`)** |
| 10 | Estado dos containers (`territorios-web`, `territorios-export`, `territorios-postgres`) | **Não verificado (`INCOMPLETE`)** |
| 11 | Identidade, Image ID e `StartedAt` de `territorios-export` | **Não verificado (`INCOMPLETE`)** |
| 12 | Integridade dos serviços, PostgreSQL e rotas Nginx | **Não verificado (`INCOMPLETE`)** |

---

## 4. Divergências em Relação às Premissas, Ressalvas e Bloqueios

- **Impedimento operacional atual:** impossibilidade de autenticação SSH não interativa (`BatchMode=yes`) com `$env:USERPROFILE\.ssh\id_ed25519` em `72.61.132.112` (nem como `secti-gustavo`, nem como `root`).
- **Ressalvas herdadas da R14.15 que continuam pendentes de confirmação ao vivo:**
  - Confirmação independente (out-of-band) dos fingerprints SSH do servidor `srv1070397` via console do provedor;
  - Confirmação da presença de `acl` (`getfacl` e `setfacl`), `visudo` e `flock` na VPS;
  - Confirmação ao vivo do estado de `/opt/territorios`, ausência de `/etc/territorios/lab.conf`, integridade dos containers e preservação de `territorios-export`.
- **Diferenças em relação às premissas do plano:** o plano previa acesso SSH não interativo caso a chave estivesse liberada em `BatchMode=yes`; na prática, o ambiente requer sessão interativa com passphrase/agente (`ssh-agent`) ou execução manual direta em sessão administrativa root na VPS (como já ocorreu na inspeção R14.8).

---

## 5. Confirmação de Nenhuma Alteração na VPS

Confirma-se expressamente que **nenhuma alteração foi realizada na VPS** nem localmente em `known_hosts`, `audit-r14.13/`, `audit-r14.14/` ou `audit-r14.15/release-r14.15/`. Nenhum arquivo foi transferido e nenhum executor, pacote, regra sudoers ou comando Docker foi instalado ou executado na VPS.

**Classificação final:** **`INCOMPLETE`** — aguardando execução manual de `audit-r14.15/VPS_READONLY_PREFLIGHT.sh` em sessão administrativa `root` autenticada (ou disponibilização da chave via `ssh-agent`) para concluir a Etapa D1.
