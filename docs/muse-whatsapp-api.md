# API do Sure para o Muse (WhatsApp)

O Sure já expõe tudo que o Muse precisa. Nenhuma rota nova foi criada.

- Base local: `http://127.0.0.1:3000`
- Base pública (ngrok): `https://SEU-DOMINIO.ngrok-free.dev`
- Autenticação: header `X-Api-Key: SUA_CHAVE`
- Header extra em toda chamada: `ngrok-skip-browser-warning: 1`
- Formato: JSON

## 1. Gerar a chave

No app: **Configurações → API Key → criar**, com permissão `read_write`.
Guarde a chave só no cofre de segredos do Muse.

## 2. Contas (exemplo; IDs mudam a cada instalação)

| Conta | `account_id` |
| --- | --- |
| C6 Bank - Conta Corrente | `08c3f005-926a-4dd8-9707-68d7cfcd3fdd` |
| Financiamento X1 | `4b249007-0618-44f2-b74b-8ec633191fb6` |
| Dívida - Familiar 1 | `eae7bb4b-8925-4780-9183-75785ae23e9f` |
| Dívida - Familiar 2 | `908ed3f6-00c3-4dd8-964e-439c7821ce3a` |
| Dívida - Familiar 3 | `6f28aa09-cea7-4b92-8a09-a7c4ea5c2513` |

Esses IDs mudam se o banco for recriado na hospedagem. Confirme com `GET /api/v1/accounts`.

## 3. Lançar saída ou entrada

`POST /api/v1/transactions`

```json
{
  "transaction": {
    "account_id": "08c3f005-926a-4dd8-9707-68d7cfcd3fdd",
    "name": "Almoço",
    "amount": 32.50,
    "nature": "expense",
    "date": "2026-12-09",
    "category_id": "opcional",
    "notes": "opcional",
    "external_id": "id-da-mensagem-do-whatsapp",
    "source": "muse"
  }
}
```

- `nature`: `expense` para gasto, `income` para recebimento. O valor vai sempre positivo.
- `external_id` + `source`: evita lançamento duplicado se o Muse reenviar a mesma mensagem.
- Resposta `201` traz o lançamento criado. `422` traz a lista de erros.

Exemplo:

```bash
curl -X POST http://127.0.0.1:3000/api/v1/transactions \
  -H "X-Api-Key: SUA_CHAVE" -H "Content-Type: application/json" \
  -d '{"transaction":{"account_id":"08c3f005-926a-4dd8-9707-68d7cfcd3fdd","name":"Almoço","amount":32.5,"nature":"expense","date":"2026-12-09","external_id":"wa-123","source":"muse"}}'
```

## 4. Consultas

| Pergunta no WhatsApp | Rota |
| --- | --- |
| "Quanto tenho / quanto devo?" | `GET /api/v1/accounts` |
| "Quanto gastei esse mês?" | `GET /api/v1/transactions?start_date=2026-12-01&end_date=2026-12-31` |
| Filtrar por conta ou categoria | `...&account_id=ID&category_id=ID` |
| Buscar por texto | `GET /api/v1/transactions?search=mercado` |
| Categorias disponíveis | `GET /api/v1/categories` |
| Patrimônio líquido | `GET /api/v1/balance_sheet` |
| Fluxo de caixa | `GET /api/v1/cash_flow?month=2026-12-01` |
| Orçamento | `GET /api/v1/budgets` |
| Corrigir / apagar lançamento | `PATCH` / `DELETE /api/v1/transactions/:id` |

Paginação: `page` e `per_page` (máximo 100).

## 5. Alternativa: MCP

Se o Muse falar MCP, aponte para `POST /mcp` (JSON-RPC 2.0, token gerado em
Configurações → MCP). Ele expõe `create_transaction`, `get_accounts`,
`get_transactions`, `get_budget` e outras ferramentas prontas.

## 6. Regras para o prompt do Muse

- Sem conta citada, usar a C6 Conta Corrente.
- Sem data citada, usar a data de hoje (fuso de São Paulo).
- "gastei", "paguei", "comprei" → `expense`. "recebi", "caiu", "entrou" → `income`.
- Sempre mandar `external_id` com o ID da mensagem.
- Responder ao usuário com nome, valor e data confirmados pela API.

## Contas: criar, alterar, excluir

- `POST /api/v1/accounts` — corpo `{"account":{"name","balance_cents" ou "balance","currency","account_type","subtype"}}`. Retorna 201 com a conta (use o `id`).
- `PATCH /api/v1/accounts/:id` — campos: `name`, `balance_cents`/`balance`, `subtype`, `institution_name`, `institution_domain`, `notes`, `exclude_from_reports`. Tipo e moeda não mudam.
- `DELETE /api/v1/accounts/:id` — agenda exclusão da conta e de todos os lançamentos dela. Só o dono; contas ligadas a provedor são recusadas (422).

`account_type`: `depository`, `investment`, `crypto`, `property`, `vehicle`, `other_asset`, `credit_card`, `loan`, `other_liability`. Subtipos de `depository`: `checking`, `savings`, `cash`, `hsa`, `cd`, `money_market`. `classification` não é enviada: deriva do tipo. Dívida usa saldo positivo.

Regra para o Muse: confirmar com o usuário antes de `DELETE`.
