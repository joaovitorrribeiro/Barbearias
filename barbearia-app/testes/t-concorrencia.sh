#!/bin/bash
# =====================================================================
# TESTES DE OPERAÇÕES SIMULTÂNEAS (vários celulares ao mesmo tempo)
# Uso: testes/banco.sh && testes/t-concorrencia.sh
# Cada pedido roda numa conexão própria, como visitante (anon), com um
# endereço de internet próprio, igual ao que o Supabase faz no ar.
# =====================================================================
set +m
P="psql -h /var/tmp/pgtest -p 5499 -U postgres -X -q -At"
D=$(mktemp -d); trap 'rm -rf $D' EXIT
FALHAS=0; TOTAL=0
sqlpg() { $P -c "$1" 2>&1 | sed 's/^ERROR: */ERRO /'; }
anon() { printf "begin;\nselect set_config('request.headers', '{\"x-forwarded-for\":\"%s\"}', true) \\\\g /dev/null\nset local role anon;\n%s;\ncommit;\n" "$1" "$2" \
  | $P 2>&1 | grep -v '^$' | sed 's/^psql:[^:]*:[0-9]*: //; s/^ERROR: */ERRO /' | grep -v '^CONTEXT\|^LINE\|^ *\^\|^STATEMENT\|^PL/pgSQL\|^SQL '; }
confere() { TOTAL=$((TOTAL+1)); if [ "$2" = "$3" ]; then echo "PASSOU $1"; else echo "FALHOU $1 → obtido: $2 | esperado: $3"; FALHAS=$((FALHAS+1)); fi; }
hora_sp() { echo "('$1'::date + time '$2') at time zone 'America/Sao_Paulo'"; }

sqlpg "insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
       insert into admins values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
       update config set passo_min = 30, max_agendamentos_por_tel = 2" >/dev/null
TERCA=$($P -c "select (now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7)")

echo "===== MESMO HORÁRIO ====="
for i in $(seq 10 39); do anon 10.0.0.$i "select criar_agendamento(1,'$TERCA','10:00','Cliente $i','379888800$i')->>'servico'" > $D/a.$i & done; wait
confere "30 celulares no mesmo horário: só 1 consegue" "$(cat $D/a.* | grep -c '^Corte$')" "1"
confere "os outros 29 recebem HORARIO_INDISPONIVEL" "$(cat $D/a.* | grep -c 'HORARIO_INDISPONIVEL')" "29"

for i in $(seq 10 39); do case $((i%3)) in 0) s=4; h=13:00;; 1) s=1; h=13:30;; 2) s=1; h=14:00;; esac
  anon 10.1.0.$i "select criar_agendamento($s,'$TERCA','$h','Cli $i','379777700$i')->>'servico'" > $D/b.$i & done; wait
confere "serviços de durações diferentes se cruzando: nenhuma sobreposição no banco" \
  "$(sqlpg "select count(*) from agendamentos a join agendamentos b on a.id<b.id and a.profissional_id=b.profissional_id and a.status<>'cancelado' and b.status<>'cancelado' and tstzrange(a.inicio,a.fim) && tstzrange(b.inicio,b.fim)")" "0"

echo "===== LIMITE POR TELEFONE ====="
i=0; for h in 15:00 15:30 16:00 16:30 17:00; do i=$((i+1))
  anon 10.2.0.$i "select criar_agendamento(1,'$TERCA','$h','Mesmo Tel','37966660001')->>'servico'; select pg_sleep(0.8)" > $D/c.$i & done; wait
confere "5 pedidos simultâneos do mesmo telefone respeitam o limite de 2" \
  "$(sqlpg "select count(*) from agendamentos where cliente_tel='5537966660001' and status<>'cancelado'")" "2"

echo "===== BLOQUEIO x AGENDAMENTO ====="
( printf "begin;\ninsert into bloqueios(inicio,fim,motivo) values (%s, %s, 'medico');\nselect pg_sleep(1.2);\ncommit;\n" "$(hora_sp $TERCA 11:00)" "$(hora_sp $TERCA 12:00)" | $P >/dev/null 2>&1 ) &
sleep 0.3
anon 10.3.0.1 "select criar_agendamento(1,'$TERCA','11:00','Cliente Bloq','37955550001')->>'servico'" > $D/d.1; wait
confere "barbeiro bloqueia enquanto cliente agenda: o cliente é recusado" "$(grep -c 'HORARIO_INDISPONIVEL' $D/d.1)" "1"
confere "nenhum agendamento dentro do bloqueio" "$(sqlpg "select count(*) from agendamentos a join bloqueios b on tstzrange(a.inicio,a.fim) && tstzrange(b.inicio,b.fim) where a.status<>'cancelado'")" "0"

