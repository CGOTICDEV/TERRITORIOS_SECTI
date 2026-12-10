# Deploy e Rollback Frontend via GitHub Actions (R14.15)

Este guia descreve a configuração e operação dos workflows:
- `.github/workflows/deploy-frontend.yml`
- `.github/workflows/rollback-frontend.yml`

O pipeline foi projetado para manter integralmente a fronteira de privilégios do executor **R14.15** (`/usr/local/libexec/territorios/remote-deploy.sh`):
- Executa **exclusivamente** deploy e rollback do frontend (`--target web`).
- Não concede acesso root via SSH, não usa SCP/SFTP e não inclui `secti-gustavo` no grupo `docker`.
- Não altera `docker-compose.yml`, `.env` (`EXPORT_TAG` permanece intocada), `territorios-export`, `territorios-postgres`, Nginx ou Supabase.
- Separa `build-and-package` (sem acesso a secrets da VPS) do job `deploy-production` (protegido pelo Environment `production`).
- Compartilha o mesmo grupo de concorrência (`production-frontend-deploy` com `cancel-in-progress: false`) entre deploy e rollback para impedir execuções concorrentes ou cancelamento no meio de uma transição.

---

## 1. Secrets e Variáveis SSH (Environment `production`)

Configure os itens abaixo exclusivamente no **Environment `production`** em **Settings → Environments → production → Environment secrets**:

| Nome | Tipo recomendado | Obrigatório | Finalidade |
|---|---|---|---|
| `VPS_SSH_HOST` | Secret | Sim | IP ou hostname oficial da VPS (`72.61.132.112`). |
| `VPS_SSH_USER` | Secret | Sim | Usuário SSH não-root autorizado no sudoers (`secti-gustavo`). O workflow bloqueia explicitamente `root`. |
| `VPS_SSH_PRIVATE_KEY` | Secret | Sim | Chave privada SSH Ed25519 dedicada exclusivamente ao GitHub Actions (sem passphrase), gravada temporariamente com modo `0600` e destruída ao fim do job (`if: always()`). |
| `VPS_SSH_KNOWN_HOSTS` | Secret | Sim | Conteúdo de `known_hosts` com a(s) host key(s) pública(s) verificada(s) do servidor `srv1070397`, usado com `StrictHostKeyChecking=yes`. |
| `VPS_SSH_PORT` | Secret | Opcional | Porta SSH da VPS (assume `22` quando vazia ou não definida). |

### Formato esperado para `VPS_SSH_KNOWN_HOSTS`

Os fingerprints verificados para `72.61.132.112` são:
- `ED25519`: `SHA256:TQ0KkxrYTRmom3hBV+vhBqaJ2g9IYrxaAngUfFHBsuU`
- `RSA`: `SHA256:nJbITJUIfhuB9YSM38GNsnpPJpPwN/tZgAAfyGjsWIc`
- `ECDSA`: `SHA256:Cs735XPDMKD0DH13isX+NEuJQSIvta2kFGGkJOyc0lo`

Extraia a entrada correspondente (confirmada via console do provedor / `known_hosts` já validado) sem alterar ou aceitar chaves desconhecidas:
```bash
ssh-keygen -F 72.61.132.112
```

---

## 2. Variáveis Opcionais do Pipeline e Vite

Configure conforme necessidade em **Environment variables** (`production`) ou **Repository variables**:

| Nome | Escopo | Obrigatório | Finalidade |
|---|---|---|---|
| `PUBLIC_HEALTH_URL` | Environment `production` (Variable) | Opcional | URL pública verificada após deploy e rollback (padrão: `https://observatoriocti.secti.ba.gov.br/territorios/`). |
| `VITE_SUPABASE_URL` | Repository Variable | Opcional | Sobrescreve a URL pública do projeto Supabase no `npm run build` (padrão já definido em `src/services/supabase.js`). |
| `VITE_SUPABASE_ANON_KEY` | Repository Variable | Opcional | Sobrescreve a chave pública `anon/publishable` do cliente Vite (padrão já definido em `src/services/supabase.js`). **Nunca configurar `SUPABASE_SERVICE_ROLE_KEY` neste fluxo.** |
| `VITE_ENABLE_REMOTE_TELEMETRY_TABLE` | Repository Variable | Opcional | Define `'true'` para habilitar sincronização com tabela remota de telemetria em `src/context/TelemetryContext.jsx`. |

---

## 3. Configuração do Environment `production` e Aprovação Manual

No repositório `CGOTICDEV/TERRITORIOS_SECTI` no GitHub:
1. Acesse **Settings → Environments → New environment** e crie o environment **`production`**.
2. Em **Deployment protection rules**:
   - Marque **Required reviewers** e adicione os aprovadores autorizados (para exigir aprovação humana antes que `deploy-production` ou `rollback-production` recebam os secrets SSH).
   - Opcionalmente configure **Wait timer** se desejar janela de espera.
3. Em **Deployment branches and tags**:
   - Selecione **Selected branches and tags** e adicione a regra de branch exata **`main`**.
   - Ambos os workflows também validam `github.ref == "refs/heads/main"` antes da execução.
4. Cadastre os 4 secrets SSH obrigatórios (`VPS_SSH_HOST`, `VPS_SSH_USER`, `VPS_SSH_PRIVATE_KEY`, `VPS_SSH_KNOWN_HOSTS`) e, se necessário, `VPS_SSH_PORT` e `PUBLIC_HEALTH_URL` dentro do environment `production`.

---

## 4. Provisionamento da Chave SSH Dedicada na VPS

