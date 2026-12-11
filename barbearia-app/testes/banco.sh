#!/bin/bash
# Sobe um Postgres limpo imitando o Supabase e carrega o banco do app.
# Uso: banco.sh            → recria e carrega schema + gestao + melhorias + cliente-pelo-celular + subservicos + horarios-pela-duracao
#      banco.sh sql ARQ    → roda um arquivo SQL
set -e
PGBIN=/usr/lib/postgresql/16/bin; D=/var/tmp/pgtest; P=5499
psqlr() { su postgres -c "psql -h $D -p $P -X -q $*"; }
if [ "$1" = "sql" ]; then
  cp "$2" $D/x.sql; chmod a+r $D/x.sql; psqlr "-f $D/x.sql" 2>&1; exit 0
fi
su postgres -c "$PGBIN/pg_ctl -D $D/data stop -m fast" >/dev/null 2>&1 || true
rm -rf $D; mkdir -p $D; chown postgres $D
cat > $D/stub.sql <<'EOF'
create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
create schema auth;
create table auth.users (id uuid primary key default gen_random_uuid());
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated;
create publication supabase_realtime;
create schema vault; create schema extensions;
-- privilégios padrão do Supabase: tudo em public liberado para anon/authenticated (a RLS é que protege)
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
grant usage on schema public to anon, authenticated, service_role;
EOF
APP="$(cd "$(dirname "$0")/.." && pwd)"
cp "$APP/supabase/schema.sql" "$APP/supabase/gestao.sql" "$APP/supabase/melhorias.sql" "$APP/supabase/cliente-pelo-celular.sql" "$APP/supabase/subservicos.sql" "$APP/supabase/horarios-pela-duracao.sql" $D/
chmod a+r $D/*.sql
su postgres -c "$PGBIN/initdb -D $D/data -A trust >/dev/null && $PGBIN/pg_ctl -D $D/data -o '-k $D -p $P -c listen_addresses= -c wal_level=logical' -l $D/log start >/dev/null"
psqlr "-v ON_ERROR_STOP=1 -f $D/stub.sql -f $D/schema.sql -f $D/gestao.sql -f $D/melhorias.sql -f $D/cliente-pelo-celular.sql -f $D/subservicos.sql -f $D/horarios-pela-duracao.sql" 2>&1 | grep -v NOTICE || true
# Os testes mais antigos foram escritos para a grade fixa (de 15 ou 30 min).
# O t-horarios.sql e o e2e ligam "pela duração" quando precisam.
psqlr "-c 'update public.config set horarios_pela_duracao = false'" >/dev/null
echo "BANCO PRONTO"