( anon 10.3.1.1 "select criar_agendamento(1,'$TERCA','18:30','Cliente Antes','37955550002')->>'servico'; select pg_sleep(1.2)" > $D/d.2 ) &
sleep 0.3
sqlpg "insert into bloqueios(inicio,fim,motivo) values ($(hora_sp $TERCA 18:00), $(hora_sp $TERCA 19:00), 'saida')" > $D/d.3; wait
confere "cliente agenda enquanto barbeiro bloqueia: o bloqueio avisa do conflito" "$(grep -c 'CONFLITO_COM_AGENDAMENTO' $D/d.3)" "1"

echo "===== EQUIPE: 'QUALQUER PROFISSIONAL' ====="
sqlpg "insert into profissionais(nome,ordem) values ('Lucas',2)" >/dev/null
for i in 1 2; do anon 10.4.0.$i "select criar_agendamento(1,'$TERCA','16:30','Qualquer $i','3794444000$i')->>'profissional'" > $D/e.$i & done; wait
confere "2 clientes 'qualquer um' no mesmo horário: cada um com um profissional" "$(cat $D/e.* | sort | tr '\n' ' ')" "Barbeiro Lucas "

echo "===== REMARCAR E CANCELAR ====="
TK=$(anon 10.5.0.1 "select criar_agendamento(1,'$TERCA','09:30','Remarca','37933330001',1)->>'token'")
for i in 1 2 3 4 5; do anon 10.5.1.$i "select criar_agendamento(1,'$TERCA','17:30','Concorrente $i','3793333100$i',1)->>'servico'" > $D/f.$i & done
anon 10.5.0.9 "select remarcar_agendamento('$TK','$TERCA','17:30')->>'ok'" > $D/f.r & wait
confere "remarcar e agendar o mesmo horário ao mesmo tempo: 1 só fica com ele" \
  "$(sqlpg "select count(*) from agendamentos where profissional_id=1 and status<>'cancelado' and inicio=$(hora_sp $TERCA 17:30)")" "1"

TK=$(anon 10.6.0.1 "select criar_agendamento(1,'$TERCA','18:00','CancRem','37922220001',1)->>'token'")
anon 10.6.0.2 "select cancelar_agendamento('$TK')->>'ok'" > $D/g.a & anon 10.6.0.3 "select remarcar_agendamento('$TK','$TERCA','14:30')->>'ok'" > $D/g.b & wait
confere "cancelar e remarcar ao mesmo tempo terminam num estado coerente" \
  "$(sqlpg "select count(*) from agendamentos where token='$TK' and (status='cancelado' or inicio=$(hora_sp $TERCA 14:30))")" "1"

echo "===== FILA DE ENVIO DO WHATSAPP ====="
sqlpg "update mensagens set enviar_em = now() - interval '1 minute' where status='pendente'" >/dev/null
for i in 1 2 3 4 5 6; do printf "begin;\nset local role service_role;\nselect id from pegar_mensagens(100);\nselect 'x' from pg_sleep(0.4);\ncommit;\n" | $P > $D/h.$i 2>&1 & done; wait
confere "6 robôs de envio ao mesmo tempo: nenhuma mensagem duplicada" "$(cat $D/h.* | grep '^[0-9]' | sort | uniq -d | wc -l)" "0"

echo "===== CÓDIGO DE CONFIRMAÇÃO ====="
sqlpg "update config set confirmar_por_codigo=true" >/dev/null
COD=$(printf "set role service_role;\nselect gerar_codigo('37911110001','9.9.9.9')->>'codigo';\n" | $P)
for i in $(seq 1 60); do g=$(printf "%06d" $(( (10#$COD + i) % 1000000 ))); anon 10.7.0.$i "select confirmar_codigo('37911110001','$g')->>'erro'" > $D/k.$i & done; wait
confere "60 chutes simultâneos no código: só 5 são avaliados" "$(sqlpg "select tentativas from codigos_verificacao where tel='5537911110001'")" "5"
confere "depois do bloqueio, nem o código certo entra" "$(anon 10.7.1.1 "select confirmar_codigo('37911110001','$COD')::text" | grep -c CODIGO_BLOQUEADO)" "1"
sqlpg "update config set confirmar_por_codigo=false" >/dev/null

echo
echo "TOTAL: $((TOTAL-FALHAS)) passaram, $FALHAS falharam"
[ $FALHAS -eq 0 ]
