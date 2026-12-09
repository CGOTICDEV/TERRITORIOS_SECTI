# Painel Territorial CT&I — SECTI Bahia

Painel web com ativos de CT&I, cadeias produtivas, cursos de ensino superior e indicadores (IFDM/FIRJAN) dos 27 Territórios de Identidade e 417 municípios da Bahia.

Produção: https://observatoriocti.secti.ba.gov.br/territorios/

## Documentação

- [.github/workflows/ci.yml](.github/workflows/ci.yml): workflow de CI frontend (testes unitários e build Vite).
- [audit-r14.13/REVERSION_PLAN.md](audit-r14.13/REVERSION_PLAN.md): procedimento administrativo de reversão na VPS via `restore.sh`.
- [audit-r14.15/PLANO_INSTALACAO_CONTROLADA.md](audit-r14.15/PLANO_INSTALACAO_CONTROLADA.md): plano operacional de instalação controlada do executor R14.13 na VPS.

## Começando

```bash
npm ci
npm run dev        # http://localhost:5173
npm run build
npm test
```

As variáveis `VITE_SUPABASE_URL` e `VITE_SUPABASE_ANON_KEY` são opcionais (há valores padrão em `src/services/supabase.js`). Para usar outro projeto Supabase, copie `.env.example` para `.env` e ajuste os valores.

## Grafo de conhecimento (graphify)

O repo traz um grafo do código em `graphify-out/` e a regra `.agents/rules/graphify.md` (`always_on`), que faz o Antigravity/Gemini consultar o grafo antes de responder sobre o código. Cada pessoa precisa fazer **uma vez**:

```bash
pip install graphifyy          # CLI usado pela regra (graphify query/path/explain/update)
graphify hook install          # atualiza o grafo a cada commit/checkout (hook local, não é versionado)
```

Opcional (MCP no Antigravity): adicione em `~/.gemini/antigravity/mcp_config.json`:

```json
"graphify": {
  "command": "uv",
  "args": ["run", "--with", "graphifyy", "--with", "mcp", "-m", "graphify.serve", "${workspace.path}/graphify-out/graph.json"]
}
```

Atualização manual: `graphify update .` (só AST, sem custo de API). Para recriar do zero, rode `/graphify .` no assistente.

## Scripts

| Comando | Função |
|---|---|
| `npm run dev` / `build` / `preview` | Desenvolvimento, build e pré-visualização |
| `npm test` / `test:watch` | Testes unitários (Vitest) |
