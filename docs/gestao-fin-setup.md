# Gestao-Fin: subir a instalação local com túnel ngrok

Este repositório é um fork do [Sure](https://github.com/we-promise/sure) com
endpoints extras de contas na API (`POST`, `PATCH` e `DELETE /api/v1/accounts`)
usados pelo Muse (assistente no WhatsApp). Veja
[muse-whatsapp-api.md](muse-whatsapp-api.md) para o contrato da API.

## Pré-requisitos

- Docker Desktop (com Docker Compose).
- Conta no [ngrok](https://ngrok.com) com um authtoken e um domínio estático
  gratuito (Dashboard → Domains).

## 1. Arquivos locais (não versionados)

`compose.yml` e `.env` estão no `.gitignore`. Crie os dois na raiz:

```bash
cp compose.tunnel.example.yml compose.yml
```

`.env`:

```dotenv
SECRET_KEY_BASE=   # gere com: openssl rand -hex 64
POSTGRES_PASSWORD= # qualquer senha forte
NGROK_AUTHTOKEN=   # do painel do ngrok
NGROK_DOMAIN=      # ex.: seu-dominio.ngrok-free.dev
```

Cada pessoa usa os próprios valores. Nunca commite esse arquivo.

## 2. Subir

```bash
docker compose build web
docker compose up -d
```

O container `web` roda `db:prepare` sozinho na primeira subida. O app fica em
`http://127.0.0.1:3000`. Crie o usuário na tela inicial.

Para expor pelo ngrok:

```bash
docker compose --profile tunnel up -d
```

O app passa a responder em `https://NGROK_DOMAIN`. Chamadas de API pelo túnel
precisam do header `ngrok-skip-browser-warning: 1`.

## 3. Ligar o Muse

1. No app: **Configurações → API Key → criar**, permissão `read_write`.
2. Crie as contas e pegue os IDs com `GET /api/v1/accounts`.
3. Configure o Muse com a URL do túnel, a chave e os IDs, seguindo
   [muse-whatsapp-api.md](muse-whatsapp-api.md).

## Dados existentes

O banco fica no volume Docker `postgres-data` e não vem junto com o código.
Para levar os dados de outra instalação, gere um dump na origem e restaure no
destino, sempre por canal privado:

```bash
docker compose exec db pg_dump -U sure_user -Fc sure_production > sure.dump
docker compose exec -T db pg_restore -U sure_user -d sure_production --clean --if-exists < sure.dump
```

Restaurar o dump exige o mesmo `SECRET_KEY_BASE` da origem para ler campos
criptografados.

## Atualizar a partir do Sure original

```bash
git remote add upstream https://github.com/we-promise/sure.git
git fetch upstream
git merge upstream/main
```