1. Em ambiente seguro local (sem passar por commits), gere um par de chaves Ed25519 dedicado ao GitHub Actions:
   ```bash
   ssh-keygen -t ed25519 -N "" -C "github-actions-territorios-deploy" -f gha_territorios_ed25519
   ```
2. Na VPS, em sessão administrativa `root`, adicione o conteúdo de `gha_territorios_ed25519.pub` a `/home/secti-gustavo/.ssh/authorized_keys` (proprietário `secti-gustavo:secti-gustavo`, diretório `.ssh` com modo `0700`, arquivo `authorized_keys` com modo `0600`) utilizando a diretiva `restrict` do OpenSSH:
   ```text
   restrict ssh-ed25519 AAAA... github-actions-territorios-deploy
   ```
   > **Escopo de privilégio desta chave:** `restrict` desabilita port forwarding, X11 forwarding, agent forwarding, PTY e `~/.ssh/rc`. Entretanto, sem um forced-command (`command=`), essa chave ainda permite executar comandos não privilegiados como o usuário `secti-gustavo`. A fronteira administrativa de elevação para `root` é garantida estritamente pelo `/etc/sudoers.d/territorios-deploy` R14.15, que autoriza apenas os dois comandos do `remote-deploy.sh` (`rollback` e `deploy --target web --stream-tar ...`). Nenhum wrapper `command=` adicional está implementado nesta arquitetura.
3. Cadastre o conteúdo privado de `gha_territorios_ed25519` no secret `VPS_SSH_PRIVATE_KEY` do Environment `production` e remova a cópia local da chave privada após o cadastro.
4. **Firewall / Rede:** caso a VPS restrinja a porta SSH por IP de origem, será necessário permitir a conectividade dos runners `ubuntu-latest` do GitHub (ou utilizar runner self-hosted em rede autorizada).

---

## 5. Como Executar o Deploy Frontend (`deploy-frontend.yml`)

1. No GitHub, abra **Actions → Deploy Frontend (Production)**.
2. Clique em **Run workflow**, mantendo **Use workflow from** em **`main`**, e preencha opcionalmente `reason`.
3. O job `build-and-package` executa `npm ci`, `npm test -- --run`, `npm run build`, empacota `web/Dockerfile`, `web/nginx.conf` e `web/dist/` no formato compatível com o parser estrito do R14.15 (GNU tar, sem arquivos ocultos, sem links simbólicos, sem headers PAX não permitidos), calcula `sha256` e `size` e publica o artefato `web-bundle`.
4. Aprove a execução pendente no Environment **`production`**.
5. O job `deploy-production` confere novamente `SHA-256` e `SIZE`, envia o TAR diretamente via `ssh -T ...` para `stdin` com:
   ```text
   sudo -n /usr/local/libexec/territorios/remote-deploy.sh deploy --target web --stream-tar --sha256 <64 hex> --size <bytes>
   ```
6. O executor R14.15 na VPS valida o stream, constrói e atualiza somente `territorios-web`, executa `validate_stack "web"` (incluindo `/api/export-png`) e aciona rollback automático transacional em caso de falha.
7. Ao final, o workflow valida HTTP `200` na URL pública e registra o resumo em **Summary**.

---

## 6. Como Executar o Rollback Frontend (`rollback-frontend.yml`)

1. No GitHub, abra **Actions → Rollback Frontend (Production)**.
2. Clique em **Run workflow** na branch **`main`**.
3. Preencha:
   - `confirm`: digite exatamente **`ROLLBACK`**;
   - `reason`: informe obrigatoriamente o motivo para auditoria.
4. Aprove a execução pendente no Environment **`production`**.
5. O job `rollback-production` executa exclusivamente o comando autorizado no sudoers, sem argumentos extras:
   ```text
   sudo -n /usr/local/libexec/territorios/remote-deploy.sh rollback
   ```
6. O workflow verifica HTTP `200` na URL pública e grava o resumo de auditoria.

### Limitação Importante Antes do Primeiro Deploy R14.15

O comando `remote-deploy.sh rollback` depende do topo da pilha `/opt/territorios/.deploy-history/deploy_stack.log` e dos snapshots salvos em `/opt/territorios/.deploy-history/contexts/` pelo próprio executor **R14.15**.
- **Antes do primeiro deploy realizado via R14.15** (estado inicial apenas com `WEB_TAG=t3` criada manualmente antes da instalação do executor), `/opt/territorios/.deploy-history/deploy_stack.log` estará ausente ou vazio.
- Portanto, acionar `rollback-frontend.yml` antes de existir pelo menos um deploy concluído pelo executor R14.15 encerrará com erro seguro informando ausência de deploy anterior na pilha (sem alterar produção).

---

## 7. Pendências de Infraestrutura Pré-Primeiro Uso

Antes de executar o primeiro deploy real pelo GitHub Actions, permanecem como ações administrativas externas ao código:
1. Criar e proteger o Environment **`production`** no GitHub com **Required Reviewers** e restrição de branch **`main`**.
2. Gerar e autorizar a chave pública Ed25519 dedicada em `~secti-gustavo/.ssh/authorized_keys` na VPS (com prefixo `restrict`).
3. Cadastrar `VPS_SSH_HOST`, `VPS_SSH_USER`, `VPS_SSH_PRIVATE_KEY`, `VPS_SSH_KNOWN_HOSTS` (e opcionalmente `VPS_SSH_PORT` / `PUBLIC_HEALTH_URL`) no Environment `production`.
4. Garantir acessibilidade SSH dos runners do GitHub Actions até a porta SSH da VPS (considerando eventuais regras de firewall existentes).
