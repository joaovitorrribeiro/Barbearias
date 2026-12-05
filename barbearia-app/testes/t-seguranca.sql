-- =====================================================================
-- TESTES DE SEGURANÇA: cada linha imprime PASSOU/FALHOU
-- espera: 'erro' (deve ser barrado), 'ok' (deve funcionar) ou '=valor'
-- =====================================================================
\set QUIET on
set client_min_messages = notice;
create or replace function public.t(nome text, papel text, comando text, espera text, usuario text default null)
returns void language plpgsql as $$
declare res text; erro text; ok boolean;
begin
  perform set_config('request.jwt.claim.sub', coalesce(usuario, ''), true);
  execute format('set local role %I', papel);
  begin
    execute comando into res;
  exception when others then erro := sqlerrm;
  end;
  reset role;
  ok := case when espera = 'erro' then erro is not null
             when espera = 'ok' then erro is null
             else erro is null and coalesce(res, '(null)') = substr(espera, 2) end;
  raise notice '% [%] % → %', case when ok then 'PASSOU' else 'FALHOU' end, papel, nome,
    left(coalesce('ERRO: ' || erro, coalesce(res, '(null)')), 110);
end $$;

-- dados de base
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111'), ('22222222-2222-2222-2222-222222222222');
insert into admins values ('11111111-1111-1111-1111-111111111111');
select (current_date + ((9 - extract(dow from current_date)::int) % 7 + 7)) as terca \gset
set role anon;
select criar_agendamento(1, :'terca', '09:00', 'Vítima Teste', '37999990000') is not null as criado;
reset role;
select token as tok from agendamentos limit 1 \gset
\echo
\echo ===== VISITANTE (anon) tentando ler e alterar tabelas =====
select t('ler agendamentos', 'anon', 'select count(*)::text from agendamentos', 'erro');
select t('ler telefones', 'anon', 'select string_agg(cliente_tel, '','') from agendamentos', 'erro');
select t('ler config (whatsapp do dono)', 'anon', 'select count(*)::text from config', 'erro');
select t('ler servicos direto', 'anon', 'select count(*)::text from servicos', 'erro');
select t('ler admins', 'anon', 'select count(*)::text from admins', 'erro');
select t('ler mensagens', 'anon', 'select count(*)::text from mensagens', 'erro');
select t('ler bloqueios', 'anon', 'select count(*)::text from bloqueios', 'erro');
select t('inserir agendamento direto', 'anon', $q$with x as (insert into agendamentos(servico_id,cliente_nome,cliente_tel,inicio,origem) values (1,'Hacker','37911112222', now()+interval '3 days','site') returning 1) select count(*)::text from x$q$, 'erro');
select t('apagar agendamentos', 'anon', 'with x as (delete from agendamentos returning 1) select count(*)::text from x', 'erro');
select t('alterar agendamentos', 'anon', $q$with x as (update agendamentos set status='cancelado' returning 1) select count(*)::text from x$q$, 'erro');
select t('virar admin', 'anon', $q$with x as (insert into admins values ('22222222-2222-2222-2222-222222222222') returning 1) select count(*)::text from x$q$, 'erro');
select t('mudar preço', 'anon', $q$with x as (update servicos set preco_centavos=1 returning 1) select count(*)::text from x$q$, 'erro');
select t('criar bloqueio', 'anon', $q$with x as (insert into bloqueios(inicio,fim) values (now(), now()+interval '1 day') returning 1) select count(*)::text from x$q$, 'erro');
\echo
\echo ===== VISITANTE chamando funções internas e de gestão =====
select t('periodo_ocupado', 'anon', 'select periodo_ocupado(now(), now())::text', 'erro');
select t('pegar_mensagens (fila do WhatsApp)', 'anon', 'select count(*)::text from pegar_mensagens(10)', 'erro');
select t('relatorio', 'anon', 'select relatorio(current_date-30, current_date)::text', 'erro');
select t('cliente_detalhe', 'anon', $q$select cliente_detalhe('37999990000', null, null)::text$q$, 'erro');
select t('buscar_clientes', 'anon', $q$select buscar_clientes('', 'gasto')::text$q$, 'erro');
select t('clientes_sumidos', 'anon', 'select clientes_sumidos()::text', 'erro');
select t('is_admin', 'anon', 'select is_admin()::text', 'erro');
\echo
\echo ===== VISITANTE abusando das funções públicas =====
-- O WhatsApp da barbearia é público de propósito (botão "Chamar no WhatsApp").
-- O que não pode vazar: telefone de cliente e WhatsApp pessoal de profissional (testado em t-melhorias.sql).
select t('info_publica não vaza telefone de cliente', 'anon', $q$select (info_publica()::text like '%37988880001%')::text$q$, '=false');
select t('injeção no nome fica como texto', 'anon', format($q$select (criar_agendamento(1, %L, '10:00', 'x''); drop table agendamentos; --', '37988880001')->>'servico')$q$, :'terca'), 'ok');
select t('tabela continua existindo', 'postgres', 'select count(*)::text from agendamentos', '=2');
select t('hora inventada 10:07', 'anon', format($q$select criar_agendamento(1, %L, '10:07', 'Fulano', '37988880002')::text$q$, :'terca'), 'erro');
select t('hora com lixo', 'anon', format($q$select criar_agendamento(1, %L, '10:00:00; select 1', 'Fulano', '37988880002')::text$q$, :'terca'), 'erro');
select t('dia nulo', 'anon', $q$select criar_agendamento(1, null, '10:00', 'Fulano', '37988880002')::text$q$, 'erro');
select t('serviço inexistente', 'anon', format($q$select criar_agendamento(999, %L, '10:00', 'Fulano', '37988880002')::text$q$, :'terca'), 'erro');
select t('dia no passado', 'anon', $q$select criar_agendamento(1, current_date - 7, '10:00', 'Fulano', '37988880002')::text$q$, 'erro');
select t('dia daqui a 1 ano', 'anon', $q$select criar_agendamento(1, current_date + 365, '10:00', 'Fulano', '37988880002')::text$q$, 'erro');
select t('nome gigante (10 mil letras)', 'anon', format($q$select criar_agendamento(1, %L, '10:30', repeat('a', 10000), '37988880002')::text$q$, :'terca'), 'erro');
select t('nome só com espaços', 'anon', format($q$select criar_agendamento(1, %L, '10:30', '      ', '37988880002')::text$q$, :'terca'), 'erro');
select t('telefone com letras', 'anon', format($q$select criar_agendamento(1, %L, '10:30', 'Fulano', 'abc')::text$q$, :'terca'), 'erro');
select t('telefone curto', 'anon', format($q$select criar_agendamento(1, %L, '10:30', 'Fulano', '9999-9999')::text$q$, :'terca'), 'erro');
select t('telefone com +55 e símbolos', 'anon', format($q$select (criar_agendamento(1, %L, '10:30', 'Fulano Mais', '+55 (37) 9 8888-0003')->>'servico')$q$, :'terca'), '=Corte');
select t('telefone com zero na frente (037)', 'anon', format($q$select (criar_agendamento(1, %L, '11:00', 'Fulano Zero', '037 98888-0004')->>'servico')$q$, :'terca'), '=Corte');
select t('nome com caracteres invisíveis', 'postgres', $q$select (count(*) = 0)::text from agendamentos where cliente_nome ~ '[​-‏‪-‮⁦-⁩]'$q$, '=true');
select t('ver agendamento com código inválido', 'anon', $q$select ver_agendamento('00000000-0000-0000-0000-000000000000')::text$q$, '=(null)');
select t('ver agendamento devolve só o primeiro nome', 'anon', format($q$select ver_agendamento(%L)->>'nome'$q$, :'tok'), '=Vítima');
select t('ver agendamento não devolve telefone', 'anon', format($q$select (ver_agendamento(%L)::text like '%%9999%%')::text$q$, :'tok'), '=false');
select t('cancelar com código inválido', 'anon', $q$select cancelar_agendamento('00000000-0000-0000-0000-000000000000')::text$q$, 'erro');
\echo
\echo ===== USUÁRIO LOGADO QUE NÃO É O BARBEIRO =====
select t('ler agendamentos', 'authenticated', 'select count(*)::text from agendamentos', '=0', '22222222-2222-2222-2222-222222222222');
select t('se colocar como admin', 'authenticated', $q$with x as (insert into admins values ('22222222-2222-2222-2222-222222222222') returning 1) select count(*)::text from x$q$, 'erro', '22222222-2222-2222-2222-222222222222');
select t('relatorio', 'authenticated', 'select relatorio(current_date-30, current_date)::text', 'erro', '22222222-2222-2222-2222-222222222222');
select t('buscar clientes', 'authenticated', $q$select buscar_clientes('', 'gasto')::text$q$, 'erro', '22222222-2222-2222-2222-222222222222');
select t('alterar preço', 'authenticated', $q$with x as (update servicos set preco_centavos=1 returning 1) select count(*)::text from x$q$, '=0', '22222222-2222-2222-2222-222222222222');
select t('pegar_mensagens', 'authenticated', 'select count(*)::text from pegar_mensagens(10)', 'erro', '22222222-2222-2222-2222-222222222222');
\echo
\echo ===== BARBEIRO (admin) =====
select t('ler agenda', 'authenticated', 'select (count(*) > 0)::text from agendamentos', '=true', '11111111-1111-1111-1111-111111111111');
select t('valor negativo no fechamento', 'authenticated', $q$with x as (update agendamentos set status='concluido', valor_cobrado_centavos=-100 returning 1) select count(*)::text from x$q$, 'erro', '11111111-1111-1111-1111-111111111111');
select t('forma de pagamento inventada', 'authenticated', $q$with x as (update agendamentos set status='concluido', forma_pagamento='bitcoin' returning 1) select count(*)::text from x$q$, 'erro', '11111111-1111-1111-1111-111111111111');
select t('não altera a fila de mensagens', 'authenticated', $q$with x as (update mensagens set destino='5511900000000' returning 1) select count(*)::text from x$q$, 'erro', '11111111-1111-1111-1111-111111111111');
select t('não cria outro admin', 'authenticated', $q$with x as (insert into admins values ('22222222-2222-2222-2222-222222222222') returning 1) select count(*)::text from x$q$, 'erro', '11111111-1111-1111-1111-111111111111');
select t('relatorio funciona', 'authenticated', 'select (relatorio(current_date-30, current_date) is not null)::text', '=true', '11111111-1111-1111-1111-111111111111');
select t('relatorio com período de 5 anos', 'authenticated', 'select relatorio(current_date-1800, current_date)::text', 'erro', '11111111-1111-1111-1111-111111111111');
\echo
\echo ===== ABUSO: quantos agendamentos falsos um visitante consegue criar =====
do $$
declare dia date := current_date + ((9 - extract(dow from current_date)::int) % 7 + 7); n int := 0; h record;
begin
  set local role anon;
  for i in 1..60 loop
    begin
      select hora into h from horarios_livres(2, dia + (i % 4)) limit 1;
      exit when h is null;
      perform criar_agendamento(2, dia + (i % 4), h.hora, 'Robo ' || i, '3797' || lpad(i::text, 7, '0'));
      n := n + 1;
    exception when others then
      raise notice 'parou no %º: %', i, sqlerrm; exit;
    end;
  end loop;
  reset role;
  raise notice '% agendamentos falsos aceitos em sequência, com telefones diferentes', n;
end $$;
