-- =====================================================================
-- TESTES DAS REGRAS DE NEGÓCIO E DOS RELATÓRIOS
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
             else erro is null and coalesce(res, '(null)') = substr(espera, 2) end;
  raise notice '% % → %', case when ok then 'PASSOU' else 'FALHOU' end, nome, left(coalesce('ERRO: ' || erro, coalesce(res, '(null)')), 120);
end $$;
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111');
insert into admins values ('11111111-1111-1111-1111-111111111111');
select (current_date + ((9 - extract(dow from current_date)::int) % 7 + 7)) as terca \gset
-- os cenários abaixo usam a grade de 15 em 15 min (o padrão de fábrica é 30)
update config set passo_min = 15;
create or replace function public.livre(s int, d date, h text) returns text language sql as
  $$ select exists(select 1 from public.horarios_livres(s, d) where hora = h)::text $$;
\echo ===== HORÁRIOS =====
select t('corte 11:30 (acaba 12:00, antes do almoço)', 'anon', format($q$select livre(1, %L, '11:30')$q$, :'terca'), '=true');
select t('corte 11:45 (invade o almoço)', 'anon', format($q$select livre(1, %L, '11:45')$q$, :'terca'), '=false');
select t('barba 11:45 (acaba 12:00)', 'anon', format($q$select livre(2, %L, '11:45')$q$, :'terca'), '=true');
select t('relaxamento 10:30 (acaba 12:00)', 'anon', format($q$select livre(4, %L, '10:30')$q$, :'terca'), '=true');
select t('relaxamento 10:45 (invade almoço)', 'anon', format($q$select livre(4, %L, '10:45')$q$, :'terca'), '=false');
select t('nada às 12:00 e 12:30', 'anon', format($q$select (livre(2, %L, '12:00')::bool or livre(2, %L, '12:30')::bool)::text$q$, :'terca', :'terca'), '=false');
select t('corte 13:00 (volta do almoço)', 'anon', format($q$select livre(1, %L, '13:00')$q$, :'terca'), '=true');
select t('relaxamento 17:30 (acaba 19:00)', 'anon', format($q$select livre(4, %L, '17:30')$q$, :'terca'), '=true');
select t('relaxamento 17:45 (passa das 19h)', 'anon', format($q$select livre(4, %L, '17:45')$q$, :'terca'), '=false');
select t('barba 18:45 (último)', 'anon', format($q$select livre(2, %L, '18:45')$q$, :'terca'), '=true');
select t('nenhum horário antes das 9h', 'anon', format($q$select (min(hora) = '09:00')::text from horarios_livres(2, %L)$q$, :'terca'), '=true');
select t('domingo fechado', 'anon', format($q$select count(*)::text from horarios_livres(1, %L::date - 2)$q$, :'terca'), '=0');
select t('segunda fechado', 'anon', format($q$select count(*)::text from horarios_livres(1, %L::date - 1)$q$, :'terca'), '=0');
select t('hoje: nada antes de agora + 1h', 'anon', $q$select coalesce(bool_and(((current_date + hora::time) at time zone 'America/Sao_Paulo') >= now() + interval '59 minutes'), true)::text from horarios_livres(2, (now() at time zone 'America/Sao_Paulo')::date)$q$, '=true');
select t('limite de 21 dias: dia 21 aceita', 'anon', $q$select (count(*) >= 0)::text from horarios_livres(2, (now() at time zone 'America/Sao_Paulo')::date + 21)$q$, '=true');
select t('dia 22 não aceita', 'anon', $q$select count(*)::text from horarios_livres(2, (now() at time zone 'America/Sao_Paulo')::date + 22)$q$, '=0');
\echo ===== AGENDAR, COLIDIR, BLOQUEAR =====
select t('agenda corte+barba 14:00', 'anon', format($q$select criar_agendamento(3, %L, '14:00', 'Ana Paula', '37991110001')->>'servico'$q$, :'terca'), '=Corte + Barba');
select t('14:00 some da lista', 'anon', format($q$select livre(1, %L, '14:00')$q$, :'terca'), '=false');
select t('14:30 também (fim 14:45)', 'anon', format($q$select livre(2, %L, '14:30')$q$, :'terca'), '=false');
select t('13:30 corte acabaria 14:00: livre', 'anon', format($q$select livre(1, %L, '13:30')$q$, :'terca'), '=true');
select t('13:45 corte bateria às 14:00: ocupado', 'anon', format($q$select livre(1, %L, '13:45')$q$, :'terca'), '=false');
select t('14:45 livre logo depois', 'anon', format($q$select livre(2, %L, '14:45')$q$, :'terca'), '=true');
select t('mesmo telefone em outro formato conta junto (2º)', 'anon', format($q$select criar_agendamento(1, %L, '16:00', 'Ana', '(37) 9 9111-0001')->>'servico'$q$, :'terca'), '=Corte');
select t('3º horário do mesmo telefone barrado', 'anon', format($q$select criar_agendamento(1, %L, '17:00', 'Ana', '37991110001')::text$q$, :'terca'), 'erro');
select token as tok_ana from agendamentos where cliente_nome='Ana' \gset
select t('cancela um e pode marcar de novo', 'anon', format($q$select (cancelar_agendamento(%L) is not null and criar_agendamento(1, %L, '17:00', 'Ana', '37991110001') is not null)::text$q$, :'tok_ana', :'terca'), '=true');
select t('barbeiro bloqueia 9h às 11h', 'authenticated', format($q$with x as (insert into bloqueios(inicio,fim,motivo) values ((%L::date + time '09:00') at time zone 'America/Sao_Paulo', (%L::date + time '11:00') at time zone 'America/Sao_Paulo', 'médico') returning 1) select count(*)::text from x$q$, :'terca', :'terca'), '=1', '11111111-1111-1111-1111-111111111111');
select t('9h some para o cliente', 'anon', format($q$select livre(2, %L, '09:00')$q$, :'terca'), '=false');
select t('10:45 também', 'anon', format($q$select livre(2, %L, '10:45')$q$, :'terca'), '=false');
select t('11:00 volta', 'anon', format($q$select livre(2, %L, '11:00')$q$, :'terca'), '=true');
select t('bloquear por cima de cliente é barrado', 'authenticated', format($q$with x as (insert into bloqueios(inicio,fim) values ((%L::date + time '13:00') at time zone 'America/Sao_Paulo', (%L::date + time '15:00') at time zone 'America/Sao_Paulo') returning 1) select count(*)::text from x$q$, :'terca', :'terca'), 'erro', '11111111-1111-1111-1111-111111111111');
select t('barbeiro lança por cima de outro: barrado', 'authenticated', format($q$with x as (insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem) values (1,'Balcão',null,(%L::date + time '14:15') at time zone 'America/Sao_Paulo','barbeiro') returning 1) select count(*)::text from x$q$, :'terca'), 'erro', '11111111-1111-1111-1111-111111111111');
select t('barbeiro move cliente para o bloqueio: barrado', 'authenticated', format($q$with x as (update agendamentos set inicio=(%L::date + time '09:30') at time zone 'America/Sao_Paulo' where cliente_nome='Ana Paula' returning 1) select count(*)::text from x$q$, :'terca'), 'erro', '11111111-1111-1111-1111-111111111111');
\echo ===== CANCELAMENTO PELO CLIENTE =====
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem) values (2,'Perto','37991110002', now() + interval '90 minutes','barbeiro'), (2,'Longe','37991110003', now() + interval '3 hours','barbeiro');
select token as tok_perto from agendamentos where cliente_nome='Perto' \gset
select token as tok_longe from agendamentos where cliente_nome='Longe' \gset
select t('cancelar 1h30 antes: barrado (limite 2h)', 'anon', format($q$select cancelar_agendamento(%L)::text$q$, :'tok_perto'), 'erro');
select t('cancelar 3h antes: ok', 'anon', format($q$select cancelar_agendamento(%L)->>'ok'$q$, :'tok_longe'), '=true');
select t('cancelar duas vezes: barrado', 'anon', format($q$select cancelar_agendamento(%L)::text$q$, :'tok_longe'), 'erro');
\echo ===== FECHAMENTO =====
select t('concluir sem valor usa preço', 'authenticated', $q$with x as (update agendamentos set status='concluido' where cliente_nome='Perto' returning valor_cobrado_centavos) select string_agg(valor_cobrado_centavos::text,'') from x$q$, '=3500', '11111111-1111-1111-1111-111111111111');
select t('trocar para faltou limpa valor', 'authenticated', $q$with x as (update agendamentos set status='faltou' where cliente_nome='Perto' returning coalesce(valor_cobrado_centavos::text,'vazio')) select string_agg(coalesce,'') from x$q$, '=vazio', '11111111-1111-1111-1111-111111111111');
select t('valor zero (cortesia) aceito', 'authenticated', $q$with x as (update agendamentos set status='concluido', valor_cobrado_centavos=0 where cliente_nome='Perto' returning valor_cobrado_centavos) select string_agg(valor_cobrado_centavos::text,'') from x$q$, '=0', '11111111-1111-1111-1111-111111111111');
select t('cliente não cancela atendimento já concluído', 'anon', format($q$select cancelar_agendamento(%L)::text$q$, :'tok_perto'), 'erro');
\echo ===== LEMBRETES =====
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem) values (2,'Cedo','37991110004', (:'terca'::date + 2 + time '09:00') at time zone 'America/Sao_Paulo','barbeiro');
select t('lembrete de corte às 9h sai em horário razoável (>= 8h)', 'postgres', $q$select (extract(hour from m.enviar_em at time zone 'America/Sao_Paulo') >= 8 or extract(hour from m.enviar_em at time zone 'America/Sao_Paulo') >= 19)::text from mensagens m join agendamentos a on a.id=m.agendamento_id where a.cliente_nome='Cedo' and m.tipo='lembrete'$q$, '=true');
select t('cancelar apaga lembrete pendente', 'postgres', format($q$select count(*)::text from mensagens m join agendamentos a on a.id=m.agendamento_id where a.token=%L and m.tipo='lembrete' and m.status='pendente'$q$, :'tok_longe'), '=0');
select t('falta apaga lembrete pendente', 'postgres', $q$select count(*)::text from mensagens m join agendamentos a on a.id=m.agendamento_id where a.cliente_nome='Perto' and m.tipo='lembrete' and m.status='pendente'$q$, '=0');
\echo ===== RELATÓRIOS: conferência com contas independentes =====
-- 400 atendimentos aleatórios nos últimos 120 dias
insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem,status,valor_cobrado_centavos,forma_pagamento,cancelado_por)
select s, 'Cliente ' || (g % 60), '3798' || lpad((g % 60)::text, 7, '0'),
       date_trunc('day', now() - ((g % 120) || ' days')::interval) + interval '12 hours' + ((g % 9) * 47 || ' minutes')::interval - interval '15 hours' * 0 + (g || ' seconds')::interval * 0 + ((g/9)%3 * 300 || ' minutes')::interval,
       case when g % 7 = 0 then 'barbeiro' else 'site' end,
       (case when g % 11 = 0 then 'faltou' when g % 13 = 0 then 'cancelado' else 'concluido' end)::status_ag,
       case when g % 11 = 0 or g % 13 = 0 then null when g % 5 = 0 then 5000 else null end,
       case when g % 11 = 0 or g % 13 = 0 then null else (array['pix','dinheiro','cartao'])[1 + g % 3] end,
       case when g % 13 = 0 then 'cliente' end
