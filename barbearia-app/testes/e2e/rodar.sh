#!/bin/bash
# Testes das telas no navegador (cliente e barbeiro) sobre o banco real.
# Uso: testes/banco.sh && testes/e2e/rodar.sh              → telas completas (anti-robô desligado)
#      testes/banco.sh && testes/e2e/rodar.sh --turnstile  → anti-robô ligado, com o Turnstile real
#                                                            (chaves de teste da Cloudflare; precisa de internet)
#      testes/banco.sh && testes/e2e/rodar.sh --reconhecer → anti-robô ligado com um Turnstile simulado (sem internet):
#                                                            reconhecer o cliente pelo celular
# Precisa de Node com Playwright e do Chromium instalados.
set -e
cd "$(dirname "$0")"
P="psql -h /var/tmp/pgtest -p 5499 -U postgres -X -q -At"
$P -c "insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111'),('22222222-2222-2222-2222-222222222222') on conflict do nothing;
       insert into admins values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;"
TERCA=$($P -c "select (now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7)")
if [ "$1" = "--turnstile" ]; then
  # Chaves públicas de teste da Cloudflare: o widget sempre aprova
  export SHIM_TURNSTILE_SITE=1x00000000000000000000AA SHIM_TURNSTILE_SECRET=1x0000000000000000000000000000000AA
  export NODE_USE_ENV_PROXY=1
  shift
elif [ "$1" = "--reconhecer" ]; then
  export SHIM_TURNSTILE_SITE=1x00000000000000000000AA SHIM_TURNSTILE_SECRET=1x0000000000000000000000000000000AA SHIM_TURNSTILE_FALSO=1
  shift
fi
node shim.js "$(cd ../../site && pwd)" 8790 > /tmp/shim-e2e.log 2>&1 & SHIM=$!
trap 'kill $SHIM' EXIT
sleep 1
node telas.test.js "$TERCA" "${1:-}"
