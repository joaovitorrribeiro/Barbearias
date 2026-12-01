-- =====================================================================
-- TESTES DA CONFIRMAÇÃO DO WHATSAPP POR CÓDIGO
-- =====================================================================
\set QUIET on
\pset tuples_only on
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
\set ADM '11111111-1111-1111-1111-111111111111'

\echo ===== DESLIGADA (padrão): tudo como antes =====
select t('info_publica avisa que está desligada', 'anon', $q$select info_publica()->>'confirmar_por_codigo'$q$, '=false');
select t('agenda sem código', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Sem Codigo', '37911110001')->>'servico'$q$, :'terca'), '=Corte');
select t('robô não gera código com a função desligada', 'service_role', $q$select gerar_codigo('37911110002')::text$q$, 'erro');

\echo ===== LIGADA =====
update config set confirmar_por_codigo = true;
select t('sem chave, agendamento é recusado', 'anon', format($q$select criar_agendamento(1, %L, '10:00', 'Ana', '37922220001')::text$q$, :'terca'), 'erro');
select t('erro diz que precisa de código', 'anon', format($q$select criar_agendamento(1, %L, '10:00', 'Ana', '37922220001')::text$q$, :'terca'), 'erro');
select t('fila de espera também exige', 'anon', format($q$select entrar_lista_espera(1, %L, 'Ana', '37922220001')::text$q$, :'terca'), 'erro');
select t('visitante não gera código (só o robô)', 'anon', $q$select gerar_codigo('37922220001')::text$q$, 'erro');
select t('barbeiro logado também não', 'authenticated', $q$select gerar_codigo('37922220001')::text$q$, 'erro', :'ADM');
select t('visitante não lê códigos', 'anon', 'select count(*)::text from codigos_verificacao', 'erro');
select t('visitante não lê aparelhos', 'anon', 'select count(*)::text from aparelhos', 'erro');

-- O robô gera o código (guardamos aqui só para o teste)
create temp table cod as select gerar_codigo('(37) 9 2222-0001', '200.1.1.1') as j;
grant select on cod to anon, authenticated;
select t('código tem 6 dígitos', 'postgres', $q$select (j->>'codigo' ~ '^[0-9]{6}$')::text from cod$q$, '=true');
select t('código não fica gravado em texto', 'postgres', $q$select (select count(*) from codigos_verificacao where codigo_hash like '%' || (select j->>'codigo' from cod) || '%')::text$q$, '=0');
select t('reenviar em menos de 30s: recusado', 'service_role', $q$select gerar_codigo('37922220001')::text$q$, 'erro');
select t('código errado', 'anon', $q$select confirmar_codigo('37922220001', case when (select j->>'codigo' from cod) = '000000' then '111111' else '000000' end)->>'erro'$q$, '=CODIGO_ERRADO');
select t('tentativa errada fica contada', 'postgres', $q$select tentativas::text from codigos_verificacao where tel = '5537922220001'$q$, '=1');
select t('código com letras não passa', 'anon', $q$select confirmar_codigo('37922220001', 'abc123')->>'ok'$q$, '=false');
select t('código certo devolve a chave', 'anon', $q$select (confirmar_codigo('37922220001', (select j->>'codigo' from cod))->>'chave' is not null)::text$q$, '=true');
select t('chave guardada só como resumo', 'postgres', $q$select (length(chave_hash) = 64)::text from aparelhos where tel = '5537922220001'$q$, '=true');
select t('código não vale de novo', 'anon', $q$select confirmar_codigo('37922220001', (select j->>'codigo' from cod))::text$q$, 'erro');

-- Pega a chave criada (reproduzindo a confirmação com um código novo, para o teste ter a chave em mãos)
update codigos_verificacao set criado_em = now() - interval '1 minute';
create temp table cod2 as select gerar_codigo('37922220001') as j;
grant select on cod2 to anon, authenticated;
create temp table chv as select confirmar_codigo('37922220001', (select j->>'codigo' from cod2)) as j;
grant select on chv to anon, authenticated;
select (j->>'chave') as chave from chv \gset
select t('com a chave, agenda', 'anon', format($q$select criar_agendamento(1, %L, '10:00', 'Ana', '37922220001', null, false, %L)->>'servico'$q$, :'terca', :'chave'), '=Corte');
select t('chave de outro número não serve', 'anon', format($q$select criar_agendamento(1, %L, '11:00', 'Outro', '37933330001', null, false, %L)::text$q$, :'terca', :'chave'), 'erro');
select t('chave inventada não serve', 'anon', format($q$select criar_agendamento(1, %L, '11:00', 'Ana', '37922220001', null, false, gen_random_uuid())::text$q$, :'terca'), 'erro');
select t('fila de espera com a chave', 'anon', format($q$select entrar_lista_espera(1, %L, 'Ana', '37922220001', null, %L)->>'ok'$q$, :'terca', :'chave'), '=true');
select t('meus horários mostra o próximo', 'anon', format($q$select json_array_length(meus_horarios(%L)->'proximos')::text$q$, :'chave'), '=1');
select t('meus horários traz o link do horário', 'anon', format($q$select (meus_horarios(%L)->'proximos'->0->>'token' is not null)::text$q$, :'chave'), '=true');
select t('meus horários com chave inventada: erro', 'anon', $q$select meus_horarios(gen_random_uuid())::text$q$, 'erro');
update aparelhos set expira_em = now() - interval '1 minute' where tel = '5537922220001';
select t('depois de 90 dias pede código de novo', 'anon', format($q$select criar_agendamento(1, %L, '13:00', 'Ana', '37922220001', null, false, %L)::text$q$, :'terca', :'chave'), 'erro');
update aparelhos set expira_em = now() + interval '90 days' where tel = '5537922220001';
select t('sair deste celular', 'anon', format($q$select sair_do_aparelho(%L)->>'ok'$q$, :'chave'), '=true');
select t('depois de sair, a chave não vale', 'anon', format($q$select meus_horarios(%L)::text$q$, :'chave'), 'erro');

\echo ===== FORÇA BRUTA E BOMBARDEIO =====
update codigos_verificacao set criado_em = now() - interval '1 hour';
create temp table cod3 as select gerar_codigo('37944440001') as j;
do $$ begin for i in 1..5 loop perform confirmar_codigo('37944440001', '999999'); end loop; end $$;
select t('após 5 erros, nem o código certo entra', 'postgres', $q$select confirmar_codigo('37944440001', (select j->>'codigo' from cod3))::text$q$, 'erro');
select t('código bloqueado não entra', 'anon', $q$select confirmar_codigo('37944440001', '123456')::text$q$, 'erro');
create temp table cod4 as select gerar_codigo('37944440002') as j;
update codigos_verificacao set expira_em = now() - interval '1 second' where tel = '5537944440002';
select t('código vencido (10 min) não entra', 'postgres', $q$select confirmar_codigo('37944440002', (select j->>'codigo' from cod4))::text$q$, 'erro');
do $$
declare n int := 0;
begin
  for i in 1..6 loop
    begin
      update public.codigos_verificacao set criado_em = criado_em - interval '31 seconds' where tel = '5537955550001';
      perform public.gerar_codigo('37955550001', '10.0.0.9');
      n := n + 1;
    exception when others then raise notice 'parou no %º: %', i, sqlerrm; exit;
    end;
  end loop;
  raise notice '% códigos para o mesmo número em 15 min (limite 3)', n;
end $$;
select t('limite de 3 códigos por número a cada 15 min', 'postgres', $q$select count(*)::text from codigos_verificacao where tel = '5537955550001'$q$, '=3');
do $$
declare n int := 0;
begin
  for i in 1..15 loop
    begin perform public.gerar_codigo('379666' || lpad(i::text, 5, '0'), '10.0.0.77'); n := n + 1;
    exception when others then exit; end;
  end loop;
  raise notice '% códigos do mesmo endereço em 1 hora (limite 10)', n;
end $$;
select t('limite de 10 códigos por endereço por hora', 'postgres', $q$select count(*)::text from codigos_verificacao where tel like '5537966600%' or tel like '5537966601%'$q$, '=10');
select t('endereço não fica gravado em texto', 'postgres', $q$select count(*)::text from codigos_verificacao where ip_hash like '%10.0.0%'$q$, '=0');

\echo ===== LGPD =====
select t('exclusão apaga aparelhos e códigos do cliente', 'authenticated', $q$select (excluir_dados_cliente('37922220001') is not null)::text$q$, '=true', :'ADM');
select t('nada sobra daquele número', 'postgres', $q$select ((select count(*) from aparelhos where tel = '5537922220001') + (select count(*) from codigos_verificacao where tel = '5537922220001'))::text$q$, '=0');
