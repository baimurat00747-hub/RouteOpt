#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if [ ! -f .env.local ]; then
  install -m 600 .env.example .env.local
  echo "Created .env.local with local development settings."
fi

if ! grep -Eq '^JWT_SECRET_KEY=.+' .env.local; then
  umask 077
  printf '\nJWT_SECRET_KEY=%s\n' "$(openssl rand -hex 32)" >> .env.local
fi

compose=(docker compose --env-file .env.local -f docker-compose.yml -f compose.local.yml "$@")
"${compose[@]}" up -d --build --wait
"${compose[@]}" exec -T backend alembic upgrade head

ollama_url=$("${compose[@]}" exec -T backend printenv OLLAMA_BASE_URL || true)
if [ "${ollama_url%/}" = "http://ollama:11434" ]; then
  "${compose[@]}" exec -T ollama sh -c 'ollama show "$OLLAMA_MODEL" >/dev/null 2>&1 || ollama pull "$OLLAMA_MODEL"'
fi
