-- =====================================================================
-- TESTES DOS HORÁRIOS PELA DURAÇÃO DO SERVIÇO (horarios-pela-duracao.sql)
-- Corte 45 min, Barba 15 min, Relaxamento 1h30; terça a sábado, 9h às 19h, almoço 12h às 13h.
-- =====================================================================
\set QUIET on
create or replace function public.t(nome text, papel text, comando text, espera text, usuario text default null)
returns void language plpgsql as $$
declare res text; erro text; ok boolean;
begin
  perform set_config('request.jwt.claim.sub', coalesce(usuario, ''), true);
  execute format('set local role %I', papel);
  begin execute comando into res; exception when others then erro := sqlerrm; end;
  reset role;
  ok := case when espera = 'erro' then erro is not null when espera = 'ok' then erro is null
             when espera like 'erro:%' then erro like '%' || substr(espera, 6) || '%'
             else erro is null and coalesce(res, '(null)') = substr(espera, 2) end;
  raise notice '% % → %', case when ok then 'PASSOU' else 'FALHOU' end, nome, left(coalesce('ERRO: ' || erro, coalesce(res, '(null)')), 160);
end $$;
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
insert into admins values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
\set ADM '11111111-1111-1111-1111-111111111111'
select ((now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7)) as terca \gset
create or replace function public.lista(s int, d date) returns text language sql as
  $$ select coalesce(string_agg(hora, ' ' order by hora), '') from public.horarios_livres(s, d) $$;
create or replace function public.manha(s int, d date) returns text language sql as
  $$ select coalesce(string_agg(hora, ' ' order by hora), '') from public.horarios_livres(s, d) where hora < '12:00' $$;

\echo ===== PADRÃO NUM BANCO NOVO =====
alter table config alter column horarios_pela_duracao set default true;
select t('banco novo já vem "pela duração"', 'authenticated', $q$select (select column_default from information_schema.columns where table_name = 'config' and column_name = 'horarios_pela_duracao')$q$, '=true', :'ADM');
update config set horarios_pela_duracao = true;
update servicos set duracao_min = 45 where id = 1;  -- como na barbearia (o banco de teste vem com 30)

\echo ===== AGENDA VAZIA =====
select t('corte de 45 em 45, recomeça às 13h', 'anon', format($q$select lista(1, %L)$q$, :'terca'), '=09:00 09:45 10:30 11:15 13:00 13:45 14:30 15:15 16:00 16:45 17:30 18:15');
select t('barba de 15 em 15 (36 horários)', 'anon', format($q$select count(*)::text from horarios_livres(2, %L)$q$, :'terca'), '=36');
select t('barba tem 09:15 e 11:45', 'anon', format($q$select (exists(select 1 from horarios_livres(2, %L) where hora = '09:15') and exists(select 1 from horarios_livres(2, %L) where hora = '11:45'))::text$q$, :'terca', :'terca'), '=true');
select t('relaxamento de 1h30 em 1h30', 'anon', format($q$select lista(4, %L)$q$, :'terca'), '=09:00 10:30 13:00 14:30 16:00 17:30');
select t('nada invade o almoço nem passa das 19h', 'anon', format($q$select count(*)::text from horarios_livres(1, %L) where (hora >= '11:16' and hora < '13:00') or hora > '18:15'$q$, :'terca'), '=0');

\echo ===== DEPOIS DE UM HORÁRIO MARCADO =====
select t('cliente marca corte 13:45', 'anon', format($q$select criar_agendamento(1, %L, '13:45', 'Ana Souza', '37900000301')->>'servico'$q$, :'terca'), '=Corte');
select t('barba encaixa até 13:30 e volta às 14:30', 'anon', format($q$select string_agg(hora, ' ' order by hora) from horarios_livres(2, %L) where hora between '13:00' and '14:45'$q$, :'terca'), '=13:00 13:15 13:30 14:30 14:45');
select t('corte continua 14:30, 15:15...', 'anon', format($q$select string_agg(hora, ' ' order by hora) from horarios_livres(1, %L) where hora >= '13:00'$q$, :'terca'), '=13:00 14:30 15:15 16:00 16:45 17:30 18:15');
select t('cliente marca barba 14:30', 'anon', format($q$select criar_agendamento(2, %L, '14:30', 'Bia Lima', '37900000302')->>'servico'$q$, :'terca'), '=Barba');
select t('corte agora começa colado: 14:45, 15:30...', 'anon', format($q$select string_agg(hora, ' ' order by hora) from horarios_livres(1, %L) where hora >= '14:00'$q$, :'terca'), '=14:45 15:30 16:15 17:00 17:45');
select t('horário fora do encaixe é recusado (corte 10:00)', 'anon', format($q$select criar_agendamento(1, %L, '10:00', 'Caio Dias', '37900000303')::text$q$, :'terca'), 'erro');

\echo ===== LANÇAMENTO DO BARBEIRO FORA DA GRADE (11:11) =====
insert into agendamentos (servico_id, cliente_nome, inicio, origem)
  values (1, 'Balcão', (:'terca'::date + time '11:11') at time zone 'America/Sao_Paulo', 'barbeiro');
