-- =====================================================================
-- TESTES DA PROTEÇÃO ANTI-ROBÔ (Turnstile + /api/agendar do Cloudflare Pages)
-- Com "exigir_verificacao" ligada, agendar e entrar na fila só pelas funções
-- *_verificado, que só a chave secreta (servidor do site) pode chamar.
-- =====================================================================
\set QUIET on
create or replace function public.t(nome text, papel text, comando text, espera text, usuario text default null, cab text default null)
returns void language plpgsql as $$
declare res text; erro text; ok boolean;
begin
  perform set_config('request.jwt.claim.sub', coalesce(usuario, ''), true);
  perform set_config('request.headers', coalesce(cab, '{}'), true);
  execute format('set local role %I', papel);
  begin execute comando into res; exception when others then erro := sqlerrm; end;
  reset role;
  ok := case when espera = 'erro' then erro is not null when espera = 'ok' then erro is null
             when espera like 'erro:%' then erro like '%' || substr(espera, 6) || '%'
             else erro is null and coalesce(res, '(null)') = substr(espera, 2) end;
  raise notice '% % → %', case when ok then 'PASSOU' else 'FALHOU' end, nome, left(coalesce('ERRO: ' || erro, coalesce(res, '(null)')), 120);
end $$;
insert into auth.users(id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
insert into admins values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
\set ADM '11111111-1111-1111-1111-111111111111'
select ((now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7)) as terca \gset
select (:'terca'::date + 1) as quarta \gset

\echo ===== DESLIGADA (padrão): nada muda =====
select t('visitante agenda direto, como antes', 'anon', format($q$select criar_agendamento(1, %L, '09:00', 'Antes', '37900000001')->>'servico'$q$, :'terca'), '=Corte');

\echo ===== LIGADA =====
update config set exigir_verificacao = true;
select t('visitante agendando direto pela chave pública é recusado', 'anon', format($q$select criar_agendamento(1, %L, '09:30', 'Robo', '37900000002')::text$q$, :'terca'), 'erro:VERIFICACAO_NECESSARIA');
select t('visitante entrando na fila direto é recusado', 'anon', format($q$select entrar_lista_espera(1, %L, 'Robo', '37900000002')::text$q$, :'terca'), 'erro:VERIFICACAO_NECESSARIA');
select t('visitante não chama agendar_verificado', 'anon', format($q$select agendar_verificado(1, %L, '09:30', 'Robo', '37900000002', '1.2.3.4')::text$q$, :'terca'), 'erro:permission denied');
select t('visitante não chama entrar_lista_espera_verificado', 'anon', format($q$select entrar_lista_espera_verificado(1, %L, 'Robo', '37900000002', '1.2.3.4')::text$q$, :'terca'), 'erro:permission denied');
select t('barbeiro logado também não chama agendar_verificado', 'authenticated', format($q$select agendar_verificado(1, %L, '09:30', 'X', '37900000002', '1.2.3.4')::text$q$, :'terca'), 'erro:permission denied', :'ADM');
select t('servidor do site agenda (verificado)', 'service_role', format($q$select agendar_verificado(1, %L, '09:30', 'Verificado', '37900000003', '200.10.10.10')->>'servico'$q$, :'terca'), '=Corte');
select t('a liberação não "vaza" para o pedido seguinte', 'anon', format($q$select criar_agendamento(1, %L, '10:00', 'Robo', '37900000004')::text$q$, :'terca'), 'erro:VERIFICACAO_NECESSARIA');
select t('servidor do site põe na fila (verificado)', 'service_role', format($q$select entrar_lista_espera_verificado(1, %L, 'Fila Ok', '37900000005', '200.10.10.11')->>'ok'$q$, :'quarta'), '=true');
select t('IP vazio é recusado', 'service_role', format($q$select agendar_verificado(1, %L, '10:00', 'Sem IP', '37900000006', '  ')::text$q$, :'terca'), 'erro:IP_INVALIDO');
select t('regras continuam valendo: horário ocupado', 'service_role', format($q$select agendar_verificado(1, %L, '09:30', 'Outro', '37900000007', '200.10.10.12')::text$q$, :'terca'), 'erro:HORARIO_INDISPONIVEL');
select t('barbeiro continua lançando atendimento manual', 'authenticated',
  format($q$insert into agendamentos (servico_id, cliente_nome, cliente_tel, inicio, origem) values (1, 'Manual', '37900000008', (%L::date + time '17:00') at time zone 'America/Sao_Paulo', 'barbeiro') returning 'ok'$q$, :'terca'), '=ok', :'ADM');
select token as tk from agendamentos where cliente_nome = 'Verificado' \gset
select t('cliente continua remarcando pelo link', 'anon', format($q$select remarcar_agendamento(%L, %L, '11:00')->>'ok'$q$, :'tk', :'terca'), '=true');

\echo ===== LIMITE POR IP USA O IP DO CLOUDFLARE (não o cabeçalho forjável) =====
delete from tentativas_agendamento;
do $$ declare i int; begin
  for i in 1..7 loop
    perform set_config('request.headers', format('{"x-forwarded-for":"10.0.%s.1"}', i), true);
    perform agendar_verificado(1, (select ((now() at time zone 'America/Sao_Paulo')::date + ((9 - extract(dow from (now() at time zone 'America/Sao_Paulo'))::int) % 7 + 7) + 2)),
                               to_char(time '13:00' + make_interval(mins => 30 * i), 'HH24:MI'), 'Mesmo IP ' || i, '379100000' || lpad(i::text, 2, '0'), '177.77.77.77');
  end loop; end $$;
select t('8º pedido do mesmo IP real é aceito (limite 8/h)', 'service_role', format($q$select agendar_verificado(1, %L, '09:00', 'Oitavo', '37910000008', '177.77.77.77')->>'servico'$q$, (:'terca'::date + 2)), '=Corte',
  null, '{"x-forwarded-for":"10.9.9.9"}');
select t('9º pedido do mesmo IP real é barrado, mesmo forjando o cabeçalho', 'service_role', format($q$select agendar_verificado(1, %L, '09:30', 'Nono', '37910000009', '177.77.77.77')::text$q$, (:'terca'::date + 2)), 'erro:MUITAS_TENTATIVAS',
  null, '{"x-forwarded-for":"10.8.8.8", "cf-connecting-ip":"10.7.7.7"}');
select t('outro IP real continua agendando', 'service_role', format($q$select agendar_verificado(1, %L, '09:30', 'Outro IP', '37910000010', '189.1.2.3')->>'servico'$q$, (:'terca'::date + 2)), '=Corte');

update config set exigir_verificacao = false;
select t('desligando de novo, o site antigo volta a funcionar', 'anon', format($q$select criar_agendamento(1, %L, '14:00', 'Depois', '37900000009')->>'servico'$q$, :'terca'), '=Corte');
