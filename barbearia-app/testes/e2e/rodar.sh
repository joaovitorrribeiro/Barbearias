#!/bin/bash
# Testes das telas no navegador (cliente e barbeiro) sobre o banco real.
# Uso: testes/banco.sh && testes/e2e/rodar.sh [pasta-para-prints]
# Precisa de Node com Playwright e do Chromium instalados.
set -e
cd "$(dirname "$0")"
P="psql -h /var/tmp/pgtest -p 5499 -U postgres -X -q -At"
$P -c "insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111'),('22222222-2222-2222-2222-222222222222') on conflict do nothing;
       insert into admins values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;"
TERCA=$($P -c "select (now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7)")
node shim.js "$(cd ../../site && pwd)" 8790 > /dev/null 2>&1 & SHIM=$!
trap 'kill $SHIM' EXIT
sleep 1
node telas.test.js "$TERCA" "${1:-}"