select t('corte de manhã para antes do 11:11', 'anon', format($q$select manha(1, %L)$q$, :'terca'), '=09:00 09:45');
select t('barba de manhã vai até 10:45', 'anon', format($q$select max(hora) from horarios_livres(2, %L) where hora < '11:11'$q$, :'terca'), '=10:45');
select t('nada entre 11:00 e 12:00 (corte até 11:56)', 'anon', format($q$select count(*)::text from horarios_livres(2, %L) where hora >= '11:00' and hora < '12:00'$q$, :'terca'), '=0');
delete from agendamentos where cliente_nome = 'Balcão';
insert into agendamentos (servico_id, cliente_nome, inicio, origem)
  values (2, 'Balcão', (:'terca'::date + time '09:07') at time zone 'America/Sao_Paulo', 'barbeiro');
select t('barba às 09:07 → próximo corte arredondado 09:25', 'anon', format($q$select manha(1, %L)$q$, :'terca'), '=09:25 10:10 10:55');
delete from agendamentos where cliente_nome = 'Balcão';

\echo ===== BLOQUEIO =====
insert into bloqueios (inicio, fim, motivo) values ((:'terca'::date + time '09:00') at time zone 'America/Sao_Paulo', (:'terca'::date + time '10:10') at time zone 'America/Sao_Paulo', 'médico');
select t('depois do bloqueio, recomeça às 10:10', 'anon', format($q$select manha(1, %L)$q$, :'terca'), '=10:10 10:55');
delete from bloqueios;

\echo ===== DATA ESPECIAL (SEM ALMOÇO) =====
insert into datas_especiais (dia, abre, fecha) values (:'terca'::date - 1, '10:00', '13:00');
select t('segunda especial 10h às 13h: corte 10:00, 10:45, 11:30, 12:15', 'anon', format($q$select lista(1, %L::date - 1)$q$, :'terca'), '=10:00 10:45 11:30 12:15');
delete from datas_especiais;

\echo ===== NOVO ATENDIMENTO DO BARBEIRO =====
select t('visitante não usa horarios_barbeiro', 'anon', format($q$select count(*)::text from horarios_barbeiro(1, %L)$q$, :'terca'), 'erro');
select t('usuário que não é barbeiro também não', 'authenticated', format($q$select count(*)::text from horarios_barbeiro(1, %L)$q$, :'terca'), 'erro:SEM_PERMISSAO', '22222222-2222-2222-2222-222222222222');
select t('barbeiro vê os mesmos encaixes do dia', 'authenticated', format($q$select string_agg(hora, ' ' order by hora) from horarios_barbeiro(1, %L) where hora >= '14:00'$q$, :'terca'), '=14:45 15:30 16:15 17:00 17:45', :'ADM');
select t('cliente não vê terça de duas semanas atrás', 'anon', format($q$select count(*)::text from horarios_livres(1, %L::date - 14)$q$, :'terca'), '=0');
select t('barbeiro vê terça de duas semanas atrás (retroativo)', 'authenticated', format($q$select count(*)::text from horarios_barbeiro(1, %L::date - 14)$q$, :'terca'), '=12', :'ADM');
select t('barbeiro vê hoje inteiro, inclusive o que já passou', 'authenticated', $q$select (count(*) > 0 or not exists (select 1 from config where extract(dow from (now() at time zone 'America/Sao_Paulo'))::int = any(dias_semana)))::text from horarios_barbeiro(2, (now() at time zone 'America/Sao_Paulo')::date) where hora = '09:00'$q$, '=true', :'ADM');
select t('barbeiro lança atendimento retroativo 11:11', 'authenticated', format($q$with x as (insert into agendamentos (servico_id, cliente_nome, inicio, origem, status, valor_cobrado_centavos) values (1, 'Retroativo', (%L::date - 14 + time '11:11') at time zone 'America/Sao_Paulo', 'barbeiro', 'concluido', 7000) returning 1) select count(*)::text from x$q$, :'terca'), '=1', :'ADM');
select t('dia sem expediente: lista vazia', 'authenticated', format($q$select count(*)::text from horarios_barbeiro(1, %L::date - 2)$q$, :'terca'), '=0', :'ADM');

\echo ===== GRADE FIXA CONTINUA DISPONÍVEL =====
update config set horarios_pela_duracao = false, passo_min = 30;
select t('grade de 30: corte 09:00 09:30 10:00 ...', 'anon', format($q$select manha(1, %L::date + 7)$q$, :'terca'), '=09:00 09:30 10:00 10:30 11:00');
update config set horarios_pela_duracao = true;
select t('barbeiro troca a opção nos Ajustes', 'authenticated', $q$with x as (update config set horarios_pela_duracao = false where id = 1 returning 1) select count(*)::text from x$q$, '=1', :'ADM');
select t('visitante não troca', 'anon', $q$with x as (update config set horarios_pela_duracao = true where id = 1 returning 1) select count(*)::text from x$q$, 'erro');