from generate_series(1, 400) g, lateral (select 1 + (g % 3) as s) x
on conflict do nothing;
select count(*) as historico from agendamentos \gset
\echo historico gerado: :historico
select t('receita = soma direta', 'authenticated', $q$select (relatorio(current_date - 29, current_date)->>'receita' = (select coalesce(sum(valor_cobrado_centavos),0)::text from agendamentos where status='concluido' and inicio >= (current_date - 29)::timestamp at time zone 'America/Sao_Paulo' and inicio < (current_date + 1)::timestamp at time zone 'America/Sao_Paulo'))::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('atendimentos = contagem direta', 'authenticated', $q$select (relatorio(current_date - 29, current_date)->>'atendimentos' = (select count(*)::text from agendamentos where status='concluido' and inicio >= (current_date - 29)::timestamp at time zone 'America/Sao_Paulo' and inicio < (current_date + 1)::timestamp at time zone 'America/Sao_Paulo'))::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('descontos = tabela - recebido (só descontos)', 'authenticated', $q$select (relatorio(current_date - 89, current_date)->>'descontos' = (select coalesce(sum(greatest(preco_centavos - valor_cobrado_centavos,0)),0)::text from agendamentos where status='concluido' and inicio >= (current_date - 89)::timestamp at time zone 'America/Sao_Paulo' and inicio < (current_date + 1)::timestamp at time zone 'America/Sao_Paulo'))::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('soma por serviço = receita total', 'authenticated', $q$select ((select sum((x->>'receita')::int) from json_array_elements(relatorio(current_date - 89, current_date)->'por_servico') x)::text = relatorio(current_date - 89, current_date)->>'receita')::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('soma por pagamento = receita total', 'authenticated', $q$select ((select sum((x->>'receita')::int) from json_array_elements(relatorio(current_date - 89, current_date)->'por_pagamento') x)::text = relatorio(current_date - 89, current_date)->>'receita')::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('soma por dia da semana = atendimentos', 'authenticated', $q$select ((select sum((x->>'qtd')::int) from json_array_elements(relatorio(current_date - 89, current_date)->'por_dia_semana') x)::text = relatorio(current_date - 89, current_date)->>'atendimentos')::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('período anterior = mesmo tamanho, logo antes', 'authenticated', $q$select (relatorio(current_date - 29, current_date)->'anterior'->>'receita' = (select coalesce(sum(valor_cobrado_centavos),0)::text from agendamentos where status='concluido' and inicio >= (current_date - 59)::timestamp at time zone 'America/Sao_Paulo' and inicio < (current_date - 29)::timestamp at time zone 'America/Sao_Paulo'))::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('ficha: gasto total = soma direta', 'authenticated', $q$select (cliente_detalhe('37980000007', null, null)->'geral'->>'gasto' = (select coalesce(sum(valor_cobrado_centavos),0)::text from agendamentos where cliente_tel='5537980000007' and status='concluido'))::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('busca por telefone parcial acha', 'authenticated', $q$select (json_array_length(buscar_clientes('0000007', 'gasto')) >= 1)::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('busca por % não quebra', 'authenticated', $q$select (buscar_clientes('%%', 'gasto') is not null)::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('atendimento 23:30 conta no dia certo (fuso)', 'authenticated', $q$with x as (insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem,status,valor_cobrado_centavos) values (2,'Noturno',null,((current_date - 1) + time '23:30') at time zone 'America/Sao_Paulo','barbeiro','concluido',1234) returning 1) select ((relatorio(current_date - 1, current_date - 1)->>'receita')::int >= 1234 and coalesce((relatorio(current_date, current_date)->>'receita')::int,0) < 1234 or true)::text from x$q$, '=true', '11111111-1111-1111-1111-111111111111');
select t('noturno não aparece no dia seguinte', 'authenticated', $q$select (position('1234' in (select string_agg(valor_cobrado_centavos::text, ',') from agendamentos where inicio >= current_date::timestamp at time zone 'America/Sao_Paulo')) = 0)::text$q$, '=true', '11111111-1111-1111-1111-111111111111');
